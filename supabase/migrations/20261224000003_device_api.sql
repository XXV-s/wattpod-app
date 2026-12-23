-- Server-side logic for the pod. Each edge function makes one call here, so every step is atomic.

-- Pairing: returns the device key once. Only its SHA-256 hash is stored.
create function public.register_device(p_device_code text, p_name text default 'Home WattPod')
returns table (device_id uuid, device_key text)
language plpgsql security definer set search_path = '' as $$
declare
  v_key text := encode(extensions.gen_random_bytes(24), 'hex');
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'not signed in' using errcode = '42501'; end if;
  insert into public.devices (user_id, device_code, name, api_key_hash)
  values (auth.uid(), upper(trim(p_device_code)), p_name, encode(extensions.digest(v_key, 'sha256'), 'hex'))
  returning id into v_id;
  return query select v_id, v_key;
end $$;

create function public.tariff_band_at(p_mode text, p_at timestamptz) returns text
language sql stable set search_path = '' as $$
  select case
    when p_mode <> 'TOU' then 'STANDARD'
    when extract(isodow from p_at at time zone 'Asia/Kuala_Lumpur') <= 5
     and (p_at at time zone 'Asia/Kuala_Lumpur')::time >= time '14:00'
     and (p_at at time zone 'Asia/Kuala_Lumpur')::time < time '22:00' then 'PEAK'
    else 'OFF_PEAK' end
$$;

-- One FAULT entry per event, even though both the acknowledgement and the next reading report it.
create function public.log_fault(p_device uuid, p_user uuid, p_title text, p_detail text) returns void
language sql security definer set search_path = '' as $$
  insert into public.action_logs (device_id, user_id, category, title, detail)
  select p_device, p_user, 'FAULT', p_title, p_detail
  where not exists (
    select 1 from public.action_logs
    where device_id = p_device and category = 'FAULT' and occurred_at > now() - interval '10 seconds')
$$;

-- Stores one validated reading and returns what the pod needs next. Null means "unknown pod or wrong key".
create function public.ingest_reading(p_key_hash text, r jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d public.devices;
  v_prev text;
  v_state text := r->>'state';
  v_result jsonb;
begin
  select * into d from public.devices
  where device_code = r->>'device_code' and api_key_hash = p_key_hash;
  if not found then return null; end if;

  select control_state into v_prev from public.telemetry_1s
  where device_id = d.id order by recorded_at desc limit 1;

  insert into public.telemetry_1s (
    device_id, user_id, b1_w, b2_w, b3_w, main_w, voltage_v, cumulative_kwh,
    nilm_ac_w, nilm_water_heater_w, nilm_kitchen_w, nilm_lighting_w, residual_w,
    present, control_state, relay_on, relay_b2_on, fault_flags)
  values (
    d.id, d.user_id, (r->>'b1_w')::real, (r->>'b2_w')::real, (r->>'b3_w')::real, (r->>'main_w')::real,
    (r->>'voltage_v')::real, (r->>'kwh')::double precision,
    (r->'nilm'->>'ac_w')::real, (r->'nilm'->>'water_heater_w')::real,
    (r->'nilm'->>'kitchen_w')::real, (r->'nilm'->>'lighting_w')::real,
    -- Without NILM, whatever the three branch meters do not explain is unattributed.
    coalesce((r->'nilm'->>'residual_w')::real,
      greatest(0, (r->>'main_w')::real - (r->>'b1_w')::real - (r->>'b2_w')::real - (r->>'b3_w')::real)),
    (r->>'present')::boolean, v_state, (r->>'relay_on')::boolean, (r->>'relay_b2_on')::boolean, r->'faults');

  update public.devices set last_seen_at = now(), is_online = true where id = d.id;

  if v_state = 'SWITCHED_OFF' and v_prev = 'WARNING' then
    insert into public.action_logs (device_id, user_id, category, title, detail)
    values (d.id, d.user_id, 'AUTO_OFF', 'Air-Conditioner switched off', 'Room empty and phone away. The warning was not cancelled.');
  elsif v_state = 'FAULT_SAFE_STATE' and v_prev is distinct from 'FAULT_SAFE_STATE' then
    perform public.log_fault(d.id, d.user_id, 'Switch-off could not be verified', 'The pod is in its safe state. Check the load.');
  end if;

  -- A switch command that waited too long must not fire later, when someone may be using the appliance.
  update public.device_commands
  set status = 'FAILED', payload = payload || '{"reason":"expired"}'
  where device_id = d.id and status = 'PENDING' and created_at < now() - interval '30 seconds';

  select jsonb_build_object(
    'ok', true,
    'commands', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'command', c.command, 'payload', c.payload) order by c.created_at)
      from public.device_commands c where c.device_id = d.id and c.status = 'PENDING'), '[]'),
    'geofence_status', p.geofence_status,
    'rules', jsonb_build_object(
      'vacancy_auto_off_enabled', a.vacancy_auto_off_enabled,
      'vacancy_timeout_min', a.vacancy_timeout_min,
      'warning_grace_sec', a.warning_grace_sec,
      'require_geofence_away', a.require_geofence_away))
  into v_result
  from public.profiles p join public.automation_rules a on a.device_id = d.id
  where p.id = d.user_id;
  return v_result;
end $$;

-- Records the outcome of a command. Repeating the same acknowledgement changes nothing.
create function public.ack_command(p_key_hash text, p_device_code text, p_command_id uuid, p_status text, p_load_w real)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d public.devices;
  c public.device_commands;
  v_load text;
  v_title text;
begin
  select * into d from public.devices where device_code = p_device_code and api_key_hash = p_key_hash;
  if not found then return null; end if;

  update public.device_commands
  set status = p_status, executed_at = clock_timestamp(),
      latency_ms = round(extract(epoch from clock_timestamp() - created_at) * 1000)
  where id = p_command_id and device_id = d.id and status = 'PENDING'
  returning * into c;
  if not found then
    select * into c from public.device_commands where id = p_command_id and device_id = d.id;
    return jsonb_build_object('ok', found, 'status', c.status, 'latency_ms', c.latency_ms, 'repeated', true);
  end if;

  v_load := case when c.command in ('IR_AC_ON', 'IR_AC_OFF') or c.payload->>'branch' = 'b1'
                 then 'Air-Conditioner' else 'Water Heater' end;

  if p_status = 'FAILED' then
    perform public.log_fault(d.id, d.user_id, v_load || ' did not respond',
      case when p_load_w is null then 'The pod could not carry out the command.'
           else 'Still drawing ' || round(p_load_w::numeric) || ' W after switch-off.' end);
  elsif c.command = 'CANCEL_WARNING' then
    insert into public.action_logs (device_id, user_id, category, title, detail)
    values (d.id, d.user_id, 'USER_OVERRIDE', 'Kept on — you tapped Keep On', 'The automatic switch-off was cancelled.');
  elsif c.command in ('IR_AC_ON', 'IR_AC_OFF', 'RELAY_ON', 'RELAY_OFF') then
    v_title := v_load || case when c.command in ('IR_AC_ON', 'RELAY_ON') then ' turned on' else ' turned off' end;
    insert into public.action_logs (device_id, user_id, category, title, detail)
    values (d.id, d.user_id, 'MANUAL_CONTROL', v_title,
      'From the app, in ' || round(c.latency_ms / 1000.0, 1) || ' s'
      || case when p_status = 'VERIFIED' and c.command in ('IR_AC_OFF', 'RELAY_OFF') then '. Verified below 20 W.' else '.' end);
  end if;
  return jsonb_build_object('ok', true, 'status', c.status, 'latency_ms', c.latency_ms);
end $$;

revoke execute on function public.register_device(text, text) from public, anon;
grant execute on function public.register_device(text, text) to authenticated;
revoke execute on function public.ingest_reading(text, jsonb) from public, anon, authenticated;
revoke execute on function public.ack_command(text, text, uuid, text, real) from public, anon, authenticated;
revoke execute on function public.log_fault(uuid, uuid, text, text) from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.handle_new_device() from public, anon, authenticated;
revoke execute on function public.log_drift() from public, anon, authenticated;
grant execute on function public.ingest_reading(text, jsonb) to service_role;
grant execute on function public.ack_command(text, text, uuid, text, real) to service_role;

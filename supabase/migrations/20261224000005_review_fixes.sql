-- Fixes from the independent review. Functions repeated here replace the versions in earlier migrations.

alter table public.telemetry_1s add column fault_loads text[] not null default '{}';  -- worked out by the server
alter table public.devices add column meter_carry_kwh double precision, add column meter_carry_at timestamptz;
grant select (meter_carry_kwh, meter_carry_at) on public.devices to authenticated;

-- The relay is for Branch 2 only: the air-conditioner is switched by infrared, never through a hobby relay.
alter table public.device_commands drop constraint relay_needs_branch;
update public.device_commands set status = 'FAILED' where command in ('RELAY_ON', 'RELAY_OFF') and payload->>'branch' = 'b1';
alter table public.device_commands
  add constraint relay_needs_branch check (command not in ('RELAY_ON', 'RELAY_OFF') or coalesce(payload->>'branch', '') = 'b2') not valid,
  add constraint payload_is_small check (jsonb_typeof(payload) = 'object' and length(payload::text) <= 300) not valid;

create or replace function public.log_fault(p_device uuid, p_user uuid, p_title text, p_detail text) returns void
language sql security definer set search_path = '' as $$
  insert into public.action_logs (device_id, user_id, category, title, detail)
  select p_device, p_user, 'FAULT', p_title, p_detail
  where not exists (
    select 1 from public.action_logs
    where device_id = p_device and category = 'FAULT' and title = p_title and occurred_at > now() - interval '10 seconds')
$$;

create or replace function public.ingest_reading(p_key_hash text, r jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d public.devices;
  v_prev text;
  v_state text := r->>'state';
  v_result jsonb;
  v_since timestamptz;
  v_faults text[] := '{}';
begin
  select * into d from public.devices
  where device_code = r->>'device_code' and api_key_hash = p_key_hash;
  if not found then return null; end if;

  select control_state into v_prev from public.telemetry_1s
  where device_id = d.id order by recorded_at desc limit 1;

  if v_state = 'FAULT_SAFE_STATE' then
    -- The contract does not say which load failed, so work it out: a load that reports off but still draws power,
    -- or one whose latest switch-off since the fault began was not confirmed. Neither means an automatic switch-off,
    -- which only ever acts on the air-conditioner.
    select coalesce(max(recorded_at), '-infinity') - interval '15 seconds' into v_since from public.telemetry_1s
    where device_id = d.id and control_state <> 'FAULT_SAFE_STATE' and recorded_at > now() - interval '1 day';
    -- A reset the pod has carried out closes whatever failed before it.
    select greatest(v_since, max(created_at)) into v_since from public.device_commands
    where device_id = d.id and command = 'RESET_RELAY' and status in ('ACKED', 'VERIFIED');
    select coalesce(array_agg(x.b order by x.b), array['b1']) into v_faults from (
      select 'b1' as b where (r->>'relay_on')::boolean is false and (r->>'b1_w')::real >= 20
      union select 'b2' where (r->>'relay_b2_on')::boolean is false and (r->>'b2_w')::real >= 20
      union select l.b from (
        select distinct on (1) case when c.command like 'IR_AC_%' then 'b1' else c.payload->>'branch' end as b, c.command, c.status
        from public.device_commands c
        where c.device_id = d.id and c.created_at > v_since and c.command in ('IR_AC_ON', 'IR_AC_OFF', 'RELAY_ON', 'RELAY_OFF')
          and not (c.payload ? 'reason')
        order by 1, c.created_at desc) l
      where l.command in ('IR_AC_OFF', 'RELAY_OFF') and l.status in ('PENDING', 'FAILED')) x;
  end if;

  insert into public.telemetry_1s (
    device_id, user_id, b1_w, b2_w, b3_w, main_w, voltage_v, cumulative_kwh,
    nilm_ac_w, nilm_water_heater_w, nilm_kitchen_w, nilm_lighting_w, residual_w,
    present, control_state, relay_on, relay_b2_on, fault_flags, fault_loads)
  values (
    d.id, d.user_id, (r->>'b1_w')::real, (r->>'b2_w')::real, (r->>'b3_w')::real, (r->>'main_w')::real,
    (r->>'voltage_v')::real, (r->>'kwh')::double precision,
    (r->'nilm'->>'ac_w')::real, (r->'nilm'->>'water_heater_w')::real,
    (r->'nilm'->>'kitchen_w')::real, (r->'nilm'->>'lighting_w')::real,
    -- Without NILM, whatever the three branch meters do not explain is unattributed.
    coalesce((r->'nilm'->>'residual_w')::real,
      greatest(0, (r->>'main_w')::real - (r->>'b1_w')::real - (r->>'b2_w')::real - (r->>'b3_w')::real)),
    (r->>'present')::boolean, v_state, (r->>'relay_on')::boolean, (r->>'relay_b2_on')::boolean, r->'faults', v_faults);

  update public.devices set last_seen_at = now(), is_online = true where id = d.id;

  if v_state = 'SWITCHED_OFF' and v_prev = 'WARNING' then
    insert into public.action_logs (device_id, user_id, category, title, detail)
    values (d.id, d.user_id, 'AUTO_OFF', 'Air-Conditioner switched off', 'Room empty and phone away. The warning was not cancelled.');
  elsif v_state = 'FAULT_SAFE_STATE' and v_prev is distinct from 'FAULT_SAFE_STATE' then
    perform public.log_fault(d.id, d.user_id, case b when 'b1' then 'Air-Conditioner' else 'Water Heater' end || ' did not respond',
      'Still drawing ' || round((r->>(b || '_w'))::numeric) || ' W. The pod is in its safe state.') from unnest(v_faults) b;
  end if;

  -- A command must not fire late, when someone may be using the appliance. The app gives up after 12 seconds,
  -- so this has to be shorter.
  update public.device_commands
  set status = 'FAILED', payload = payload || '{"reason":"expired"}'
  where device_id = d.id and status = 'PENDING' and created_at < now() - interval '10 seconds';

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

create or replace function public.ack_command(p_key_hash text, p_device_code text, p_command_id uuid, p_status text, p_load_w real)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d public.devices;
  c public.device_commands;
  v_load text;
  v_title text;
begin
  select * into d from public.devices where device_code = p_device_code and api_key_hash = p_key_hash;
  if not found then return null; end if;

  -- "Verified off" is only recorded when the pod's own figure supports it.
  if p_status = 'VERIFIED' and exists (select 1 from public.device_commands where id = p_command_id and command in ('IR_AC_OFF', 'RELAY_OFF')) then
    p_status := case when p_load_w is null then 'ACKED' when p_load_w >= 20 then 'FAILED' else 'VERIFIED' end;
  end if;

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

-- Energy per reading, as before, but the first reading after a long outage counts from the kept meter value.
create or replace function public.rollup_15m() returns void
language plpgsql security definer set search_path = '' as $$
declare
  d record;
  v_from timestamptz;
  v_until timestamptz := date_bin('15 minutes', now(), timestamptz '2000-01-01');
begin
  for d in select dev.id, dev.user_id, dev.meter_carry_kwh, p.tariff_mode
           from public.devices dev join public.profiles p on p.id = dev.user_id loop
    select max(bucket_start) + interval '15 minutes' into v_from from public.telemetry_15m where device_id = d.id;
    v_from := coalesce(v_from, '-infinity');

    insert into public.telemetry_15m (
      device_id, user_id, bucket_start, avg_main_w, avg_b1_w, avg_b2_w, avg_b3_w, kwh_delta,
      avg_nilm_ac_w, avg_nilm_water_heater_w, avg_nilm_kitchen_w, avg_nilm_lighting_w, avg_residual_w, tariff_band)
    select d.id, d.user_id, b.bucket, avg(main_w), avg(b1_w), avg(b2_w), avg(b3_w), sum(b.kwh),
      coalesce(avg(nilm_ac_w), 0), coalesce(avg(nilm_water_heater_w), 0), coalesce(avg(nilm_kitchen_w), 0),
      coalesce(avg(nilm_lighting_w), 0), avg(residual_w), public.tariff_band_at(d.tariff_mode, b.bucket)
    from (
      select s.*, date_bin('15 minutes', s.recorded_at, timestamptz '2000-01-01') as bucket,
        case when s.prev is null then 0
             when s.cumulative_kwh >= s.prev then s.cumulative_kwh - s.prev
             else s.cumulative_kwh end as kwh
      from (
        select t.*, coalesce(lag(t.cumulative_kwh) over (order by t.recorded_at, t.id), d.meter_carry_kwh) as prev
        from public.telemetry_1s t
        where t.device_id = d.id and t.recorded_at < v_until
          and t.recorded_at >= coalesce(
            (select max(x.recorded_at) from public.telemetry_1s x where x.device_id = d.id and x.recorded_at < v_from), v_from)
      ) s
      where s.recorded_at >= v_from
    ) b
    group by b.bucket
    on conflict (device_id, bucket_start) do nothing;
  end loop;
end $$;

create or replace function public.purge_expired() returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.rollup_15m();  -- never delete readings that were not summarised yet
  -- Keep only the meter's counter from the last deleted reading, so energy used while a pod was offline is not lost.
  update public.devices d set meter_carry_kwh = x.cumulative_kwh, meter_carry_at = x.recorded_at
  from (select distinct on (device_id) device_id, cumulative_kwh, recorded_at from public.telemetry_1s
        where recorded_at < now() - interval '7 days' order by device_id, recorded_at desc, id desc) x
  where x.device_id = d.id;
  delete from public.telemetry_1s where recorded_at < now() - interval '7 days';
  delete from public.telemetry_15m where bucket_start < now() - interval '13 months';
end $$;

create or replace function public.usage_rows(p_device uuid, p_from timestamptz)
returns table (at timestamptz, kwh double precision, b1 real, b2 real, b3 real,
  ac real, water_heater real, kitchen real, lighting real, residual real, band text)
language sql stable security invoker set search_path = '' as $$
  with cut as (
    select coalesce(max(bucket_start) + interval '15 minutes', '-infinity') as t
    from public.telemetry_15m where device_id = p_device
  ), mode as (
    select p.tariff_mode as m from public.profiles p where p.id = auth.uid()
  ), recent as (
    select t.*, coalesce(lag(t.cumulative_kwh) over w, d.meter_carry_kwh) as prev,
      coalesce(lag(t.recorded_at) over w, d.meter_carry_at) as prev_at
    from public.telemetry_1s t join public.devices d on d.id = t.device_id, cut
    where t.device_id = p_device and t.recorded_at >= coalesce(
      (select max(x.recorded_at) from public.telemetry_1s x where x.device_id = p_device and x.recorded_at < cut.t), cut.t)
    window w as (order by t.recorded_at, t.id)
  )
  select h.bucket_start,
    -- Energy from an outage that began before the period: count only the share of the time that falls inside it.
    h.kwh_delta * case when g.prev_end < p_from then extract(epoch from h.bucket_start + interval '15 minutes' - p_from)
      / extract(epoch from h.bucket_start + interval '15 minutes' - g.prev_end) else 1 end,
    h.avg_b1_w, h.avg_b2_w, h.avg_b3_w, h.avg_nilm_ac_w,
    h.avg_nilm_water_heater_w, h.avg_nilm_kitchen_w, h.avg_nilm_lighting_w, h.avg_residual_w,
    public.tariff_band_at(mode.m, h.bucket_start)
  from public.telemetry_15m h cross join mode
  left join lateral (select max(b.bucket_start) + interval '15 minutes' as prev_end from public.telemetry_15m b
    where b.device_id = p_device and b.bucket_start < h.bucket_start) g on true
  where h.device_id = p_device and h.bucket_start >= p_from
  union all
  select min(r.recorded_at),
    sum((case when r.prev is null then 0 when r.cumulative_kwh >= r.prev then r.cumulative_kwh - r.prev else r.cumulative_kwh end)
      * case when r.prev_at < p_from then extract(epoch from r.recorded_at - p_from) / extract(epoch from r.recorded_at - r.prev_at) else 1 end),
    avg(r.b1_w)::real, avg(r.b2_w)::real, avg(r.b3_w)::real, coalesce(avg(r.nilm_ac_w), 0)::real,
    coalesce(avg(r.nilm_water_heater_w), 0)::real, coalesce(avg(r.nilm_kitchen_w), 0)::real,
    coalesce(avg(r.nilm_lighting_w), 0)::real, avg(r.residual_w)::real,
    public.tariff_band_at(mode.m, date_bin('15 minutes', r.recorded_at, timestamptz '2000-01-01'))
  from recent r, cut, mode where r.recorded_at >= cut.t and r.recorded_at >= p_from
  group by date_bin('15 minutes', r.recorded_at, timestamptz '2000-01-01'), mode.m
$$;

create or replace function public.month_summary(p_device uuid)
returns table (kwh double precision, peak_kwh double precision, off_peak_kwh double precision,
  days_elapsed double precision, days_in_cycle int, cycle_started_at timestamptz)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select public.cycle_start(p.billing_cycle_day) as t0 from public.profiles p where p.id = auth.uid()
  ), u as (
    select sum(r.kwh) as kwh, sum(r.kwh) filter (where r.band = 'PEAK') as peak,
      sum(r.kwh) filter (where r.band = 'OFF_PEAK') as off_peak, min(r.at) as first_at
    from c cross join lateral public.usage_rows(p_device, c.t0) r
  )
  -- A pod fitted mid-cycle is projected from its first reading, not from days it never measured. One that was
  -- already measuring before the cycle began is projected from the start of the cycle, even if it was offline then.
  select coalesce(u.kwh, 0), coalesce(u.peak, 0), coalesce(u.off_peak, 0),
    extract(epoch from now() - case when
        exists (select 1 from public.telemetry_15m b where b.device_id = p_device and b.bucket_start < c.t0)
        or exists (select 1 from public.telemetry_1s s where s.device_id = p_device and s.recorded_at < c.t0)
      then c.t0 else greatest(c.t0, coalesce(u.first_at, now())) end)::double precision / 86400,
    extract(day from ((c.t0 at time zone 'Asia/Kuala_Lumpur') + interval '1 month') - (c.t0 at time zone 'Asia/Kuala_Lumpur'))::int,
    c.t0
  from c, u
$$;

-- The app listens to the model status, so a change of operating mode has to touch it.
create function public.mode_changed() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.nilm_model_status set updated_at = now() where device_id = new.id;
  return new;
end $$;
create trigger on_mode_change after update of operating_mode on public.devices
  for each row when (old.operating_mode is distinct from new.operating_mode) execute function public.mode_changed();

-- For a lost pod key: makes a new one, and the old one stops working at once. History is kept.
create function public.replace_device_key(p_device uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare v_key text := encode(extensions.gen_random_bytes(24), 'hex');
begin
  update public.devices set api_key_hash = encode(extensions.digest(v_key, 'sha256'), 'hex')
  where id = p_device and user_id = auth.uid();
  if not found then raise exception 'not your pod' using errcode = '42501'; end if;
  return v_key;
end $$;

-- PDPA erasure. Everything of theirs hangs off auth.users, except the sign-in history, which names them.
create function public.erase_account(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_email text;
begin
  select email into v_email from auth.users where id = p_user;
  delete from auth.users where id = p_user;
  delete from auth.audit_log_entries e
  where position(p_user::text in e.payload::text) > 0
     or e.payload->>'actor_username' = v_email or e.payload->'traits'->>'user_email' = v_email;
end $$;

-- So the app can tell how old a reading is even when the phone's clock is wrong.
create function public.server_time() returns timestamptz language sql volatile set search_path = '' as $$ select clock_timestamp() $$;

revoke execute on function public.mode_changed(), public.erase_account(uuid), public.replace_device_key(uuid), public.server_time()
  from public, anon, authenticated;
grant execute on function public.erase_account(uuid) to service_role;
grant execute on function public.replace_device_key(uuid), public.server_time() to authenticated;

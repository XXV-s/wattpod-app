-- WattPod core schema (PRD section 4.1).
-- Privacy rule (NFR-5): no table here can hold a raw waveform or a raw radar return.

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  tariff_mode text not null default 'STANDARD' check (tariff_mode in ('STANDARD', 'TOU')),
  billing_cycle_day int not null default 1 check (billing_cycle_day between 1 and 28),
  afa_sen_per_kwh numeric(6,2) not null default 0.00,
  geofence_lat double precision,
  geofence_lng double precision,
  geofence_radius_m int not null default 150 check (geofence_radius_m between 50 and 5000),
  geofence_status text not null default 'HOME' check (geofence_status in ('HOME', 'AWAY', 'UNKNOWN')),
  pdpa_consent_accepted boolean not null default false,
  pdpa_consent_at timestamptz,
  pdpa_consent_version text default '2025-v1',
  created_at timestamptz not null default now()
);

create table public.devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_code text unique not null check (device_code ~ '^[A-Z0-9-]{4,40}$'),
  api_key_hash text not null,
  name text not null default 'Home WattPod',
  firmware_version text default '1.0.0',
  operating_mode text not null default 'COMMISSIONING'
    check (operating_mode in ('COMMISSIONING', 'NILM_STEADY_STATE', 'PER_CIRCUIT_FALLBACK')),
  branch_labels jsonb not null default '{"b1":"Air-Conditioner","b2":"Kitchen Ring","b3":"Lighting + Sockets"}',
  ct_cal_factor numeric(10,6) default 0.080586,
  last_seen_at timestamptz,
  is_online boolean not null default false,
  created_at timestamptz not null default now()
);
create index idx_devices_user on public.devices (user_id);

-- 1-second aggregates, kept 7 days.
create table public.telemetry_1s (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.devices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  recorded_at timestamptz not null default now(),
  b1_w real not null default 0,
  b2_w real not null default 0,
  b3_w real not null default 0,
  main_w real not null default 0,
  voltage_v real not null default 240.0,
  cumulative_kwh double precision not null default 0,
  nilm_ac_w real default 0,
  nilm_water_heater_w real default 0,
  nilm_kitchen_w real default 0,
  nilm_lighting_w real default 0,
  residual_w real not null default 0,
  present boolean not null default true,
  control_state text not null default 'IDLE'
    check (control_state in ('IDLE', 'WARNING', 'SWITCHED_OFF', 'FAULT_SAFE_STATE')),
  relay_on boolean not null default true,
  -- Addition to the PRD: null until the pod has a second relay wired and reports it.
  relay_b2_on boolean,
  fault_flags jsonb not null default '{"b1":false,"b2":false,"b3":false,"main":false}'
);
create index idx_telemetry_1s_device_time on public.telemetry_1s (device_id, recorded_at desc);
create index idx_telemetry_1s_time on public.telemetry_1s (recorded_at);
create index idx_telemetry_1s_user on public.telemetry_1s (user_id);

-- 15-minute history, kept 13 months.
create table public.telemetry_15m (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.devices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  bucket_start timestamptz not null,
  avg_main_w real not null,
  avg_b1_w real not null,
  avg_b2_w real not null,
  avg_b3_w real not null,
  kwh_delta double precision not null,
  avg_nilm_ac_w real default 0,
  avg_nilm_water_heater_w real default 0,
  avg_nilm_kitchen_w real default 0,
  avg_nilm_lighting_w real default 0,
  avg_residual_w real default 0,
  tariff_band text not null default 'STANDARD' check (tariff_band in ('STANDARD', 'PEAK', 'OFF_PEAK')),
  unique (device_id, bucket_start)
);
create index idx_telemetry_15m_user on public.telemetry_15m (user_id);

create table public.nilm_model_status (
  id uuid primary key default gen_random_uuid(),
  device_id uuid unique not null references public.devices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  branch_sensors_retired boolean not null default false,
  retired_at timestamptz,
  overall_f1 real default 0,
  f1_ac real default 0,
  f1_water_heater real default 0,
  f1_kitchen real default 0,
  f1_lighting real default 0,
  drift_detected boolean not null default false,
  drift_residual_pct real default 0,
  updated_at timestamptz not null default now()
);

create table public.automation_rules (
  id uuid primary key default gen_random_uuid(),
  device_id uuid unique not null references public.devices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  vacancy_auto_off_enabled boolean not null default true,
  vacancy_timeout_min int not null default 15 check (vacancy_timeout_min between 1 and 120),
  warning_grace_sec int not null default 60 check (warning_grace_sec between 10 and 300),
  require_geofence_away boolean not null default true,
  peak_advisory_enabled boolean not null default true,
  standby_hunter_enabled boolean not null default false,
  standby_threshold_w real not null default 15.0 check (standby_threshold_w > 0),
  updated_at timestamptz not null default now()
);

create table public.device_commands (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  command text not null check (command in (
    'RELAY_ON', 'RELAY_OFF', 'IR_AC_OFF', 'IR_AC_ON',
    'CANCEL_WARNING', 'RESET_RELAY', 'SYNC_RULES', 'UPDATE_GEOFENCE'
  )),
  payload jsonb not null default '{}',
  status text not null default 'PENDING' check (status in ('PENDING', 'ACKED', 'VERIFIED', 'FAILED')),
  created_at timestamptz not null default now(),
  executed_at timestamptz,
  latency_ms int,
  -- A relay command that does not say which load it means must never be queued.
  constraint relay_needs_branch check (
    command not in ('RELAY_ON', 'RELAY_OFF') or coalesce(payload->>'branch', '') in ('b1', 'b2')
  )
);
create index idx_commands_pending on public.device_commands (device_id, status, created_at);
create index idx_commands_user on public.device_commands (user_id);

create table public.action_logs (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.devices(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  occurred_at timestamptz not null default now(),
  category text not null check (category in ('AUTO_OFF', 'USER_OVERRIDE', 'MANUAL_CONTROL', 'STANDBY_ALERT', 'DRIFT_ALERT', 'FAULT')),
  title text not null,
  detail text
);
create index idx_action_logs_device_time on public.action_logs (device_id, occurred_at desc);
create index idx_action_logs_user on public.action_logs (user_id);

create table public.trial_days (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.devices(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  trial_date date not null,
  arm text not null check (arm in ('AUTOMATION_ON', 'AUTOMATION_OFF')),
  total_kwh double precision not null default 0,
  cooling_degree_hours real,
  notes text,
  unique (device_id, trial_date)
);
create index idx_trial_days_user on public.trial_days (user_id);

-- Every new login gets a profile.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, new.raw_user_meta_data->>'full_name');
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Every new pod gets default rules and an empty model status.
create function public.handle_new_device() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.automation_rules (device_id, user_id) values (new.id, new.user_id);
  insert into public.nilm_model_status (device_id, user_id) values (new.id, new.user_id);
  return new;
end $$;
create trigger on_device_created after insert on public.devices
  for each row execute function public.handle_new_device();

create function public.log_drift() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.drift_detected and not old.drift_detected then
    insert into public.action_logs (device_id, user_id, category, title, detail)
    values (new.device_id, new.user_id, 'DRIFT_ALERT', 'Unattributed power rose above threshold',
            'Possible new appliance. Re-clip the branch CTs to re-commission.');
  end if;
  return new;
end $$;
create trigger on_model_drift after update on public.nilm_model_status
  for each row execute function public.log_drift();

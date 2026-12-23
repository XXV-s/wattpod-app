-- Owner-only access (PRD section 4.2), tightened so the app can only write what a person should write.

alter table public.profiles enable row level security;
alter table public.devices enable row level security;
alter table public.telemetry_1s enable row level security;
alter table public.telemetry_15m enable row level security;
alter table public.nilm_model_status enable row level security;
alter table public.automation_rules enable row level security;
alter table public.device_commands enable row level security;
alter table public.action_logs enable row level security;
alter table public.trial_days enable row level security;

-- Start from nothing, then grant exactly what each role needs.
revoke all on all tables in schema public from anon, authenticated;
grant usage on schema public to authenticated, service_role;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;

grant select on public.profiles, public.telemetry_1s, public.telemetry_15m, public.nilm_model_status,
  public.automation_rules, public.device_commands, public.action_logs, public.trial_days to authenticated;

grant update (full_name, tariff_mode, billing_cycle_day, afa_sen_per_kwh, geofence_lat, geofence_lng,
  geofence_radius_m, geofence_status, pdpa_consent_accepted, pdpa_consent_at, pdpa_consent_version)
  on public.profiles to authenticated;

-- api_key_hash is deliberately missing from this list.
grant select (id, user_id, device_code, name, firmware_version, operating_mode, branch_labels,
  ct_cal_factor, last_seen_at, is_online, created_at) on public.devices to authenticated;
grant update (name, branch_labels) on public.devices to authenticated;
grant delete on public.devices to authenticated;

grant update (vacancy_auto_off_enabled, vacancy_timeout_min, warning_grace_sec, require_geofence_away,
  peak_advisory_enabled, standby_hunter_enabled, standby_threshold_w, updated_at)
  on public.automation_rules to authenticated;

-- No status or latency columns: the app cannot forge a "verified" result.
grant insert (device_id, command, payload) on public.device_commands to authenticated;

grant insert (device_id, trial_date, arm, total_kwh, cooling_degree_hours, notes),
  update (device_id, trial_date, arm, total_kwh, cooling_degree_hours, notes), delete
  on public.trial_days to authenticated;

create policy owner_read on public.profiles for select to authenticated using ((select auth.uid()) = id);
create policy owner_update on public.profiles for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

create policy owner_read on public.devices for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_update on public.devices for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy owner_delete on public.devices for delete to authenticated using ((select auth.uid()) = user_id);

create policy owner_read on public.telemetry_1s for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_read on public.telemetry_15m for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_read on public.nilm_model_status for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_read on public.action_logs for select to authenticated using ((select auth.uid()) = user_id);

create policy owner_read on public.automation_rules for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_update on public.automation_rules for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);

create policy owner_read on public.device_commands for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_insert on public.device_commands for insert to authenticated with check (
  (select auth.uid()) = user_id
  and exists (select 1 from public.devices d where d.id = device_id and d.user_id = (select auth.uid()))
);

create policy owner_read on public.trial_days for select to authenticated using ((select auth.uid()) = user_id);
create policy owner_insert on public.trial_days for insert to authenticated with check (
  (select auth.uid()) = user_id
  and exists (select 1 from public.devices d where d.id = device_id and d.user_id = (select auth.uid()))
);
create policy owner_update on public.trial_days for update to authenticated
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from public.devices d where d.id = device_id and d.user_id = (select auth.uid()))
  );
create policy owner_delete on public.trial_days for delete to authenticated using ((select auth.uid()) = user_id);

-- Live updates for the app. RLS applies to these streams too.
alter publication supabase_realtime add table
  public.telemetry_1s, public.device_commands, public.action_logs, public.nilm_model_status;

-- What the server makes of pod messages: faults, acknowledgements, expiry, outages, erasure.
begin;
create extension if not exists pgtap with schema extensions;
select plan(25);
insert into auth.users (id, email) values ('dddddddd-0000-0000-0000-000000000001', 'd@wattpod.test');
insert into public.devices (id, user_id, device_code, api_key_hash) values
  ('dddddddd-0000-0000-0000-0000000000d1', 'dddddddd-0000-0000-0000-000000000001', 'TEST-D', 'hash-d');
\set dev '\'dddddddd-0000-0000-0000-0000000000d1\''
\set usr '\'dddddddd-0000-0000-0000-000000000001\''

-- One message from the pod. Readings are pushed back a second each time, because now() stands still inside a test.
create function pg_temp.say(state text, ac_on boolean, b1 real, b2_on boolean, b2 real) returns jsonb language plpgsql as $$
begin
  update public.telemetry_1s set recorded_at = recorded_at - interval '1 second' where device_id = 'dddddddd-0000-0000-0000-0000000000d1';
  return public.ingest_reading('hash-d', jsonb_build_object('device_code', 'TEST-D', 'b1_w', b1, 'b2_w', b2, 'b3_w', 0, 'main_w', b1 + b2,
    'voltage_v', 240, 'kwh', 1, 'present', true, 'state', state, 'relay_on', ac_on, 'relay_b2_on', b2_on, 'faults', '{}'::jsonb));
end $$;
create function pg_temp.blamed() returns text[] language sql as $$
  select fault_loads from public.telemetry_1s where device_id = 'dddddddd-0000-0000-0000-0000000000d1' order by recorded_at desc limit 1 $$;
create function pg_temp.faults() returns bigint language sql as $$
  select count(*) from public.action_logs where device_id = 'dddddddd-0000-0000-0000-0000000000d1' and category = 'FAULT' $$;
create function pg_temp.order_off(cmd text, p jsonb) returns uuid language sql as $$
  insert into public.device_commands (device_id, user_id, command, payload)
  values ('dddddddd-0000-0000-0000-0000000000d1', 'dddddddd-0000-0000-0000-000000000001', cmd, p) returning id $$;

select pg_temp.say('IDLE', true, 1488, true, 380);
select is(pg_temp.blamed(), '{}'::text[], 'no fault, nobody blamed');
select pg_temp.say('FAULT_SAFE_STATE', false, 1488, true, 380);
select is(pg_temp.blamed(), '{b1}'::text[], 'AC reports off but still draws: the AC is blamed, not the healthy heater');
select is(pg_temp.faults(), 1::bigint, 'and logged once');
select pg_temp.say('IDLE', true, 1488, true, 380);
select pg_temp.say('FAULT_SAFE_STATE', true, 1488, true, 380);
select is(pg_temp.blamed(), '{b1}'::text[], 'no evidence and no command: an automatic switch-off, so the AC');
select pg_temp.say('IDLE', true, 1488, true, 380);

create temp table c as select pg_temp.order_off('RELAY_OFF', '{"branch":"b2"}') as id;
select pg_temp.say('FAULT_SAFE_STATE', true, 1488, true, 380);
select is(pg_temp.blamed(), '{b2}'::text[], 'a heater switch-off that has not been confirmed: the heater');
select is(public.ack_command('hash-d', 'TEST-D', (select id from c), 'FAILED', 380)->>'status', 'FAILED', 'the failure is recorded');
select pg_temp.say('FAULT_SAFE_STATE', true, 1488, true, 380);
select is(pg_temp.blamed(), '{b2}'::text[], 'and the heater is still the one blamed');
select is((select count(*) from public.action_logs where device_id = :dev and category = 'FAULT' and title like 'Water Heater%'), 1::bigint, 'a second load failing within 10 s is logged too, once');
select pg_temp.say('FAULT_SAFE_STATE', false, 1488, true, 380);
select is(pg_temp.blamed(), '{b1,b2}'::text[], 'both can be at fault');

-- The AC fails, the person resets it, and the heater fails seconds later.
delete from public.device_commands where device_id = :dev;
select pg_temp.say('IDLE', true, 1488, true, 380);
insert into public.device_commands (device_id, user_id, command, payload, status, created_at) values
  (:dev, :usr, 'IR_AC_OFF', '{}', 'FAILED', now() - interval '6 seconds'), (:dev, :usr, 'RESET_RELAY', '{}', 'ACKED', now() - interval '4 seconds'),
  (:dev, :usr, 'RELAY_OFF', '{"branch":"b2"}', 'FAILED', now() - interval '1 second');
select pg_temp.say('FAULT_SAFE_STATE', true, 1488, true, 380);
select is(pg_temp.blamed(), '{b2}'::text[], 'a failure that was reset is not blamed again');

-- Acknowledgements.
select is(public.ack_command('hash-d', 'TEST-D', pg_temp.order_off('IR_AC_OFF', '{}'), 'VERIFIED', 1488)->>'status', 'FAILED', '"verified" at 1488 W is a failure');
select is(public.ack_command('hash-d', 'TEST-D', pg_temp.order_off('IR_AC_OFF', '{}'), 'VERIFIED', null)->>'status', 'ACKED', '"verified" without a figure is only an acknowledgement');
select is(public.ack_command('hash-d', 'TEST-D', pg_temp.order_off('IR_AC_OFF', '{}'), 'VERIFIED', 2)->>'status', 'VERIFIED', 'verified at 2 W is verified');
select is((select count(*) from public.action_logs where device_id = :dev and detail like '%Verified below 20 W%'), 1::bigint, 'only that one is logged as verified');

-- Expiry is shorter than the 12 s the app waits.
insert into public.device_commands (device_id, user_id, command, created_at) values (:dev, :usr, 'IR_AC_OFF', now() - interval '11 seconds'), (:dev, :usr, 'IR_AC_ON', now() - interval '5 seconds');
select is(jsonb_array_length(pg_temp.say('IDLE', true, 1488, true, 380)->'commands'), 1, 'an 11-second-old command is not delivered, a 5-second-old one is');

-- A mode change touches the row the app listens to.
update public.nilm_model_status set updated_at = '2000-01-01' where device_id = :dev;
update public.devices set operating_mode = 'PER_CIRCUIT_FALLBACK' where id = :dev;
select isnt((select updated_at from public.nilm_model_status where device_id = :dev), '2000-01-01'::timestamptz, 'a mode change reaches the app');

-- An outage across the start of the billing cycle: 1 kWh for each hour, seen only once the pod is back.
delete from public.telemetry_1s where device_id = :dev;
update public.profiles set billing_cycle_day = least(28, extract(day from now() at time zone 'Asia/Kuala_Lumpur')::int) where id = :usr;
create temp table t as select public.cycle_start((select billing_cycle_day from public.profiles where id = :usr)) as t0;
insert into public.telemetry_1s (device_id, user_id, recorded_at, main_w, cumulative_kwh)
  select :dev::uuid, :usr::uuid, t0 - interval '48 hours', 1000, 100 from t union all
  select :dev::uuid, :usr::uuid, now(), 1000, 100 + extract(epoch from now() - t0) / 3600 + 48 from t;
grant select on t to authenticated;
set local role authenticated;
set local request.jwt.claims = '{"sub":"dddddddd-0000-0000-0000-000000000001","role":"authenticated"}';
select is((select round(kwh::numeric, 3) from public.month_summary(:dev)), (select round((extract(epoch from now() - t0) / 3600)::numeric, 3) from t), 'only the hours inside the cycle are counted');
select is((select round((kwh / days_elapsed)::numeric, 3) from public.month_summary(:dev)), 24.000, 'and the projection stays at 24 kWh a day');
reset role;

-- The same once the readings have been summarised.
delete from public.telemetry_1s where device_id = :dev;
insert into public.telemetry_15m (device_id, user_id, bucket_start, avg_main_w, avg_b1_w, avg_b2_w, avg_b3_w, kwh_delta) values
  (:dev, :usr, '2026-11-01 00:00Z', 1, 1, 1, 1, 1), (:dev, :usr, '2026-11-01 04:00Z', 1, 1, 1, 1, 8), (:dev, :usr, '2026-11-01 04:15Z', 1, 1, 1, 1, 2);
set local role authenticated;
select is((select round(sum(kwh)::numeric, 3) from public.usage_rows(:dev, '2026-11-01 02:15Z')), 6.000, 'half of an 8 kWh outage plus the 2 kWh after it');
select is((select round(sum(kwh)::numeric, 3) from public.usage_rows(:dev, '2026-11-01 04:15Z')), 2.000, 'a period that starts on a bucket is not scaled');
reset role;
delete from public.telemetry_15m where device_id = :dev;

-- Offline for longer than readings are kept.
insert into public.telemetry_1s (device_id, user_id, recorded_at, cumulative_kwh) values (:dev, :usr, now() - interval '9 days', 50);
select public.purge_expired();
select is((select count(*) from public.telemetry_1s where device_id = :dev), 0::bigint, 'the old reading is gone');
insert into public.telemetry_1s (device_id, user_id, recorded_at, cumulative_kwh) values (:dev, :usr, now(), 182);
set local role authenticated;
select is((select round(sum(kwh)::numeric, 3) from public.usage_rows(:dev, '-infinity')), 132.000, 'but the energy since it is still counted');
reset role;

-- Erasure.
insert into auth.audit_log_entries (instance_id, id, payload, created_at) values
  ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), '{"actor_id":"dddddddd-0000-0000-0000-000000000001","actor_username":"d@wattpod.test"}', now()),
  ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), '{"actor_id":"eeeeeeee-0000-0000-0000-000000000001","actor_username":"e@wattpod.test"}', now());
select public.erase_account(:usr);
select is((select count(*) from public.devices where user_id = :usr) + (select count(*) from auth.users where id = :usr), 0::bigint, 'the account and its pod are gone');
select is((select count(*) from auth.audit_log_entries where payload::text like '%dddddddd-0000-0000-0000-000000000001%'), 0::bigint, 'and so is the sign-in history');
select is((select count(*) from auth.audit_log_entries where payload::text like '%eeeeeeee-0000-0000-0000-000000000001%'), 1::bigint, 'someone else''s history is untouched');
select * from finish();
rollback;

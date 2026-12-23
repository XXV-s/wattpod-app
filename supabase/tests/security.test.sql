-- Signed in as B, none of A's rows may be read or changed, in any table.
begin;
create extension if not exists pgtap with schema extensions;
select plan(61);

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'a@wattpod.test'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'b@wattpod.test');
insert into public.devices (id, user_id, device_code, api_key_hash) values
  ('aaaaaaaa-0000-0000-0000-0000000000d1', 'aaaaaaaa-0000-0000-0000-000000000001', 'TEST-A', 'hash-a'),
  ('bbbbbbbb-0000-0000-0000-0000000000d2', 'bbbbbbbb-0000-0000-0000-000000000002', 'TEST-B', 'hash-b');
insert into public.telemetry_1s (device_id, user_id) select id, user_id from public.devices where device_code like 'TEST-_';
insert into public.telemetry_15m (device_id, user_id, bucket_start, avg_main_w, avg_b1_w, avg_b2_w, avg_b3_w, kwh_delta)
  select id, user_id, now(), 1, 1, 1, 1, 1 from public.devices where device_code like 'TEST-_';
insert into public.device_commands (device_id, user_id, command) select id, user_id, 'SYNC_RULES' from public.devices where device_code like 'TEST-_';
insert into public.action_logs (device_id, user_id, category, title) select id, user_id, 'FAULT', 'x' from public.devices where device_code like 'TEST-_';
insert into public.trial_days (device_id, user_id, trial_date, arm) select id, user_id, current_date, 'AUTOMATION_ON' from public.devices where device_code like 'TEST-_';

-- Every table in public must have row-level security switched on, including ones added later.
select is((select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity),
  0::bigint, 'row-level security is on for every table');

create function pg_temp.affected(q text) returns text language plpgsql as $$
declare n bigint;
begin execute q; get diagnostics n = row_count; return n::text;
exception when insufficient_privilege then return 'denied'; end $$;

set local role authenticated;
set local request.jwt.claims = '{"sub":"bbbbbbbb-0000-0000-0000-000000000002","role":"authenticated"}';

select is((select count(*) from public.profiles), 1::bigint, 'B sees only own profile');
select is((select count(id) from public.devices), 1::bigint, 'B sees only own device');
select is((select count(*) from public.telemetry_1s), 1::bigint, 'B sees only own telemetry_1s');
select is((select count(*) from public.telemetry_15m), 1::bigint, 'B sees only own telemetry_15m');
select is((select count(*) from public.nilm_model_status), 1::bigint, 'B sees only own nilm_model_status');
select is((select count(*) from public.automation_rules), 1::bigint, 'B sees only own automation_rules');
select is((select count(*) from public.device_commands), 1::bigint, 'B sees only own device_commands');
select is((select count(*) from public.action_logs), 1::bigint, 'B sees only own action_logs');
select is((select count(*) from public.trial_days), 1::bigint, 'B sees only own trial_days');

-- Updates and deletes aimed at A's rows touch nothing.
select ok(pg_temp.affected(format(
    case op when 'delete' then 'delete from public.%I where %I = %L'
            else 'update public.%I set ' || col || ' = ' || col || ' where %I = %L' end,
    tbl, case tbl when 'profiles' then 'id' else 'user_id' end, 'aaaaaaaa-0000-0000-0000-000000000001')) in ('0', 'denied'),
  'B cannot ' || op || ' A in ' || tbl)
from (values ('profiles', 'full_name'), ('devices', 'name'), ('telemetry_1s', 'main_w'), ('telemetry_15m', 'kwh_delta'),
  ('nilm_model_status', 'f1_ac'), ('automation_rules', 'vacancy_timeout_min'), ('device_commands', 'status'),
  ('action_logs', 'title'), ('trial_days', 'notes')) t(tbl, col), (values ('update'), ('delete')) o(op);

-- Inserts that point at A's pod are refused.
select is(pg_temp.affected($$insert into public.device_commands (device_id, command) values ('aaaaaaaa-0000-0000-0000-0000000000d1', 'IR_AC_OFF')$$),
  'denied', 'B cannot command A''s pod');
select is(pg_temp.affected($$insert into public.trial_days (device_id, trial_date, arm) values ('aaaaaaaa-0000-0000-0000-0000000000d1', current_date + 1, 'AUTOMATION_ON')$$),
  'denied', 'B cannot log a trial day for A');
select is(pg_temp.affected($$update public.trial_days set device_id = 'aaaaaaaa-0000-0000-0000-0000000000d1'$$),
  'denied', 'B cannot move a trial day onto A''s pod');

-- The summary functions respect the same boundary.
select is((select count(*) from public.usage_rows('aaaaaaaa-0000-0000-0000-0000000000d1', '-infinity')), 0::bigint, 'usage_rows hides A');
select is((select kwh from public.month_summary('aaaaaaaa-0000-0000-0000-0000000000d1')), 0::double precision, 'month_summary hides A');
select is((select total from public.usage_breakdown('aaaaaaaa-0000-0000-0000-0000000000d1', '-infinity')), 0::double precision, 'usage_breakdown hides A');
select is((select count(*) from public.last_hour('aaaaaaaa-0000-0000-0000-0000000000d1')), 0::bigint, 'last_hour hides A');

-- Even for their own pod, a person cannot do these.
select throws_ok('select api_key_hash from public.devices', '42501', null, 'the key hash is not readable');
select throws_ok('select * from public.devices', '42501', null, 'select * does not leak the key hash');
select throws_ok($$insert into public.telemetry_1s (device_id, user_id) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'bbbbbbbb-0000-0000-0000-000000000002')$$, '42501', null, 'the app cannot write telemetry');
select throws_ok($$insert into public.device_commands (device_id, command, status) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'IR_AC_OFF', 'VERIFIED')$$, '42501', null, 'the app cannot forge a verified command');
select throws_ok($$select public.ingest_reading('hash-b', '{}')$$, '42501', null, 'the app cannot call ingest_reading');
select throws_ok($$select public.ack_command('hash-b', 'TEST-B', gen_random_uuid(), 'ACKED', null)$$, '42501', null, 'the app cannot call ack_command');
select throws_ok('select public.purge_expired()', '42501', null, 'the app cannot run retention');
select throws_ok('select public.' || f, '42501', null, 'the app cannot call ' || f) from (values
  ('rollup_15m()'), ('check_standby()'), ('mark_offline()'), ('log_fault(null, null, ''x'', ''x'')'),
  ('erase_account(''bbbbbbbb-0000-0000-0000-000000000002'')')) t(f);
select throws_ok($$update public.device_commands set status = 'VERIFIED'$$, '42501', null, 'the app cannot change a command''s result');
select throws_ok($$insert into public.action_logs (device_id, user_id, category, title) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'bbbbbbbb-0000-0000-0000-000000000002', 'FAULT', 'x')$$, '42501', null, 'the app cannot forge an action log');
select throws_ok($$select public.replace_device_key('aaaaaaaa-0000-0000-0000-0000000000d1')$$, '42501', null, 'B cannot replace the key of A''s pod');
select matches(public.replace_device_key('bbbbbbbb-0000-0000-0000-0000000000d2'), '^[0-9a-f]{48}$', 'B can replace the key of their own pod');
select throws_ok($$insert into public.device_commands (device_id, command, payload) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'RELAY_OFF', '{"branch":"b1"}')$$, '23514', null, 'the relay never switches the air-conditioner');
select throws_ok($$insert into public.device_commands (device_id, command, payload) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'SYNC_RULES', jsonb_build_object('x', repeat('y', 400)))$$, '23514', null, 'a command cannot carry a large payload');
select throws_ok($$insert into public.device_commands (device_id, command) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'RELAY_OFF')$$, '23514', null, 'a relay command must name its branch');

-- And the things they should be able to do work.
select lives_ok($$insert into public.device_commands (device_id, command, payload) values ('bbbbbbbb-0000-0000-0000-0000000000d2', 'RELAY_OFF', '{"branch":"b2"}')$$, 'B can command own pod');
select is(pg_temp.affected('update public.automation_rules set vacancy_timeout_min = 20'), '1', 'B can edit own rules');
select is(pg_temp.affected($$update public.profiles set tariff_mode = 'TOU'$$), '1', 'B can edit own profile');

-- Not signed in: nothing at all.
set local role anon;
select throws_ok('select count(*) from public.profiles', '42501', null, 'signed-out visitors cannot read profiles');
select throws_ok('select count(*) from public.telemetry_1s', '42501', null, 'signed-out visitors cannot read telemetry');
select throws_ok($$select public.replace_device_key('bbbbbbbb-0000-0000-0000-0000000000d2')$$, '42501', null, 'signed-out visitors cannot replace a key');
select throws_ok($$select public.register_device('TEST-C')$$, '42501', null, 'signed-out visitors cannot pair a pod');

select * from finish();
rollback;

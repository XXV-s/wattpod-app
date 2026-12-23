-- Rollup, retention, billing cycle, tariff band and standby rules against seeded old data.
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (id, email) values ('cccccccc-0000-0000-0000-000000000001', 'c@wattpod.test');
insert into public.devices (id, user_id, device_code, api_key_hash) values
  ('cccccccc-0000-0000-0000-0000000000d1', 'cccccccc-0000-0000-0000-000000000001', 'TEST-H', 'hash-h');
\set dev '''cccccccc-0000-0000-0000-0000000000d1'''
\set usr '''cccccccc-0000-0000-0000-000000000001'''

-- Two full buckets starting two hours ago, one reading a minute. Counter: 100.0 up by 0.01 each time,
-- then the meter resets to 0 at minute 20 and counts up from there.
create temp table b0 as select date_bin('15 minutes', now(), timestamptz '2000-01-01') - interval '2 hours' as t;
insert into public.telemetry_1s (device_id, user_id, recorded_at, main_w, b1_w, b2_w, b3_w, residual_w, nilm_ac_w, cumulative_kwh)
select :dev, :usr, b0.t + make_interval(mins => i), case when i < 15 then 1000 else 2000 end, 500, 200, 100, 200, 500,
  case when i < 20 then 100 + i * 0.01 else (i - 20) * 0.01 end
from b0, generate_series(0, 29) i;
-- One reading in the current, unfinished bucket.
insert into public.telemetry_1s (device_id, user_id, recorded_at, main_w, cumulative_kwh) values (:dev, :usr, now(), 1500, 0.19);

select public.rollup_15m();
select is((select count(*) from public.telemetry_15m where device_id = :dev), 2::bigint, 'two finished buckets, none for the unfinished one');
select is((select avg_main_w from public.telemetry_15m, b0 where device_id = :dev and bucket_start = b0.t), 1000::real, 'first bucket average');
select is((select avg_main_w from public.telemetry_15m, b0 where device_id = :dev and bucket_start = b0.t + interval '15 min'), 2000::real, 'second bucket average');
select is((select round(kwh_delta::numeric, 6) from public.telemetry_15m, b0 where device_id = :dev and bucket_start = b0.t), 0.14, 'first bucket energy');
-- Minutes 15-19 add 0.05 (including the step from minute 14), the reset adds 0, minutes 21-29 add 0.09.
select is((select round(kwh_delta::numeric, 6) from public.telemetry_15m, b0 where device_id = :dev and bucket_start = b0.t + interval '15 min'), 0.14, 'energy survives a meter reset');
select public.rollup_15m();
select is((select count(*) from public.telemetry_15m where device_id = :dev), 2::bigint, 'running it again adds nothing');

-- A later bucket must count the energy since the last reading before it.
insert into public.telemetry_1s (device_id, user_id, recorded_at, main_w, cumulative_kwh)
select :dev, :usr, b0.t + interval '45 min', 1000, 0.15 from b0;
select public.rollup_15m();
select is((select round(kwh_delta::numeric, 6) from public.telemetry_15m, b0 where device_id = :dev and bucket_start = b0.t + interval '45 min'), 0.06, 'a gap is not lost');

-- Summaries, as the owner.
set local role authenticated;
set local request.jwt.claims = '{"sub":"cccccccc-0000-0000-0000-000000000001","role":"authenticated"}';
select is((select round(sum(kwh)::numeric, 6) from public.usage_rows(:dev, '-infinity')), 0.38, 'history plus live readings, nothing counted twice');
select is((select round((ac + water_heater + kitchen + lighting + residual)::numeric, 6) from public.usage_breakdown(:dev, '-infinity')),
  (select round(total::numeric, 6) from public.usage_breakdown(:dev, '-infinity')), 'appliance parts add up to the total');
select is((select round((b1 + b2 + b3 + branch_residual)::numeric, 6) from public.usage_breakdown(:dev, '-infinity')),
  (select round(total::numeric, 6) from public.usage_breakdown(:dev, '-infinity')), 'circuit parts add up to the total');
reset role;

-- Retention boundaries.
insert into public.telemetry_1s (device_id, user_id, recorded_at) values
  (:dev, :usr, now() - interval '7 days 1 minute'), (:dev, :usr, now() - interval '6 days 23 hours');
insert into public.telemetry_15m (device_id, user_id, bucket_start, avg_main_w, avg_b1_w, avg_b2_w, avg_b3_w, kwh_delta) values
  (:dev, :usr, now() - interval '13 months 1 day', 1, 1, 1, 1, 1), (:dev, :usr, now() - interval '12 months 29 days', 1, 1, 1, 1, 1);
select public.purge_expired();
select is((select count(*) from public.telemetry_1s where device_id = :dev and recorded_at < now() - interval '7 days'), 0::bigint, 'readings over 7 days are gone');
select is((select count(*) from public.telemetry_1s where device_id = :dev), 33::bigint, 'newer readings are untouched');
select is((select count(*) from public.telemetry_15m where device_id = :dev and bucket_start < now() - interval '13 months'), 0::bigint, 'history over 13 months is gone');
select is((select count(*) from public.telemetry_15m where device_id = :dev), 4::bigint, 'newer history is untouched');

-- Tariff bands in Malaysia time. 23 Dec 2026 is a Wednesday, 26 Dec a Saturday.
select is(public.tariff_band_at('TOU', '2026-12-23 13:59:59+08'), 'OFF_PEAK', '13:59 weekday');
select is(public.tariff_band_at('TOU', '2026-12-23 14:00+08'), 'PEAK', '14:00 weekday');
select is(public.tariff_band_at('TOU', '2026-12-23 21:59:59+08'), 'PEAK', '21:59 weekday');
select is(public.tariff_band_at('TOU', '2026-12-23 22:00+08'), 'OFF_PEAK', '22:00 weekday');
select is(public.tariff_band_at('TOU', '2026-12-26 15:00+08'), 'OFF_PEAK', '15:00 Saturday');

-- Billing cycle in Malaysia time, including the hours when UTC is still on the previous day.
select is(public.cycle_start(1, '2027-01-01 00:30+08'), '2027-01-01 00:00+08'::timestamptz, 'new cycle starts at Malaysian midnight');
select is(public.cycle_start(15, '2027-01-14 12:00+08'), '2026-12-15 00:00+08'::timestamptz, 'before the billing day, last month''s cycle');

-- Standby Hunter: B1 never drops to 15 W, B2 does once.
update public.automation_rules set standby_hunter_enabled = true where device_id = :dev;
delete from public.telemetry_1s where device_id = :dev;
insert into public.telemetry_1s (device_id, user_id, recorded_at, b1_w, b2_w, b3_w)
select :dev, :usr, (date_trunc('day', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur') + make_interval(secs => i),
  40, case when i = 9000 then 2 else 40 end, 0 from generate_series(0, 21599) i;
select public.check_standby();
select is((select count(*) from public.action_logs where device_id = :dev and category = 'STANDBY_ALERT'), 1::bigint, 'one circuit is flagged');
select matches((select title from public.action_logs where device_id = :dev and category = 'STANDBY_ALERT'), '^Air-Conditioner', 'and it is the right one');
select is((select count(*) from cron.job where jobname like 'wattpod-%' and active), 4::bigint, 'all four jobs are scheduled');

select * from finish();
rollback;

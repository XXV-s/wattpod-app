-- Rollup, retention, overnight standby check, and the summaries the app reads.

-- Energy per reading: the rise in the meter's counter since the previous reading.
-- If the counter went down the meter was reset, so the new value is all new energy.
create function public.rollup_15m() returns void
language plpgsql security definer set search_path = '' as $$
declare
  d record;
  v_from timestamptz;
  v_until timestamptz := date_bin('15 minutes', now(), timestamptz '2000-01-01');
begin
  for d in select dev.id, dev.user_id, p.tariff_mode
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
        select t.*, lag(t.cumulative_kwh) over (order by t.recorded_at, t.id) as prev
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

create function public.purge_expired() returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.rollup_15m();  -- never delete readings that were not summarised yet
  delete from public.telemetry_1s where recorded_at < now() - interval '7 days';
  delete from public.telemetry_15m where bucket_start < now() - interval '13 months';
end $$;

-- Standby Hunter: a circuit that never dropped to the threshold between 00:00 and 06:00 MYT.
create function public.check_standby() returns void
language sql security definer set search_path = '' as $$
  with night as (
    select date_trunc('day', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur' as t0
  ), lows as (
    select d.id, d.user_id, d.branch_labels, a.standby_threshold_w as lim,
      min(t.b1_w) as b1, min(t.b2_w) as b2, min(t.b3_w) as b3
    from public.devices d
    join public.automation_rules a on a.device_id = d.id and a.standby_hunter_enabled
    cross join night n
    join public.telemetry_1s t on t.device_id = d.id
      and t.recorded_at >= n.t0 and t.recorded_at < n.t0 + interval '6 hours'
    group by d.id, d.user_id, d.branch_labels, a.standby_threshold_w
    having count(*) > 10800  -- at least half the night was measured
  )
  insert into public.action_logs (device_id, user_id, category, title, detail)
  select l.id, l.user_id, 'STANDBY_ALERT', (l.branch_labels->>c.k) || ' never switched off overnight',
    'Drew at least ' || round(c.w::numeric) || ' W all night (00:00–06:00).'
  from lows l cross join lateral (values ('b1', l.b1), ('b2', l.b2), ('b3', l.b3)) c(k, w)
  where c.w > l.lim
$$;

create function public.mark_offline() returns void
language sql security definer set search_path = '' as $$
  update public.devices set is_online = false where is_online and last_seen_at < now() - interval '30 seconds'
$$;

-- The functions below run with the caller's own rights, so row-level security still applies.

-- History plus the readings that have not been rolled up yet.
create function public.usage_rows(p_device uuid, p_from timestamptz)
returns table (at timestamptz, kwh double precision, b1 real, b2 real, b3 real,
  ac real, water_heater real, kitchen real, lighting real, residual real, band text)
language sql stable security invoker set search_path = '' as $$
  with cut as (
    select coalesce(max(bucket_start) + interval '15 minutes', '-infinity') as t
    from public.telemetry_15m where device_id = p_device
  ), mode as (
    select p.tariff_mode as m from public.profiles p where p.id = auth.uid()
  ), recent as (
    select t.*, lag(t.cumulative_kwh) over (order by t.recorded_at, t.id) as prev
    from public.telemetry_1s t, cut
    where t.device_id = p_device and t.recorded_at >= coalesce(
      (select max(x.recorded_at) from public.telemetry_1s x where x.device_id = p_device and x.recorded_at < cut.t), cut.t)
  )
  select h.bucket_start, h.kwh_delta, h.avg_b1_w, h.avg_b2_w, h.avg_b3_w, h.avg_nilm_ac_w,
    h.avg_nilm_water_heater_w, h.avg_nilm_kitchen_w, h.avg_nilm_lighting_w, h.avg_residual_w,
    public.tariff_band_at(mode.m, h.bucket_start)
  from public.telemetry_15m h, mode where h.device_id = p_device and h.bucket_start >= p_from
  union all
  select min(r.recorded_at),
    sum(case when r.prev is null then 0 when r.cumulative_kwh >= r.prev then r.cumulative_kwh - r.prev else r.cumulative_kwh end),
    avg(r.b1_w)::real, avg(r.b2_w)::real, avg(r.b3_w)::real, coalesce(avg(r.nilm_ac_w), 0)::real,
    coalesce(avg(r.nilm_water_heater_w), 0)::real, coalesce(avg(r.nilm_kitchen_w), 0)::real,
    coalesce(avg(r.nilm_lighting_w), 0)::real, avg(r.residual_w)::real,
    public.tariff_band_at(mode.m, date_bin('15 minutes', r.recorded_at, timestamptz '2000-01-01'))
  from recent r, cut, mode where r.recorded_at >= cut.t and r.recorded_at >= p_from
  group by date_bin('15 minutes', r.recorded_at, timestamptz '2000-01-01'), mode.m
$$;

create function public.cycle_start(p_day int, p_now timestamptz default now()) returns timestamptz
language sql stable set search_path = '' as $$
  select (case when extract(day from l) >= p_day then date_trunc('month', l)
               else date_trunc('month', l) - interval '1 month' end + make_interval(days => p_day - 1))
         at time zone 'Asia/Kuala_Lumpur'
  from (select p_now at time zone 'Asia/Kuala_Lumpur' as l) x
$$;

create function public.month_summary(p_device uuid)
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
  -- A pod fitted mid-month is projected from its first reading, not from days it never measured.
  select coalesce(u.kwh, 0), coalesce(u.peak, 0), coalesce(u.off_peak, 0),
    extract(epoch from now() - greatest(c.t0, coalesce(u.first_at, now())))::double precision / 86400,
    extract(day from ((c.t0 at time zone 'Asia/Kuala_Lumpur') + interval '1 month') - (c.t0 at time zone 'Asia/Kuala_Lumpur'))::int,
    c.t0
  from c, u
$$;

-- Splits measured energy by share of power, so the parts always add up to the metered total.
create function public.usage_breakdown(p_device uuid, p_from timestamptz)
returns table (total double precision, ac double precision, water_heater double precision, kitchen double precision,
  lighting double precision, residual double precision, b1 double precision, b2 double precision,
  b3 double precision, branch_residual double precision)
language sql stable security invoker set search_path = '' as $$
  with r as (
    select u.*, nullif(u.ac + u.water_heater + u.kitchen + u.lighting + u.residual, 0) as n,
      nullif(greatest(u.b1 + u.b2 + u.b3, u.ac + u.water_heater + u.kitchen + u.lighting + u.residual), 0) as m
    from public.usage_rows(p_device, p_from) u
  ), s as (
    select coalesce(sum(kwh), 0) as total,
      coalesce(sum(kwh * ac / n), 0) as ac, coalesce(sum(kwh * water_heater / n), 0) as wh,
      coalesce(sum(kwh * kitchen / n), 0) as ki, coalesce(sum(kwh * lighting / n), 0) as li,
      coalesce(sum(kwh * b1 / m), 0) as b1, coalesce(sum(kwh * b2 / m), 0) as b2, coalesce(sum(kwh * b3 / m), 0) as b3
    from r
  )
  select total, ac, wh, ki, li, greatest(0, total - ac - wh - ki - li),
    b1, b2, b3, greatest(0, total - b1 - b2 - b3) from s
$$;

-- Last 60 minutes in 10-second steps for the live chart.
create function public.last_hour(p_device uuid) returns table (at timestamptz, w real)
language sql stable security invoker set search_path = '' as $$
  select date_bin('10 seconds', recorded_at, timestamptz '2000-01-01') as at, avg(main_w)::real
  from public.telemetry_1s where device_id = p_device and recorded_at > now() - interval '1 hour'
  group by 1 order by 1
$$;

revoke execute on function public.rollup_15m(), public.purge_expired(), public.check_standby(), public.mark_offline()
  from public, anon, authenticated;
grant execute on function public.rollup_15m(), public.purge_expired(), public.check_standby(), public.mark_offline() to service_role;
revoke execute on function public.usage_rows(uuid, timestamptz), public.month_summary(uuid),
  public.usage_breakdown(uuid, timestamptz), public.last_hour(uuid),
  public.cycle_start(int, timestamptz), public.tariff_band_at(text, timestamptz) from public, anon;
grant execute on function public.usage_rows(uuid, timestamptz), public.month_summary(uuid),
  public.usage_breakdown(uuid, timestamptz), public.last_hour(uuid),
  public.cycle_start(int, timestamptz), public.tariff_band_at(text, timestamptz) to authenticated, service_role;

-- Schedules are in UTC. 19:00 UTC is 03:00 in Malaysia; 22:05 UTC is 06:05.
create extension if not exists pg_cron;
select cron.schedule('wattpod-rollup', '5 * * * *', 'select public.rollup_15m()');
select cron.schedule('wattpod-retention', '0 19 * * *', 'select public.purge_expired()');
select cron.schedule('wattpod-standby', '5 22 * * *', 'select public.check_standby()');
select cron.schedule('wattpod-offline', '* * * * *', 'select public.mark_offline()');

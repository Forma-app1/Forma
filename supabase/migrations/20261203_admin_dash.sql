-- داشبورد جواد: المبيعات والحسابات واستخدام تطبيق الآيفون. يرجع JSON وحدة.
-- ما يشتغل إلا لحساب جواد وفواز بعد ما يسجل دخول بالإيميل.
create or replace function public.admin_dash() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text; t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  select lower(email) into me from auth.users where id = auth.uid();
  if me is null or me not in ('mrjawad70@gmail.com', 'iifawaz77@gmail.com', 'iifawaz777@gmail.com') then return jsonb_build_object('err','no'); end if;
  with ev as (
    select install, name, (at at time zone 'Asia/Riyadh')::date d from app_events where platform = 'ios'
  ), first_seen as (
    select install, min(d) d0 from ev group by install
  ), days as (
    select g::date d from generate_series(t - 29, t, interval '1 day') g
  ), per as (
    select days.d,
      (select count(distinct install) from ev where ev.d = days.d) active,
      (select count(*) from first_seen f where f.d0 = days.d) installs,
      (select count(*) from ev where ev.d = days.d and name = 'food_add') food,
      (select count(*) from ev where ev.d = days.d and name = 'workout_done') workouts,
      (select count(*) from licenses l where (l.activated_at at time zone 'Asia/Riyadh')::date = days.d and l.plan = 'founder' and l.source = 'apple') sales,
      (select count(*) from auth.users u where (u.created_at at time zone 'Asia/Riyadh')::date = days.d) signups
    from days order by days.d
  ), ret as (
    select f.d0, count(*) n,
      count(*) filter (where exists (select 1 from ev where ev.install = f.install and ev.d = f.d0 + 1)) d1,
      count(*) filter (where exists (select 1 from ev where ev.install = f.install and ev.d between f.d0 + 6 and f.d0 + 8)) d7
    from first_seen f where f.d0 > t - 30 group by f.d0 order by f.d0 desc
  )
  select jsonb_build_object(
    'today', t,
    'sales_total', (select count(*) from licenses where source = 'apple' and plan = 'founder'),
    'sales_today', (select count(*) from licenses where source = 'apple' and plan = 'founder' and (activated_at at time zone 'Asia/Riyadh')::date = t),
    'sales_7d', (select count(*) from licenses where source = 'apple' and plan = 'founder' and activated_at > now() - interval '7 days'),
    'founders', (select count(*) from licenses where plan = 'founder'),
    'founders_zid', (select count(*) from licenses where plan = 'founder' and source <> 'apple'),
    'founders_left', public.founders_left(),
    'accounts', (select count(*) from auth.users),
    'accounts_today', (select count(*) from auth.users where (created_at at time zone 'Asia/Riyadh')::date = t),
    'installs', (select count(*) from first_seen),
    'installs_today', (select count(*) from first_seen where d0 = t),
    'active_today', (select count(distinct install) from ev where d = t),
    'active_7d', (select count(distinct install) from ev where d > t - 7),
    'food_7d', (select count(*) from ev where d > t - 7 and name = 'food_add'),
    'workouts_7d', (select count(*) from ev where d > t - 7 and name = 'workout_done'),
    'days', (select jsonb_agg(to_jsonb(per) order by per.d) from per),
    'retention', (select coalesce(jsonb_agg(to_jsonb(ret) order by ret.d0 desc), '[]'::jsonb) from ret),
    'recent', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select u.email, u.created_at, l.plan, l.source, l.activated_at
        from auth.users u left join licenses l on l.user_id = u.id
        order by greatest(u.created_at, coalesce(l.activated_at, u.created_at)) desc limit 25) x),
    'errors', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select message, last_ver, times, devices, last_seen from app_top_errors limit 8) x)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_dash() from public, anon;
grant execute on function public.admin_dash() to authenticated;

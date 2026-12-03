-- لوحة جواد v2: نفس الأرقام السابقة + بلس وأكواد المسوّقين + المسار (تثبيت ← حساب ← أول وجبة ← شاشة الاشتراك ← شراء)
-- + استخدام المزايا + طرق تسجيل الأكل + النسخ + أوقات الاستخدام + الثيمات.
create or replace function public.admin_dash() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text; t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  select lower(email) into me from auth.users where id = auth.uid();
  if me is null or me not in ('mrjawad70@gmail.com', 'iifawaz77@gmail.com', 'iifawaz777@gmail.com') then return jsonb_build_object('err','no'); end if;
  with ev as (
    select install, name, ver, props, at, (at at time zone 'Asia/Riyadh')::date d from app_events where platform = 'ios'
  ), first_seen as (
    select install, min(d) d0 from ev group by install
  ), f30 as (
    select install from first_seen where d0 > t - 30
  ), days as (
    select g::date d from generate_series(t - 29, t, interval '1 day') g
  ), per as (
    select days.d,
      (select count(distinct install) from ev where ev.d = days.d) active,
      (select count(*) from first_seen f where f.d0 = days.d) installs,
      (select count(*) from ev where ev.d = days.d and name = 'food_add') food,
      (select count(*) from ev where ev.d = days.d and name = 'workout_done') workouts,
      (select count(*) from licenses l where (l.activated_at at time zone 'Asia/Riyadh')::date = days.d and l.plan = 'founder' and l.source = 'apple') sales,
      (select count(*) from licenses l where (l.activated_at at time zone 'Asia/Riyadh')::date = days.d and l.plan = 'plus') subs,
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
    'plus_active', (select count(*) from licenses where plan = 'plus' and expires_at > now()),
    'plus_total', (select count(*) from licenses where plan = 'plus'),
    'accounts', (select count(*) from auth.users),
    'accounts_today', (select count(*) from auth.users where (created_at at time zone 'Asia/Riyadh')::date = t),
    'accounts_7d', (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'installs', (select count(*) from first_seen),
    'installs_today', (select count(*) from first_seen where d0 = t),
    'installs_7d', (select count(*) from first_seen where d0 > t - 7),
    'active_today', (select count(distinct install) from ev where d = t),
    'active_7d', (select count(distinct install) from ev where d > t - 7),
    'active_30d', (select count(distinct install) from ev where d > t - 30),
    'opens_7d', (select count(*) from ev where d > t - 7 and name = 'app_open'),
    'food_7d', (select count(*) from ev where d > t - 7 and name = 'food_add'),
    'workouts_7d', (select count(*) from ev where d > t - 7 and name = 'workout_done'),
    'funnel', jsonb_build_object(
      'installs', (select count(*) from f30),
      'signed', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'sign_in'),
      'first_meal', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('first_meal_done', 'food_add')),
      'paywall', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'paywall_view'),
      'bought', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('purchase_done', 'plus_start'))),
    'features', (select coalesce(jsonb_agg(x order by x.n7 desc, x.n desc), '[]'::jsonb) from (
        select name, count(*) filter (where d > t - 7) n7, count(distinct install) filter (where d > t - 7) u7, count(*) n, count(distinct install) u
        from ev where name not in ('app_open', 'lang') and name not like 'gate\_%' group by name) x),
    'food_via', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select coalesce(props->>'via', 'smart') via, count(*) n, count(distinct install) u from ev where name = 'food_add' and d > t - 30 group by 1) x),
    'versions', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select coalesce(ver, '?') ver, count(distinct install) users from ev where d > t - 7 group by 1) x),
    'hours', (select jsonb_agg(coalesce(h.n, 0) order by g) from generate_series(0, 23) g left join (
        select extract(hour from at at time zone 'Asia/Riyadh')::int hr, count(*) n from ev where name = 'app_open' and d > t - 14 group by 1) h on h.hr = g),
    'themes', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select th, count(*) n from (
          select distinct on (install) install, coalesce(props->>'theme', 'light') th from ev where name = 'app_open' and d > t - 30 order by install, at desc) z
        group by th) x),
    'days', (select jsonb_agg(to_jsonb(per) order by per.d) from per),
    'retention', (select coalesce(jsonb_agg(to_jsonb(ret) order by ret.d0 desc), '[]'::jsonb) from ret),
    'recent', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select u.email, u.created_at, u.last_sign_in_at, l.plan, l.source, l.activated_at, l.offer_code
        from auth.users u left join licenses l on l.user_id = u.id
        order by greatest(u.created_at, coalesce(l.activated_at, u.created_at)) desc limit 25) x),
    'codes', (select coalesce(jsonb_agg(x order by x.sales desc), '[]'::jsonb) from (
        select c.code, count(*) filter (where c.src = 'app') sales, count(*) filter (where c.src = 'acc') confirmed from (
          select props->>'code' code, 'app' src from app_events where name = 'offer_code' and coalesce(props->>'code', '') <> ''
          union all select offer_code, 'acc' from licenses where offer_code is not null) c
        group by c.code) x),
    'errors', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
        select message, last_ver, times, devices, last_seen from app_top_errors limit 8) x)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_dash() from public, anon;
grant execute on function public.admin_dash() to authenticated;

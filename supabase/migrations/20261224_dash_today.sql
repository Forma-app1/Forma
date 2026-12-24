-- لوحة الإدارة: البيع غير التجربة المجانية (24 ديسمبر 2026)
-- قبل: «مبيعات أبل» تعد كل سطر خطته founder، فتحسب الأيام الثلاثة المجانية بيعة وتنسى الأسبوعي والسنوي.
-- الحين: البيعة = دفعة حقيقية من أبل سعرها أكبر من صفر وما استرجعت. والتجربة = أي بداية مجانية.
-- عداد مقاعد المؤسسين ما تغير (قرار جواد). آمن لو انعاد. يحتاج 20261224_accounting.sql قبله.

-- البيعات الحقيقية بالريال. عملة ما نعرف سعرها: sar فاضي
create or replace function public._real_sales()
returns table(at timestamptz, d date, orig text, product text, kind text, sar numeric)
language sql stable security definer set search_path = public as $$
  select i.at, (i.at at time zone 'Asia/Riyadh')::date, i.orig, i.product, i.kind,
    round(i.price * (s.fx->>upper(coalesce(i.currency, 'SAR')))::numeric, 2)
  from iap_payments i cross join (select fx from acct_settings where id = 1) s
  where i.env = 'Production' and i.kind <> 'trial' and i.price > 0 and i.revoked_at is null
$$;
revoke all on function public._real_sales() from public, anon, authenticated;

-- بدايات التجارب المجانية: free3 = أول 3 أيام، y7 = أسبوع مجاني قبل الاشتراك
create or replace function public._free_trials()
returns table(at timestamptz, d date, orig text, product text, typ text)
language sql stable security definer set search_path = public as $$
  select i.at, (i.at at time zone 'Asia/Riyadh')::date, i.orig, i.product,
    case when i.product like '%.trial3' then 'free3' else 'y7' end
  from iap_payments i
  where i.env = 'Production' and i.revoked_at is null and (i.kind = 'trial' or i.product like '%.trial3')
$$;
revoke all on function public._free_trials() from public, anon, authenticated;

-- الأجهزة اللي دفعت فعلا: نربط حدث الشراء بأقرب عملية من أبل (3 دقايق)، ثم نشوف هل العملية فيها دفع.
-- كذا التجربة اللي تحولت لدفع تنحسب، ومشتريات Sandbox والتجارب ما تنحسب.
create or replace function public._paid_installs()
returns table(install text, paid_at timestamptz)
language sql stable security definer set search_path = public as $$
  with m as (
    select distinct on (e.id) e.install, p.orig
    from app_events e join iap_payments p
      on p.env = 'Production' and p.product not like '%.trial3' and p.at between e.at - interval '3 minutes' and e.at + interval '3 minutes'
    where e.platform = 'ios' and e.name in ('purchase_done', 'plus_start')
    order by e.id, abs(extract(epoch from p.at - e.at))
  )
  select m.install, min(r.at) from m join _real_sales() r on r.orig = m.orig group by m.install
$$;
revoke all on function public._paid_installs() from public, anon, authenticated;

create or replace function public.admin_dash() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text; t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  me := public._admin_email();
  if me is null then return jsonb_build_object('err','no'); end if;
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
      (select count(*) from _real_sales() x where x.d = days.d) sales,
      (select count(*) from _free_trials() x where x.d = days.d) trials,
      (select count(*) from auth.users u where (u.created_at at time zone 'Asia/Riyadh')::date = days.d) signups
    from days order by days.d
  ), real as (
    select * from _real_sales()
  ), ret as (
    select f.d0, count(*) n,
      count(*) filter (where exists (select 1 from ev where ev.install = f.install and ev.d = f.d0 + 1)) d1,
      count(*) filter (where exists (select 1 from ev where ev.install = f.install and ev.d between f.d0 + 6 and f.d0 + 8)) d7
    from first_seen f where f.d0 > t - 30 group by f.d0 order by f.d0 desc
  )
  select jsonb_build_object(
    'today', t,
    'sales_total', (select count(*) from real),
    'sales_today', (select count(*) from real where real.d = t),
    'sales_7d', (select count(*) from real where real.d > t - 7),
    'founders', (select count(*) from licenses where plan = 'founder'),
    'founders_zid', (select count(*) from licenses where plan = 'founder' and source <> 'apple'),
    'founders_left', public.founders_left(),
    'founders_free', (select count(*) from licenses where plan = 'founder' and product like '%.trial3'),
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
        select u.email, u.created_at, u.last_sign_in_at, l.plan, l.source, l.activated_at, l.offer_code,
          (l.trial or coalesce(l.product, '') like '%.trial3') as trial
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

create or replace function public.admin_biz() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  with pay as (
    select * from iap_payments where env = 'Production'
  ), paid as (
    select at, d, orig, product, kind, coalesce(sar, 0) price from _real_sales()
  ), payers as (
    select install from _paid_installs()
  ), lic as (
    select * from licenses where source = 'apple' and env is distinct from 'Sandbox'
  ), subs as (
    select * from lic where plan = 'plus'
  ), ev as (
    select install, name, ver, at, (at at time zone 'Asia/Riyadh')::date d from app_events where platform = 'ios'
  ), first_seen as (
    select distinct on (install) install, d d0, coalesce(ver, '?') v0 from ev order by install, at
  ), f30 as (
    select install from first_seen where d0 > t - 30
  ), trials as (
    select orig, min(at) as at from pay where kind = 'trial' group by orig
  ), days as (
    select g::date d from generate_series(t - 29, t, interval '1 day') g
  )
  select jsonb_build_object(
    'gross_total', (select coalesce(sum(price), 0) from paid),
    'gross_30d', (select coalesce(sum(price), 0) from paid where d > t - 30),
    'gross_7d', (select coalesce(sum(price), 0) from paid where d > t - 7),
    'gross_today', (select coalesce(sum(price), 0) from paid where d = t),
    'payments', (select count(*) from paid),
    'refunds', (select count(*) from pay where revoked_at is not null and kind <> 'trial' and price > 0),
    'refunds_amount', (select coalesce(sum(price), 0) from pay where revoked_at is not null and kind <> 'trial' and price > 0),
    'by_product', (select coalesce(jsonb_agg(x order by x.gross desc), '[]'::jsonb) from (
        select product, count(*) n, sum(price) gross, count(*) filter (where kind = 'renew') renews from paid group by product) x),
    'rev_days', (select jsonb_agg(jsonb_build_object('d', days.d, 'v', coalesce((select sum(price) from paid where paid.d = days.d), 0)) order by days.d) from days),
    -- الاشتراكات
    'mrr', (select coalesce(sum(case when product like '%yearly%' then price / 12 when product like '%weekly%' then price * 52 / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'subs_paid', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial),
    'subs_monthly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%monthly%'),
    'subs_weekly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%weekly%'),
    'subs_yearly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%yearly%'),
    'subs_trial', (select count(*) from subs where expires_at > now() and revoked_at is null and trial),
    'subs_ending', (select count(*) from subs where expires_at > now() and revoked_at is null and auto_renew = false),
    'subs_lost_30d', (select count(*) from subs where expires_at between now() - interval '30 days' and now() and revoked_at is null),
    'subs_unknown', (select count(*) from subs where product is null),
    -- التجارب
    'trials_total', (select count(*) from trials),
    'trials_30d', (select count(*) from trials where at > now() - interval '30 days'),
    'trials_converted', (select count(*) from subs s join trials tr on s.hash = 'apple-sub:' || tr.orig where s.converted_at is not null),
    'trials_canceled', (select count(*) from subs where trial and auto_renew = false and expires_at > now()),
    'trials_lost', (select count(*) from subs s join trials tr on s.hash = 'apple-sub:' || tr.orig where s.converted_at is null and s.expires_at < now()),
    -- المؤسسين
    'founders_apple', (select count(*) from lic where plan = 'founder' and revoked_at is null and coalesce(product, '') not like '%.trial3'),
    'founders_other', (select count(*) from licenses where plan = 'founder' and source <> 'apple'),
    'unlinked', (select count(*) from lic where user_id is null and plan in ('founder', 'plus') and revoked_at is null
        and not trial and coalesce(product, '') not like '%.trial3'),
    -- الرحلة الجديدة (من ثبّت آخر 30 يوم)
    'funnel', jsonb_build_object(
      'installs', (select count(*) from f30),
      'plan', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'plan_view'),
      'meal_view', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'first_meal_view'),
      'meal', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('first_meal_done', 'food_add')),
      'paywall', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('trial_view', 'paywall_view', 'lock_view')),
      'trial', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('trial_start', 'days_free_start')),
      'founder_offer', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'founder_offer_view'),
      'bought', (select count(*) from f30 where install in (select install from payers))),
    -- الشراء حسب أول نسخة نزّلها
    'by_version', (select coalesce(jsonb_agg(x order by x.v), '[]'::jsonb) from (
        select f.v0 v, count(*) installs,
          count(*) filter (where exists (select 1 from ev e where e.install = f.install and e.name in ('trial_view', 'paywall_view', 'lock_view'))) saw,
          count(*) filter (where exists (select 1 from ev e where e.install = f.install and e.name in ('trial_start', 'days_free_start'))) trial,
          count(*) filter (where f.install in (select install from payers)) bought
        from first_seen f where f.d0 > t - 60 group by f.v0) x),
    -- تكلفة الذكاء (تقديرية): بحث نصي 0.004$، صورة أو ملصق أو منيو 0.015$، الدولار 3.75 ريال
    'ai', (select jsonb_build_object(
        'text', count(*) filter (where name = 'ai_text'),
        'image', count(*) filter (where name in ('photo_use', 'ai_label', 'menu_use')),
        'users', count(distinct install) filter (where name in ('ai_text', 'photo_use', 'ai_label', 'menu_use')),
        'cost', round(((count(*) filter (where name = 'ai_text')) * 0.004 + (count(*) filter (where name in ('photo_use', 'ai_label', 'menu_use'))) * 0.015) * 3.75, 2))
      from ev where d > t - 30),
    'active_30d', (select count(distinct install) from ev where d > t - 30),
    'notes_30d', (select count(*) from iap_notes where at > now() - interval '30 days'),
    'last_note', (select max(at) from iap_notes)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_biz() from public, anon;
grant execute on function public.admin_biz() to authenticated;

create or replace function public.admin_ceo() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  with ev as (
    select install, name, (at at time zone 'Asia/Riyadh')::date d, at from app_events where platform = 'ios'
  ), fs as (
    select install, min(d) d0 from ev group by install
  ), c as (
    select f.install, f.d0,
      exists (select 1 from ev e where e.install = f.install and e.name in ('first_meal_done', 'food_add')) ate,
      exists (select 1 from ev e where e.install = f.install and e.d between f.d0 + 6 and f.d0 + 8) back
    from fs f where f.d0 between t - 21 and t - 1
  ), fp as (
    select orig, min(d) d from _real_sales() group by orig
  ), subs as (
    select * from licenses where source = 'apple' and plan = 'plus' and env is distinct from 'Sandbox'
  ), lic as (
    select * from licenses where source = 'apple' and env is distinct from 'Sandbox'
  )
  select jsonb_build_object(
    'inst', (select count(*) from c where d0 between t - 7 and t - 1),
    'inst_p', (select count(*) from c where d0 between t - 14 and t - 8),
    'ate', (select count(*) from c where d0 between t - 7 and t - 1 and ate),
    'ate_p', (select count(*) from c where d0 between t - 14 and t - 8 and ate),
    'buy', (select count(*) from fp where fp.d between t - 7 and t - 1),
    'buy_p', (select count(*) from fp where fp.d between t - 14 and t - 8),
    'ret_n', (select count(*) from c where d0 between t - 14 and t - 8),
    'ret', (select count(*) from c where d0 between t - 14 and t - 8 and back),
    'ret_pn', (select count(*) from c where d0 between t - 21 and t - 15),
    'ret_p', (select count(*) from c where d0 between t - 21 and t - 15 and back),
    'mrr', (select coalesce(sum(case when product like '%yearly%' then price / 12 when product like '%weekly%' then price * 52 / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'mrr_p', (select coalesce(sum(case when product like '%yearly%' then price / 12 when product like '%weekly%' then price * 52 / 12 else price end), 0) from subs
        where activated_at <= now() - interval '7 days' and expires_at > now() - interval '7 days' and revoked_at is null
          and not trial and not coalesce(converted_at > now() - interval '7 days', false)),
    'bad', (select count(*) from lic where canceled_at > now() - interval '7 days')
         + (select count(*) from lic where revoked_at > now() - interval '7 days'),
    'bad_p', (select count(*) from lic where canceled_at between now() - interval '14 days' and now() - interval '7 days')
         + (select count(*) from lic where revoked_at between now() - interval '14 days' and now() - interval '7 days')
  ) into r;
  return r;
end $$;
revoke all on function public.admin_ceo() from public, anon;
grant execute on function public.admin_ceo() to authenticated;

create or replace function public.admin_users() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text;
begin
  me := public._admin_email();
  if me is null then return jsonb_build_object('err','no'); end if;
  return coalesce((select jsonb_agg(x order by x.created_at desc) from (
    select
      nullif(trim(d.data->'profile'->>'name'), '') as name,
      u.email,
      public._acc_plan(u.id) as plan,
      exists (select 1 from licenses l where l.user_id = u.id and l.plan = 'plus' and l.trial and l.expires_at > now()) as trial,
      u.created_at,
      greatest(u.last_sign_in_at, d.updated_at) as last_seen
    from auth.users u
    left join lateral (
      select data, updated_at from account_data where user_id = u.id order by updated_at desc limit 1
    ) d on true
  ) x), '[]'::jsonb);
end $$;
revoke all on function public.admin_users() from public, anon;
grant execute on function public.admin_users() to authenticated;

-- ===== تبويب «اليوم» و«التسويق» =====
create or replace function public.admin_today() returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  with sale as (
    select * from _real_sales()
  ), tri as (
    select * from _free_trials()
  ), fs as (
    select install, min((at at time zone 'Asia/Riyadh')::date) d0 from app_events where platform = 'ios' group by install
  ), fst as (
    -- أول 3 أيام: وقت البداية لكل جهاز
    select install, min(at) at from app_events where platform = 'ios' and name = 'days_free_start' group by install
  ), seen as (
    select distinct install from app_events where platform = 'ios' and name in ('days_free_view', 'days_free_start')
  ), lck as (
    select distinct install from app_events where platform = 'ios' and name = 'lock_view'
  ), fail as (
    select name, install, at from app_events where platform = 'ios' and name in ('apple_fail', 'photo_fail', 'days_free_fail') and at > now() - interval '24 hours'
  ), feed as (
    select s.at, 'sale' typ, s.product, case when s.kind = 'renew' and exists (select 1 from tri where tri.orig = s.orig)
        and not exists (select 1 from sale o where o.orig = s.orig and o.at < s.at) then 'convert' else s.kind end sub, s.sar from sale s
    union all select at, 'trial', product, typ, null from tri
    union all select revoked_at, 'refund', product, kind, price from iap_payments
      where env = 'Production' and revoked_at is not null and kind <> 'trial' and price > 0
    union all select canceled_at, 'cancel', product, case when trial then 'trial' else 'paid' end, null from licenses
      where source = 'apple' and env is distinct from 'Sandbox' and canceled_at is not null
  ), codes as (
    select m.name, max(m.who) who, array_agg(distinct x.c) filter (where x.c is not null) cs from (
      select c.name, a.name who, c.yearly, c.weekly from promo_codes c left join acct_marketers a on a.code = c.name
      union all select a.code, a.name, null, null from acct_marketers a where not exists (select 1 from promo_codes c where c.name = a.code)
    ) m cross join lateral (values (m.name), (m.yearly), (m.weekly)) x(c) group by m.name
  ), web as (
    select install, name, props, (at at time zone 'Asia/Riyadh')::date d from app_events
    where platform = 'web' and name in ('promo_view', 'promo_open', 'home_view', 'home_store')
  ), csale as (
    select upper(l.offer_code) code, s.d, s.sar from sale s join licenses l on l.hash in ('apple-sub:' || s.orig, 'apple:' || s.orig)
    where l.offer_code is not null
  )
  select jsonb_build_object(
    'today', jsonb_build_object(
      'sales', (select count(*) from sale where d = t), 'sar', (select coalesce(sum(sar), 0) from sale where d = t),
      'trials', (select count(*) from tri where d = t), 'installs', (select count(*) from fs where d0 = t)),
    'yday', jsonb_build_object(
      'sales', (select count(*) from sale where d = t - 1), 'sar', (select coalesce(sum(sar), 0) from sale where d = t - 1),
      'trials', (select count(*) from tri where d = t - 1), 'installs', (select count(*) from fs where d0 = t - 1)),
    -- أول 3 أيام ثم القفل (من الأحداث، لكل جهاز)
    'free3', jsonb_build_object(
      'seen', (select count(*) from seen),
      'started', (select count(*) from fst),
      'running', (select count(*) from fst where at > now() - interval '3 days'),
      'ending', (select count(*) from fst where at > now() - interval '3 days' and at <= now() - interval '2 days'),
      'next_end', (select min(at) + interval '3 days' from fst where at > now() - interval '3 days'),
      'ended', (select count(*) from fst where at <= now() - interval '3 days'),
      'locked', (select count(*) from fst join lck using (install)),
      'paid', (select count(*) from fst join _paid_installs() p using (install) where p.paid_at > fst.at)),
    -- أسبوع السنوي المجاني (من أبل)
    'y7', (select jsonb_build_object(
      'running', count(*) filter (where expires_at > now()),
      'canceled', count(*) filter (where expires_at > now() and auto_renew = false),
      'ending', count(*) filter (where expires_at between now() and now() + interval '48 hours' and coalesce(auto_renew, true)),
      'ending_sar', coalesce(sum(price) filter (where expires_at between now() and now() + interval '48 hours' and coalesce(auto_renew, true)), 0))
      from licenses where source = 'apple' and env is distinct from 'Sandbox' and plan = 'plus' and trial and revoked_at is null),
    'fail', jsonb_build_object(
      'apple', (select count(distinct install) from fail where name = 'apple_fail'),
      'photo', (select count(distinct install) from fail where name = 'photo_fail'),
      'free', (select count(distinct install) from fail where name = 'days_free_fail'),
      'crash', (select count(distinct install) from app_errors where platform = 'ios' and last_at > now() - interval '24 hours')),
    'feed', (select coalesce(jsonb_agg(x order by x.at desc), '[]'::jsonb) from (select * from feed order by at desc limit 40) x),
    'codes', (select coalesce(jsonb_agg(x order by x.sales desc, x.views desc, x.name), '[]'::jsonb) from (
      select c.name, c.who,
        (select count(distinct w.install) from web w where w.name = 'promo_view' and upper(w.props->>'code') = c.name) views,
        (select count(distinct w.install) from web w where w.name = 'promo_view' and upper(w.props->>'code') = c.name and w.d = t) views_today,
        (select count(distinct w.install) from web w where w.name = 'promo_open' and upper(w.props->>'code') = c.name) opens,
        (select count(*) from csale s where s.code = any(c.cs)) sales,
        (select coalesce(sum(s.sar), 0) from csale s where s.code = any(c.cs)) sar
      from codes c) x),
    'site', (select coalesce(jsonb_agg(x order by x.views desc), '[]'::jsonb) from (
      select coalesce(nullif(lower(props->>'s'), ''), '') src,
        count(distinct install) filter (where name = 'home_view') views, count(distinct install) filter (where name = 'home_store') store
      from web where name in ('home_view', 'home_store') and d > t - 30 group by 1) x)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_today() from public, anon;
grant execute on function public.admin_today() to authenticated;

-- مراجعة 22 ديسمبر 2026: أمان التجربة المجانية، ولوحة الإدارة، وحذف البيانات. آمن لو انعاد.

-- ===== 1) التجربة المجانية: حد لكل شبكة وحد كلي باليوم =====
-- قبل: العداد على رقم الجهاز بس، والرقم يجي من الطلب نفسه. يعني أي سكربت يغيّر الرقم كل مرة
-- ويصور بلا نهاية ويخلص رصيد OpenRouter على المشتركين.
-- الحين: 3 لكل جهاز، وفوقها حد لكل شبكة (p_ip بصمة مو العنوان نفسه) وحد كلي باليوم.
-- يرجع الباقي، أو -1 لو خلصت تجربة الجهاز، أو -2 لو وصلنا حد اليوم.
drop function if exists public.free_taste(text, int);
create or replace function public.free_taste(p_key text, p_max int, p_ip text default null, p_ip_max int default 60, p_day_max int default 600)
returns int language plpgsql security definer set search_path = public as $$
declare
  c int;
  d date := (now() at time zone 'Asia/Riyadh')::date;
  kind text := split_part(coalesce(p_key, ''), ':', 2);
begin
  if p_key is null or length(p_key) > 100 then return -1; end if;
  select n into c from photo_usage where hash = p_key and day = date '2000-01-01';
  if coalesce(c, 0) >= p_max then return -1; end if;

  insert into photo_usage(hash, day, n) values ('tasteall:' || kind, d, 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1
  returning n into c;
  -- أول تجربة باليوم: ننظف عدادات الشبكات القديمة
  if c = 1 then delete from photo_usage where hash like 'tasteip:%' and day < d - 2; end if;
  if c > p_day_max then return -2; end if;

  if coalesce(p_ip, '') <> '' then
    insert into photo_usage(hash, day, n) values ('tasteip:' || kind || ':' || left(p_ip, 32), d, 1)
    on conflict (hash, day) do update set n = photo_usage.n + 1
    returning n into c;
    if c > p_ip_max then return -2; end if;
  end if;

  insert into photo_usage(hash, day, n) values (p_key, date '2000-01-01', 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1
  returning n into c;
  if c > p_max then return -1; end if;
  return p_max - c;
end $$;
revoke all on function public.free_taste(text, int, text, int, int) from public, anon, authenticated;
grant execute on function public.free_taste(text, int, text, int, int) to service_role;

-- الذكاء تعطل وما رد: نرجّع المحاولة للمستخدم (تجربة مجانية، أو صورة أو سؤال من حد اليوم)
create or replace function public.usage_back(p_key text, p_free boolean default false) returns void
language sql security definer set search_path = public as $$
  update photo_usage set n = greatest(n - 1, 0)
   where hash = p_key and day = case when p_free then date '2000-01-01' else (now() at time zone 'Asia/Riyadh')::date end
$$;
revoke all on function public.usage_back(text, boolean) from public, anon, authenticated;
grant execute on function public.usage_back(text, boolean) to service_role;

-- جدول trials انشأ من لوحة Supabase وما كان في الريبو: نتأكد إنه مقفل مثل غيره
alter table if exists public.trials enable row level security;

-- ===== 2) «امسح كل البيانات» يمسحها من السيرفر بعد =====
-- قبل: التطبيق يقول «ما تقدر ترجعها»، والسيرفر كان يحتفظ بآخر 30 نسخة منها.
create or replace function public._ad_hist() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (new.data->>'_wiped') = 'true' and jsonb_typeof(new.data->'profile') is distinct from 'object' then
    delete from account_data_hist where user_id = old.user_id and slot = old.slot;
    return new;
  end if;
  if old.data is distinct from new.data then
    insert into account_data_hist(user_id, slot, data, ts) values (old.user_id, old.slot, old.data, old.ts);
    delete from account_data_hist h where h.user_id = old.user_id and h.slot = old.slot
      and h.id not in (select id from account_data_hist where user_id = old.user_id and slot = old.slot order by id desc limit 30);
  end if;
  return new;
end $$;
revoke all on function public._ad_hist() from public, anon, authenticated;

-- ===== 3) حذف الحساب: ما يبقى إيميله ولا عداداته =====
-- قبل: العضوية اليدوية تبقى باسم 'manual:' + الإيميل، وعدادات الذكاء تبقى برقم الحساب.
create or replace function public.acc_delete() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare u uuid := auth.uid();
begin
  if u is null then return jsonb_build_object('err','auth'); end if;
  update sale_alerts set hash = null where hash in (select hash from licenses where user_id = u and hash like 'manual:%@%');
  update licenses set user_id = null,
    hash = case when hash like 'manual:%@%' then 'manual:deleted:' || left(encode(sha256(convert_to(hash, 'UTF8')), 'hex'), 24) else hash end
   where user_id = u;
  delete from account_data_hist where user_id = u;
  delete from account_link_fails where user_id = u;
  delete from photo_usage where hash in ('acc:' || u, 'txt:' || u, 'coach:' || u);
  delete from auth.users where id = u;   -- account_data و account_devices تنحذف معه (cascade)
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.acc_delete() from public, anon;
grant execute on function public.acc_delete() to authenticated;

-- ===== 4) لوحة الإدارة: admin_dash و admin_users لإيميل مؤكد بس =====
-- ملف 20261217 صلّح _admin_email، وهالدالتين كانوا يقرون الإيميل لحالهم بدون ما يتأكدون.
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

-- ===== 5) الدخل الشهري: اشتراك المؤسس السنوي (plus.yearly.founder) كان ينحسب كأنه شهري =====
create or replace function public.admin_biz() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  with pay as (
    select *, (at at time zone 'Asia/Riyadh')::date d from iap_payments where env = 'Production'
  ), paid as (
    select * from pay where kind <> 'trial' and revoked_at is null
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
    'refunds', (select count(*) from pay where revoked_at is not null and kind <> 'trial'),
    'refunds_amount', (select coalesce(sum(price), 0) from pay where revoked_at is not null and kind <> 'trial'),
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
    'founders_apple', (select count(*) from lic where plan = 'founder' and revoked_at is null),
    'founders_other', (select count(*) from licenses where plan = 'founder' and source <> 'apple'),
    'unlinked', (select count(*) from lic where user_id is null and plan in ('founder', 'plus') and revoked_at is null),
    -- الرحلة الجديدة (من ثبّت آخر 30 يوم)
    'funnel', jsonb_build_object(
      'installs', (select count(*) from f30),
      'plan', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'plan_view'),
      'meal_view', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'first_meal_view'),
      'meal', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('first_meal_done', 'food_add')),
      'paywall', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('trial_view', 'paywall_view')),
      'trial', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'trial_start'),
      'founder_offer', (select count(distinct e.install) from ev e join f30 using (install) where e.name = 'founder_offer_view'),
      'bought', (select count(distinct e.install) from ev e join f30 using (install) where e.name in ('purchase_done', 'plus_start'))),
    -- الشراء حسب أول نسخة نزّلها
    'by_version', (select coalesce(jsonb_agg(x order by x.v), '[]'::jsonb) from (
        select f.v0 v, count(*) installs,
          count(*) filter (where exists (select 1 from ev e where e.install = f.install and e.name in ('trial_view', 'paywall_view'))) saw,
          count(*) filter (where exists (select 1 from ev e where e.install = f.install and e.name = 'trial_start')) trial,
          count(*) filter (where exists (select 1 from ev e where e.install = f.install and e.name in ('purchase_done', 'plus_start'))) bought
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
      exists (select 1 from ev e where e.install = f.install and e.name in ('purchase_done', 'plus_start')) bought,
      exists (select 1 from ev e where e.install = f.install and e.d between f.d0 + 6 and f.d0 + 8) back
    from fs f where f.d0 between t - 21 and t - 1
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
    'buy', (select count(*) from c where d0 between t - 7 and t - 1 and bought),
    'buy_p', (select count(*) from c where d0 between t - 14 and t - 8 and bought),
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

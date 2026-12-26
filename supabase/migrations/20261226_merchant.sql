-- أدوات التاجر في لوحة الإدارة (26 ديسمبر 2026)
-- 1) ليش ما اشتركوا (lock_why)  2) وين عرفونا (src_pick)  3) اتفاقات المسوّقين  4) سجل التغييرات قبل وبعد
-- 5) ربح العميل الواحد  6) إنذار لو خرب الدفع  7) تقييم المتجر
-- آمن لو انعاد. يحتاج 20261224_dash_today.sql و 20261224_accounting.sql قبله. المستودع عام: بدون مبالغ ولا نسب هنا.

-- ===== اتفاقات المسوّقين =====
alter table public.acct_marketers add column if not exists signed boolean not null default false;

create or replace function public.admin_marketer_signed(p_code text, p_signed boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  update acct_marketers set signed = coalesce(p_signed, false), updated_by = a, updated_at = now() where code = p_code;
  return jsonb_build_object('ok', found);
end $$;
revoke all on function public.admin_marketer_signed(text, boolean) from public, anon;
grant execute on function public.admin_marketer_signed(text, boolean) to authenticated;

-- ===== سجل التغييرات =====
create table if not exists public.biz_changes(
  id bigserial primary key,
  at date not null,
  title text not null check (length(title) between 2 and 120),
  created_by text, created_at timestamptz not null default now(),
  deleted_at timestamptz
);
alter table public.biz_changes enable row level security;
revoke all on public.biz_changes from anon, authenticated;
revoke all on sequence public.biz_changes_id_seq from anon, authenticated;

insert into public.biz_changes(at, title, created_by)
select v.at, v.title, 'start' from (values
  (date '2026-12-10', 'نسخة 1.2: رحلة المستخدم الجديد'),
  (date '2026-12-12', 'نسخة 1.3'),
  (date '2026-12-14', 'نسخة 1.4'),
  (date '2026-12-22', 'نسخة 1.7: 3 أيام مجانا ثم القفل، والاشتراك الأسبوعي'),
  (date '2026-12-24', 'نسخة 1.8: البداية بدون حساب، وكود المسوّق'),
  (date '2026-12-26', 'أجهزة فحص أبل ما تنحسب تثبيت')
) v(at, title) where not exists (select 1 from public.biz_changes);

create or replace function public.admin_change_add(p_at date, p_title text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  if p_at is null or p_at < date '2026-11-01' or p_at > (now() at time zone 'Asia/Riyadh')::date or length(btrim(coalesce(p_title,''))) < 2 then
    return jsonb_build_object('err','bad'); end if;
  insert into biz_changes(at, title, created_by) values (p_at, left(btrim(p_title), 120), a);
  return jsonb_build_object('ok', true);
end $$;
-- الحذف يخفي السطر وما يمسحه
create or replace function public.admin_change_del(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  update biz_changes set deleted_at = now() where id = p_id and deleted_at is null;
  return jsonb_build_object('ok', found);
end $$;
revoke all on function public.admin_change_add(date, text) from public, anon;
revoke all on function public.admin_change_del(bigint) from public, anon;
grant execute on function public.admin_change_add(date, text) to authenticated;
grant execute on function public.admin_change_del(bigint) to authenticated;

-- ===== تقييم المتجر (سطر باليوم، تكتبه دالة sale-alert) =====
create table if not exists public.app_rating(
  d date primary key, avg numeric(3,2) not null, n int not null
);
alter table public.app_rating enable row level security;
revoke all on public.app_rating from anon, authenticated;

-- ===== الإنذار =====
create table if not exists public.watch_alerts(
  id bigserial primary key,
  key text not null, title text not null, body text not null,
  at timestamptz not null default now(), sent_at timestamptz, cleared_at timestamptz
);
create table if not exists public.watch_state(id int primary key default 1 check (id = 1), last_run timestamptz);
insert into public.watch_state(id) values (1) on conflict do nothing;
alter table public.watch_alerts enable row level security;
alter table public.watch_state enable row level security;
revoke all on public.watch_alerts, public.watch_state from anon, authenticated;
revoke all on sequence public.watch_alerts_id_seq from anon, authenticated;

-- شي خربان (p_on): ننبه مرة، وما نكرر نفس الإنذار قبل p_gap. ولما ينصلح نقفله
create or replace function public._watch_set(p_key text, p_on boolean, p_title text, p_body text, p_gap interval) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(p_on, false) then
    if not exists (select 1 from watch_alerts where key = p_key and at > now() - p_gap) then
      update watch_alerts set cleared_at = now() where key = p_key and cleared_at is null;
      insert into watch_alerts(key, title, body) values (p_key, p_title, p_body);
    end if;
  else
    update watch_alerts set cleared_at = now() where key = p_key and cleared_at is null;
  end if;
end $$;
revoke all on function public._watch_set(text, boolean, text, text, interval) from public, anon, authenticated;

-- «جهازين»، «5 أجهزة»، «12 جهاز»
create or replace function public._ar_dev(n int) returns text language sql immutable as $$
  select case when n = 1 then 'جهاز واحد' when n = 2 then 'جهازين' when n <= 10 then n || ' أجهزة' else n || ' جهاز' end
$$;
revoke all on function public._ar_dev(int) from public, anon, authenticated;

create or replace function public._watch_run() returns void
language plpgsql security definer set search_path = public as $$
declare
  hr int := extract(hour from now() at time zone 'Asia/Riyadh')::int;
  awake boolean := hr between 10 and 22;
  buyf int; buyok int; emp int; fre int; pho int; cra int; ev int; usual numeric; lastsale timestamptz; lck int;
begin
  select count(distinct install) filter (where name = 'buy_fail'),
         count(distinct install) filter (where name = 'store_empty'),
         count(distinct install) filter (where name = 'days_free_fail'),
         count(distinct install) filter (where name = 'photo_fail' and coalesce(props->>'to', '') <> 'paywall')
    into buyf, emp, fre, pho
    from app_events where platform = 'ios' and at > now() - interval '3 hours';
  select count(*) into buyok from iap_payments where env = 'Production' and at > now() - interval '3 hours';
  select count(distinct install) into cra from app_errors where platform = 'ios' and last_at > now() - interval '3 hours';

  -- يوقف البيع: ننبه بأي وقت
  perform _watch_set('buy', buyf >= 2 and buyok = 0, '🔴 الدفع يفشل', _ar_dev(buyf) || ' حاولوا يدفعون آخر 3 ساعات وما كمل ولا واحد.', interval '6 hours');
  perform _watch_set('store', emp >= 2, '🔴 الأسعار ما تطلع', _ar_dev(emp) || ' ما طلعت لهم الأسعار من أبل آخر 3 ساعات، فما يقدرون يشتركون.', interval '6 hours');
  perform _watch_set('free', fre >= 2, '🔴 الأيام المجانية ما تبدأ', _ar_dev(fre) || ' طلع لهم خطأ أول ما ضغطوا «ابدأ»، آخر 3 ساعات.', interval '6 hours');
  perform _watch_set('crash', cra >= 3, '🔴 التطبيق يعطل', _ar_dev(cra) || ' تعطل عندهم التطبيق آخر 3 ساعات.', interval '6 hours');
  perform _watch_set('photo', pho >= 3, '🟠 تصوير الأكل واقف', _ar_dev(pho) || ' فشل عندهم التصوير آخر 3 ساعات. شيّك رصيد الذكاء.', interval '12 hours');

  -- الباقي ينتظر الصبح
  if awake then
    select count(*) into ev from app_events where platform = 'ios' and at > now() - interval '5 hours';
    select count(*) / 7.0 into usual from app_events e, generate_series(1, 7) g
      where e.platform = 'ios' and e.at > now() - make_interval(days => g, hours => 5) and e.at <= now() - make_interval(days => g);
    perform _watch_set('silent', ev = 0 and usual >= 15, '🟠 التطبيق ساكت', 'ما وصلنا أي نشاط من 5 ساعات، والعادة فيه نشاط بهالوقت.', interval '12 hours');

    select max(at) into lastsale from _real_sales();
    select count(distinct install) into lck from app_events where platform = 'ios' and name = 'lock_view' and at > now() - interval '3 days';
    perform _watch_set('nosale', hr >= 19 and lastsale < now() - interval '3 days' and lck >= 5,
      '🟠 3 أيام بدون بيعة', lck || ' وصلوا لشاشة القفل وما دفع منهم أحد. شف «ليش ما اشتركوا» في اللوحة.', interval '3 days');
  end if;

  update watch_state set last_run = now() where id = 1;
  if exists (select 1 from watch_alerts where sent_at is null and at > now() - interval '6 hours')
     or (awake and not exists (select 1 from app_rating where d = (now() at time zone 'Asia/Riyadh')::date)) then
    perform net.http_post(url := 'https://ywqguielxzzpqubgneoa.supabase.co/functions/v1/sale-alert',
      headers := '{"Content-Type":"application/json"}'::jsonb, body := '{}'::jsonb);
  end if;
end $$;
revoke all on function public._watch_run() from public, anon, authenticated;

create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.unschedule('forma-watch') where exists (select 1 from cron.job where jobname = 'forma-watch');
select cron.schedule('forma-watch', '*/15 * * * *', 'select public._watch_run()');

-- ===== اللوحة =====
-- أرقام فترة: من a إلى b (شاملين)
create or replace function public._biz_span(a date, b date) returns jsonb
language sql stable security definer set search_path = public as $$
  with fs as (select install, min((at at time zone 'Asia/Riyadh')::date) d0 from app_events where platform = 'ios' group by install),
  w as (select * from fs where d0 between a and b)
  select jsonb_build_object('days', greatest(b - a + 1, 0),
    'installs', (select count(*) from w),
    'ate', (select count(*) from w where exists (select 1 from app_events e where e.install = w.install and e.name in ('food_add', 'first_meal_done')
              and (e.at at time zone 'Asia/Riyadh')::date <= w.d0 + 1)),
    'sales', (select count(*) from _real_sales() s where s.d between a and b),
    'sar', (select coalesce(sum(s.sar), 0) from _real_sales() s where s.d between a and b))
$$;
revoke all on function public._biz_span(date, date) from public, anon, authenticated;

create or replace function public.admin_merchant() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  with why as (
    -- آخر جواب لكل جهاز، آخر 60 يوم
    select distinct on (install) install, props->>'r' r, nullif(props->>'sub', '') sub from app_events
    where platform = 'ios' and name = 'lock_why' and at > now() - interval '60 days' order by install, at desc
  ), src as (
    select distinct on (install) install, props->>'s' s from app_events
    where platform = 'ios' and name = 'src_pick' order by install, at desc
  ), paid as (select install from _paid_installs()),
  ch as (select * from biz_changes where deleted_at is null order by at desc, id desc limit 20)
  select jsonb_build_object(
    'why', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
      select why.r, count(*) n, count(*) filter (where exists (select 1 from paid where paid.install = why.install)) paid from why group by why.r) x),
    'why_sub', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select sub, count(*) n from why where sub is not null group by sub) x),
    'locked', (select count(distinct install) from app_events where platform = 'ios' and name = 'lock_view' and at > now() - interval '60 days'),
    'src', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
      select src.s, count(*) n, count(*) filter (where exists (select 1 from paid where paid.install = src.install)) paid from src group by src.s) x),
    'deals', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'pct', pct is not null, 'signed', signed) order by name), '[]'::jsonb) from acct_marketers),
    'changes', (select coalesce(jsonb_agg(jsonb_build_object('id', ch.id, 'at', ch.at, 'title', ch.title,
        'near', exists (select 1 from biz_changes o where o.deleted_at is null and o.id <> ch.id and abs(o.at - ch.at) <= 7),
        'before', _biz_span(ch.at - 7, ch.at - 1),
        'after', _biz_span(ch.at + 1, least(ch.at + 7, t - 1))) order by ch.at desc, ch.id desc), '[]'::jsonb) from ch),
    'eco', jsonb_build_object(
      'payers', (select count(distinct orig) from _real_sales()),
      'installs', (select count(*) from (select install, min(at) a from app_events where platform = 'ios' group by install) z where z.a >= '2026-12-03 00:00+03'),
      'net', (select coalesce(sum(net), 0) from _acct_sales()),
      'comm', (select coalesce(sum(comm), 0) from _acct_sales()),
      'mkt', (select coalesce(sum(amount), 0) from acct_expenses where deleted_at is null and kind = 'marketing')),
    'watch', jsonb_build_object('last', (select last_run from watch_state where id = 1),
      'open', (select coalesce(jsonb_agg(jsonb_build_object('key', key, 'title', title, 'body', body, 'at', at) order by at desc), '[]'::jsonb) from watch_alerts where cleared_at is null and at > now() - interval '3 days'),
      'week', (select count(*) from watch_alerts where at > now() - interval '7 days')),
    'rating', (select jsonb_build_object('avg', avg, 'n', n, 'd', d, 'n_prev', (select o.n from app_rating o where o.d <= z.d - 7 order by o.d desc limit 1)) from app_rating z order by d desc limit 1)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_merchant() from public, anon;
grant execute on function public.admin_merchant() to authenticated;

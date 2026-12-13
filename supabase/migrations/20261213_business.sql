-- لوحة البزنس (13 ديسمبر 2026): الإيراد الحقيقي، الاشتراكات، التجارب، الإلغاء والاسترجاع.
-- المصدر: App Store Server API (iap-apple وقت الشراء، و apple-notify مع كل إشعار من أبل).
-- آمن لو انعاد. يحتاج 20261213_sale_alerts.sql قبله.

-- ===== أعمدة جديدة على العضوية =====
alter table public.licenses add column if not exists product text;
alter table public.licenses add column if not exists price numeric(10,2);
alter table public.licenses add column if not exists currency text;
alter table public.licenses add column if not exists env text;            -- Production | Sandbox
alter table public.licenses add column if not exists trial boolean not null default false;
alter table public.licenses add column if not exists auto_renew boolean;
alter table public.licenses add column if not exists canceled_at timestamptz;  -- قفل التجديد التلقائي
alter table public.licenses add column if not exists converted_at timestamptz; -- أول دفعة بعد التجربة
alter table public.licenses add column if not exists revoked_at timestamptz;   -- استرجاع

-- ===== سجل الدفعات: كل عملية من أبل سطر =====
create table if not exists public.iap_payments(
  tx text primary key,           -- transactionId
  orig text not null,            -- originalTransactionId
  product text not null,
  kind text not null,            -- buy | trial | renew
  price numeric(10,2) not null default 0,  -- شامل الضريبة
  currency text,
  env text not null default 'Production',
  at timestamptz not null,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists iap_payments_at on public.iap_payments(at);
create index if not exists iap_payments_orig on public.iap_payments(orig);
alter table public.iap_payments enable row level security;

-- إشعارات أبل كما وصلت (للتتبع)
create table if not exists public.iap_notes(
  id bigserial primary key,
  type text, subtype text, env text, tx text, orig text,
  at timestamptz not null default now()
);
alter table public.iap_notes enable row level security;

-- ===== دوال تستدعيها الدوال (صلاحية الخدمة بس) =====
create or replace function public.iap_pay_upsert(p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into iap_payments(tx, orig, product, kind, price, currency, env, at, revoked_at)
  select r->>'tx', r->>'orig', r->>'product', r->>'kind', coalesce((r->>'price')::numeric, 0), r->>'currency',
         coalesce(r->>'env', 'Production'), (r->>'at')::timestamptz, (r->>'revoked_at')::timestamptz
  from jsonb_array_elements(p_rows) r
  where coalesce(r->>'tx', '') <> '' and r->>'at' is not null
  on conflict (tx) do update set revoked_at = excluded.revoked_at, price = excluded.price, kind = excluded.kind,
    env = excluded.env, product = excluded.product;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.iap_pay_upsert(jsonb) from public, anon, authenticated;
grant execute on function public.iap_pay_upsert(jsonb) to service_role;

-- اشتراك بلس: حالته من أبل. ينشئ السطر لو اشترى بدون حساب، ويرتبط بحسابه بعدين (iap_grant_sub).
create or replace function public.iap_sync_sub(p_ref text, p_started timestamptz, p_until timestamptz, p_product text, p_price numeric,
  p_currency text, p_env text, p_trial boolean, p_auto_renew boolean, p_converted_at timestamptz, p_revoked_at timestamptz,
  p_quiet boolean default false) returns text
language plpgsql security definer set search_path = public as $$
declare h text := 'apple-sub:' || p_ref;
begin
  if coalesce(p_ref, '') = '' then return 'bad'; end if;
  if p_quiet then perform set_config('forma.quiet', '1', true); end if;
  if not exists (select 1 from licenses where hash = h) then
    insert into licenses(hash, source, plan, activated_at, expires_at, product, price, currency, env, trial, auto_renew, canceled_at, converted_at, revoked_at)
    values (h, 'apple', 'plus', p_started, coalesce(p_revoked_at, p_until), p_product, p_price, p_currency, p_env, coalesce(p_trial, false),
      p_auto_renew, case when p_auto_renew = false then now() end, p_converted_at, p_revoked_at);
    return 'new';
  end if;
  update licenses set product = p_product, price = p_price, currency = p_currency, env = p_env, trial = coalesce(p_trial, false),
    expires_at = coalesce(p_revoked_at, p_until, expires_at),
    auto_renew = coalesce(p_auto_renew, auto_renew),
    canceled_at = case when p_auto_renew is null then canceled_at when p_auto_renew then null else coalesce(canceled_at, now()) end,
    converted_at = coalesce(converted_at, p_converted_at),
    revoked_at = p_revoked_at,
    activated_at = coalesce(activated_at, p_started)
  where hash = h;
  return 'upd';
end $$;
revoke all on function public.iap_sync_sub(text, timestamptz, timestamptz, text, numeric, text, text, boolean, boolean, timestamptz, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.iap_sync_sub(text, timestamptz, timestamptz, text, numeric, text, text, boolean, boolean, timestamptz, timestamptz, boolean) to service_role;

-- عضوية المؤسس (شراء مرة وحدة). التفعيل يمر على منطق المقاعد (_founder_on_activate). الاسترجاع ينهي العضوية.
create or replace function public.iap_sync_buy(p_ref text, p_at timestamptz, p_product text, p_price numeric, p_currency text,
  p_env text, p_revoked_at timestamptz, p_quiet boolean default false) returns text
language plpgsql security definer set search_path = public as $$
declare h text := 'apple:' || p_ref;
begin
  if coalesce(p_ref, '') = '' then return 'bad'; end if;
  if p_quiet then perform set_config('forma.quiet', '1', true); end if;
  if not exists (select 1 from licenses where hash = h) then insert into licenses(hash, source, env) values (h, 'apple', p_env); end if;
  update licenses set product = p_product, price = p_price, currency = p_currency, env = p_env,
    expires_at = case when p_revoked_at is not null then p_revoked_at when revoked_at is not null then null else expires_at end,
    revoked_at = p_revoked_at,
    activated_at = coalesce(activated_at, p_at)
  where hash = h;
  return 'ok';
end $$;
revoke all on function public.iap_sync_buy(text, timestamptz, text, numeric, text, text, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.iap_sync_buy(text, timestamptz, text, numeric, text, text, timestamptz, boolean) to service_role;

-- ===== تنبيه الشراء: أنواع جديدة (تجربة، تحويل، إلغاء، استرجاع) =====
create or replace function public._sale_alert() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if coalesce(current_setting('forma.quiet', true), '') = '1' or new.env = 'Sandbox' then return null; end if;
  if tg_op = 'INSERT' then
    if new.activated_at is not null and new.plan in ('plus', 'founder') and new.revoked_at is null
       and (new.expires_at is null or new.expires_at > now()) then
      k := case when new.plan = 'plus' and new.trial then 'trial' else new.plan end;
    end if;
  else
    if new.revoked_at is not null and old.revoked_at is null then
      k := 'refund';
    elsif old.activated_at is null and new.activated_at is not null then
      k := case when new.plan = 'plus' and new.trial then 'trial' when new.plan in ('plus', 'founder') then new.plan else 'basic' end;
    elsif new.converted_at is not null and old.converted_at is null then
      k := 'convert';
    elsif new.canceled_at is not null and old.canceled_at is null then
      k := 'cancel';
    elsif new.plan = 'plus' and not new.trial and new.expires_at > coalesce(old.expires_at, '-infinity'::timestamptz) + interval '1 day' then
      k := 'renew';
    elsif new.plan = 'founder' and old.plan is distinct from 'founder' and new.hash like 'manual:%' then
      k := 'manual';
    end if;
  end if;
  if k is null then return null; end if;
  insert into sale_alerts(hash, kind, source) values (new.hash, k, new.source);
  begin
    perform net.http_post(url := 'https://ywqguielxzzpqubgneoa.supabase.co/functions/v1/sale-alert',
      headers := '{"Content-Type":"application/json"}'::jsonb, body := '{}'::jsonb);
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function public._sale_alert() from public, anon, authenticated;

-- ===== تقرير البزنس للوحة =====
-- الصافي تقريبي: السعر شامل ضريبة 15٪، وعمولة أبل 15٪ (برنامج الشركات الصغيرة).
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
    'mrr', (select coalesce(sum(case when product like '%yearly' then price / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'subs_paid', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial),
    'subs_monthly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%monthly'),
    'subs_yearly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%yearly'),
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

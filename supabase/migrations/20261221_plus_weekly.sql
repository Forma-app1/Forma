-- 1.7: اشتراك بلس الأسبوعي (sa.forma.app.plus.weekly). الدخل الشهري يحسب الأسبوعي × 52 ÷ 12، وعداد مشتركين أسبوعي.
-- نفس admin_biz و admin_ceo بدون أي تغيير ثاني.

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
    'mrr', (select coalesce(sum(case when product like '%yearly' then price / 12 when product like '%weekly' then price * 52 / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'subs_paid', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial),
    'subs_monthly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%monthly'),
    'subs_weekly', (select count(*) from subs where expires_at > now() and revoked_at is null and not trial and product like '%weekly'),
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
    'mrr', (select coalesce(sum(case when product like '%yearly' then price / 12 when product like '%weekly' then price * 52 / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'mrr_p', (select coalesce(sum(case when product like '%yearly' then price / 12 when product like '%weekly' then price * 52 / 12 else price end), 0) from subs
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

-- بطاقة «أرقامك الخمسة» فوق لوحة جواد (13 ديسمبر 2026)
-- كل رقم: آخر 7 أيام (بدون اليوم) مقابل الـ 7 اللي قبلها.
-- الرجوع بعد أسبوع: اللي ثبتوا قبل 8 إلى 14 يوم (عشان يكون مر عليهم أسبوع)، مقابل 15 إلى 21 يوم.
-- آمن لو انعاد. يحتاج 20261213_business.sql قبله.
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
    'mrr', (select coalesce(sum(case when product like '%yearly' then price / 12 else price end), 0) from subs
        where expires_at > now() and revoked_at is null and not trial and coalesce(auto_renew, true)),
    'mrr_p', (select coalesce(sum(case when product like '%yearly' then price / 12 else price end), 0) from subs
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

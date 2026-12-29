-- 1) مقاعد المؤسسين تنحسب للي عنده العضوية فعلا (جواد 29 ديسمبر). المجموع باقي 70.
--    قبل: الأيام الثلاثة المجانية (trial3) وتجارب TestFlight كانت تاكل مقاعد، فالعداد يقول 16 والصحيح 35.
-- 2) قفل زيادة: الجداول مقفلة أصلا (RLS بدون سياسات)، ونشيل معها صلاحيات الزوار الافتراضية.
--    التطبيق والموقع واللوحة ما يلمسون الجداول مباشرة، كله من الدوال.
-- آمن لو انعاد.

create or replace function public._founder_seats() returns int
language sql security definer set search_path = public stable as $$
  select count(*)::int from licenses
  where plan = 'founder' and revoked_at is null
    and coalesce(product, '') not like '%.trial3'
    and coalesce(env, '') <> 'Sandbox'
$$;
revoke all on function public._founder_seats() from public, anon, authenticated;

create or replace function public._founder_on_activate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.activated_at is null and new.activated_at is not null and new.plan = 'basic'
     and public._founder_seats() < 70 then
    new.plan := 'founder';
  end if;
  return new;
end $$;
revoke all on function public._founder_on_activate() from public, anon, authenticated;

create or replace function public.founders_left() returns int
language sql security definer set search_path = public stable as $$
  select greatest(0, 70 - public._founder_seats())::int
$$;
revoke all on function public.founders_left() from public;
grant execute on function public.founders_left() to anon, authenticated;

revoke all on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;

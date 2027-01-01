-- FORMA: حسابات تصويرها مفتوح، وكم باقي للمشترك من صور الشهر. آمن لو انعاد.
-- الحسابات المفتوحة تنضاف من محرر SQL بس، وما تنكتب هنا (الريبو عام).

create table if not exists public.photo_open (
  user_id uuid primary key references auth.users(id) on delete cascade,
  at timestamptz not null default now()
);
alter table public.photo_open enable row level security;
revoke all on table public.photo_open from public, anon, authenticated;

-- 'limit' = خلص حد اليوم، 'month' = خلص حد الشهر.
-- المفتوح ما عليه حد شهر، وله سقف أمان 100 باليوم لو انسرق الحساب.
-- المحاولة المرفوضة ما تنحسب: قبل كانت تزيد العداد، فتاكل من صور الشهر.
create or replace function public.acc_photo_allow(p_user uuid, p_max int default 8, p_month int default 30) returns text
language plpgsql security definer set search_path = public as $$
declare
  c int;
  m int;
  d date := (now() at time zone 'Asia/Riyadh')::date;
  is_open boolean;
  cap int;
begin
  if p_user is null or public._acc_plan(p_user) is null then return 'nolic'; end if;
  is_open := exists (select 1 from photo_open where user_id = p_user);
  cap := case when is_open then 100 else p_max end;
  if not is_open then
    select coalesce(sum(n), 0) into m from photo_usage
     where hash = 'acc:' || p_user and day >= date_trunc('month', d)::date;
    if m >= p_month then return 'month'; end if;
  end if;
  insert into photo_usage(hash, day, n) values ('acc:' || p_user, d, 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1 where photo_usage.n < cap
  returning n into c;
  if c is null then return 'limit'; end if;
  return 'ok';
end $$;
revoke all on function public.acc_photo_allow(uuid, int, int) from public, anon, authenticated;
grant execute on function public.acc_photo_allow(uuid, int, int) to service_role;

-- التطبيق يسأل: كم باقي لي هالشهر؟ يرجع حساب اللي يسأل بس.
-- {} = مو مشترك، {"open":true} = مفتوح، {"left":12,"max":30}. الـ 30 نفس FORMA_MONTHLY في food-photo.
create or replace function public.acc_photo_quota() returns jsonb
language plpgsql security definer set search_path = public stable as $$
declare
  u uuid := auth.uid();
  m int;
begin
  if u is null or public._acc_plan(u) is null then return '{}'::jsonb; end if;
  if exists (select 1 from photo_open where user_id = u) then return jsonb_build_object('open', true); end if;
  select coalesce(sum(n), 0) into m from photo_usage
   where hash = 'acc:' || u and day >= date_trunc('month', now() at time zone 'Asia/Riyadh')::date;
  return jsonb_build_object('left', greatest(0, 30 - m), 'max', 30);
end $$;
revoke all on function public.acc_photo_quota() from public, anon;
grant execute on function public.acc_photo_quota() to authenticated;

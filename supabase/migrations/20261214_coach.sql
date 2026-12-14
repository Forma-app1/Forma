-- FORMA 1.5: مدرب فورما. لمشتركي بلس بس (والأدمن)، المؤسس بدون اشتراك ما يدخل.
-- حد يومي لكل حساب في نفس جدول photo_usage بمفتاح 'coach:'.

create or replace function public.acc_coach_allow(p_user uuid, p_max int default 40) returns text
language plpgsql security definer set search_path = public as $$
declare
  c int;
  d date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if p_user is null then return 'nolic'; end if;
  if not exists (
    select 1 from licenses
    where user_id = p_user and revoked_at is null
      and (plan = 'admin' or (plan = 'plus' and expires_at > now()))
  ) then return 'noplus'; end if;
  insert into photo_usage(hash, day, n) values ('coach:' || p_user, d, 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1
  returning n into c;
  if c > p_max then return 'limit'; end if;
  return 'ok';
end $$;
revoke all on function public.acc_coach_allow(uuid, int) from public, anon, authenticated;
grant execute on function public.acc_coach_allow(uuid, int) to service_role;

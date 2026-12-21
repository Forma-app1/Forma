-- FORMA 1.7: تجربة مجانية لغير المشتركين (3 صور تصوير أكل و3 رسائل للمدرب).
-- العداد مدى الحياة لكل جهاز، في جدول photo_usage بيوم ثابت 2000-01-01.
-- يرجع الباقي بعد هالمرة، أو -1 لو خلصت.

create or replace function public.free_taste(p_key text, p_max int) returns int
language plpgsql security definer set search_path = public as $$
declare c int;
begin
  if p_key is null or length(p_key) > 100 then return -1; end if;
  insert into photo_usage(hash, day, n) values (p_key, date '2000-01-01', 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1
  returning n into c;
  if c > p_max then return -1; end if;
  return p_max - c;
end $$;
revoke all on function public.free_taste(text, int) from public, anon, authenticated;
grant execute on function public.free_taste(text, int) to service_role;

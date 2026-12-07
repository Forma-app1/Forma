-- FORMA: حد يومي لطلبات النص والعناصر الدقيقة (text و micros) لكل حساب.
-- يستخدم نفس جدول photo_usage بمفتاح 'txt:' عشان ما يختلط مع الصور.

create or replace function public.acc_text_allow(p_user uuid, p_max int default 150) returns text
language plpgsql security definer set search_path = public as $$
declare
  c int;
  d date := (now() at time zone 'Asia/Riyadh')::date;
begin
  -- النص متاح لأي حساب مسجل، نفس قبل
  if p_user is null then return 'nolic'; end if;
  insert into photo_usage(hash, day, n) values ('txt:' || p_user, d, 1)
  on conflict (hash, day) do update set n = photo_usage.n + 1
  returning n into c;
  if c > p_max then return 'limit'; end if;
  return 'ok';
end $$;
revoke all on function public.acc_text_allow(uuid, int) from public, anon, authenticated;
grant execute on function public.acc_text_allow(uuid, int) to service_role;

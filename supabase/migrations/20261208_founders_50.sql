-- عضوية المؤسسين صارت 50 مقعد بدل 100 (قرار جواد 8 ديسمبر 2026).
-- السبب: المؤسس يدفع مرة وحدة، وتكلفة الذكاء تستمر كل شهر.
-- اللي صاروا مؤسسين قبل يبقون مؤسسين. آمن لو انعاد.

create or replace function public._founder_on_activate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.activated_at is null and new.activated_at is not null and new.plan = 'basic'
     and (select count(*) from licenses where plan = 'founder') < 50 then
    new.plan := 'founder';
  end if;
  return new;
end $$;
revoke all on function public._founder_on_activate() from public, anon, authenticated;

create or replace function public.founders_left() returns int
language sql security definer set search_path = public stable as $$
  select greatest(0, 50 - (select count(*) from licenses where plan = 'founder'))::int
$$;
revoke all on function public.founders_left() from public;
grant execute on function public.founders_left() to anon, authenticated;

-- كم مؤسس عندنا الحين وكم باقي
select (select count(*) from licenses where plan = 'founder') as founders, public.founders_left() as left_seats;

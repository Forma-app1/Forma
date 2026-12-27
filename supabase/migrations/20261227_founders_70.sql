-- مقاعد المؤسسين 70 بدل 50 (جواد 27 ديسمبر: «زود ٢٠ عضو»). الـ 50 اكتملت.
-- نفس الدالتين الحيتين، والفرق الرقم بس. تشغيله مرة ثانية آمن.

create or replace function public._founder_on_activate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.activated_at is null and new.activated_at is not null and new.plan = 'basic'
     and (select count(*) from licenses where plan = 'founder') < 70 then
    new.plan := 'founder';
  end if;
  return new;
end $$;

create or replace function public.founders_left() returns int
language sql security definer set search_path = public stable as $$
  select greatest(0, 70 - (select count(*) from licenses where plan = 'founder'))::int
$$;

insert into public.biz_changes(at, title, created_by)
select date '2026-12-27', 'مقاعد المؤسسين 70 بدل 50', 'claude'
where not exists (select 1 from public.biz_changes where title = 'مقاعد المؤسسين 70 بدل 50');

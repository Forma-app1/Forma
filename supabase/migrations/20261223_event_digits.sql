-- أحداث فيها رقم (ob_step_3) كانت تنرمى لأن الاسم المسموح حروف بس، فما كنا نعرف وين يوقف المستخدم الجديد في الإعداد.
-- نفس الدالة بالضبط، والاسم صار يقبل الأرقام. تشغيله مرة ثانية آمن.
create or replace function public.log_events(p_install text, p_platform text, p_ver text, p_events jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  e jsonb;
  n int;
  t timestamptz;
begin
  if p_install is null or p_install !~ '^[0-9a-f]{16}$' then return; end if;
  if p_platform not in ('ios', 'android', 'web') then return; end if;
  if jsonb_typeof(p_events) <> 'array' or jsonb_array_length(p_events) > 50 then return; end if;
  select count(*) into n from app_events where install = p_install and at > now() - interval '1 day';
  if n >= 500 then return; end if;
  for e in select * from jsonb_array_elements(p_events) loop
    continue when jsonb_typeof(e) <> 'object' or coalesce(e->>'n', '') !~ '^[a-z][a-z0-9_]{1,39}$';
    continue when jsonb_typeof(coalesce(e->'p', '{}'::jsonb)) <> 'object' or length(coalesce(e->'p', '{}'::jsonb)::text) > 500;
    begin
      t := to_timestamp((e->>'t')::double precision / 1000);
    exception when others then
      t := now();
    end;
    t := least(now(), greatest(now() - interval '7 days', coalesce(t, now())));
    insert into app_events (at, install, platform, ver, name, props)
    values (t, p_install, p_platform, left(p_ver, 20), e->>'n', coalesce(e->'p', '{}'::jsonb));
  end loop;
end $$;
revoke all on function public.log_events(text, text, text, jsonb) from public;
grant execute on function public.log_events(text, text, text, jsonb) to anon, authenticated;

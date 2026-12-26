-- أجهزة فحص أبل (شبكة Apple Inc.) تفتح النسخ القديمة والجديدة بدون حساب Apple، فتنحسب تثبيت وتطلع خطأ 1000 «الدخول بأبل فشل».
-- 26 ديسمبر: الأربعة اللي في اللوحة كلهم من شبكة أبل (سجل السيرفر)، ونسخة 1.8 ما استبعدتهم من جهتها.
-- نتجاهل أحداثهم من السيرفر، فيشمل كل النسخ. تقارير الأعطال (log_error) تبقى للكل. تشغيله مرة ثانية آمن.
-- لو تغير شكل العنوان أو ما وصل: ترجع false ونسجل الحدث عادي.
create or replace function public._from_apple() returns boolean
language plpgsql stable set search_path = public as $$
declare h json; ip inet;
begin
  h := nullif(current_setting('request.headers', true), '')::json;
  ip := nullif(trim(coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1))), '')::inet;
  -- كلها ملك أبل (AS714). فحص التطبيقات يجي من 139.178.128.0/17. iCloud Private Relay (للناس العاديين) مو منها
  return coalesce(ip <<= '17.0.0.0/8'::inet or ip <<= '139.178.128.0/17'::inet or ip <<= '144.178.0.0/18'::inet
    or ip <<= '2620:149::/32'::inet or ip <<= '2a01:b740::/32'::inet, false);
exception when others then
  return false;
end $$;
revoke all on function public._from_apple() from public, anon, authenticated;

create or replace function public.log_events(p_install text, p_platform text, p_ver text, p_events jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  e jsonb;
  n int;
  t timestamptz;
begin
  if public._from_apple() then return; end if;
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

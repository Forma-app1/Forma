-- تنبيه الشراء: الأيام الثلاثة المجانية تطلع «تجربة جديدة» مو «شراء جديد» (23 ديسمبر 2026)
-- المنتج sa.forma.app.trial3 مجاني، وكان ينبه كأنه شراء عضوية مؤسس.
-- نفس دالة 20261213_business.sql، والتغيير في نوع التنبيه بس. آمن لو انعاد.
create or replace function public._sale_alert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  k text;
  -- الأيام الثلاثة المجانية (صفر ريال) تنحفظ بخطة founder، فنعرفها من المنتج
  free3 boolean := coalesce(new.product, '') like '%.trial3';
begin
  if coalesce(current_setting('forma.quiet', true), '') = '1' or new.env = 'Sandbox' then return null; end if;
  if tg_op = 'INSERT' then
    if new.activated_at is not null and new.plan in ('plus', 'founder') and new.revoked_at is null
       and (new.expires_at is null or new.expires_at > now()) then
      k := case when free3 or (new.plan = 'plus' and new.trial) then 'trial' else new.plan end;
    end if;
  else
    if new.revoked_at is not null and old.revoked_at is null then
      k := 'refund';
    elsif old.activated_at is null and new.activated_at is not null then
      k := case when free3 or (new.plan = 'plus' and new.trial) then 'trial' when new.plan in ('plus', 'founder') then new.plan else 'basic' end;
    elsif new.converted_at is not null and old.converted_at is null then
      k := 'convert';
    elsif new.canceled_at is not null and old.canceled_at is null then
      k := 'cancel';
    elsif new.plan = 'plus' and not new.trial and new.expires_at > coalesce(old.expires_at, '-infinity'::timestamptz) + interval '1 day' then
      k := 'renew';
    elsif new.plan = 'founder' and old.plan is distinct from 'founder' and new.hash like 'manual:%' then
      k := 'manual';
    end if;
  end if;
  if k is null then return null; end if;
  insert into sale_alerts(hash, kind, source) values (new.hash, k, new.source);
  begin
    perform net.http_post(url := 'https://ywqguielxzzpqubgneoa.supabase.co/functions/v1/sale-alert',
      headers := '{"Content-Type":"application/json"}'::jsonb, body := '{}'::jsonb);
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function public._sale_alert() from public, anon, authenticated;

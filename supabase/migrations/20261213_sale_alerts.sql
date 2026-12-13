-- تنبيه الشراء للوحة جواد (13 ديسمبر 2026)
-- كل شراء جديد في licenses (مؤسس، بلس، تجديد بلس، مؤسس يدوي) ينضاف في sale_alerts،
-- وبعدها نصحي دالة sale-alert ترسل إشعار للجوالات المشتركة من صفحة admin.
-- الدالة ما تثق بأي شي يجيها: ترسل بس الصفوف اللي ما انرسلت، فلو أحد ناداها ما يصير شي.
-- آمن لو انعاد.

-- مفاتيح الإشعارات (نفس جدول push-tick، لو ملف الإشعارات ما انشغل)
create table if not exists public.push_keys(id int primary key default 1 check (id = 1), pub text not null, priv text not null, created_at timestamptz default now());
alter table public.push_keys enable row level security;

create table if not exists public.sale_alerts(
  id bigserial primary key,
  hash text,
  kind text not null,          -- founder | plus | renew | manual | basic
  source text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
alter table public.sale_alerts enable row level security;

-- جوالات جواد وفواز المشتركة في التنبيه
create table if not exists public.admin_push(
  endpoint text primary key,
  email text not null,
  p256dh text not null,
  auth text not null,
  last_test bigint not null default 0,
  created_at timestamptz not null default now()
);
alter table public.admin_push enable row level security;

create or replace function public._admin_email() returns text
language sql security definer set search_path = public, auth stable as $$
  select e from (select lower(email) e from auth.users where id = auth.uid()) x
  where e in ('mrjawad70@gmail.com', 'iifawaz77@gmail.com', 'iifawaz777@gmail.com')
$$;
revoke all on function public._admin_email() from public, anon, authenticated;

create or replace function public.admin_push_save(p_endpoint text, p_p256dh text, p_auth text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public._admin_email();
begin
  if me is null then return jsonb_build_object('err','no'); end if;
  if p_endpoint is null or length(p_endpoint) > 800
     or p_endpoint !~ '^https://(fcm\.googleapis\.com|web\.push\.apple\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)/' then
    return jsonb_build_object('err','bad');
  end if;
  if coalesce(length(p_p256dh),0) not between 40 and 200 or coalesce(length(p_auth),0) not between 10 and 64 then return jsonb_build_object('err','bad'); end if;
  if not exists (select 1 from admin_push where endpoint = p_endpoint) and (select count(*) from admin_push where email = me) >= 5 then
    delete from admin_push where endpoint = (select endpoint from admin_push where email = me order by created_at limit 1);
  end if;
  insert into admin_push(endpoint, email, p256dh, auth) values (p_endpoint, me, p_p256dh, p_auth)
  on conflict (endpoint) do update set email = excluded.email, p256dh = excluded.p256dh, auth = excluded.auth;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.admin_push_save(text, text, text) from public, anon;
grant execute on function public.admin_push_save(text, text, text) to authenticated;

create or replace function public.admin_push_off(p_endpoint text) returns void
language sql security definer set search_path = public as $$
  delete from admin_push where endpoint = p_endpoint and email = public._admin_email()
$$;
revoke all on function public.admin_push_off(text) from public, anon;
grant execute on function public.admin_push_off(text) to authenticated;

-- التريقر: يقرر هل هذا شراء، ويسجله، ويصحي الدالة
create extension if not exists pg_net;

create or replace function public._sale_alert() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if tg_op = 'INSERT' then
    if new.activated_at is not null and new.plan in ('plus', 'founder') then k := new.plan; end if;
  else
    if old.activated_at is null and new.activated_at is not null then
      k := case when new.plan in ('plus', 'founder') then new.plan else 'basic' end;
    elsif new.plan = 'plus' and new.expires_at > coalesce(old.expires_at, '-infinity'::timestamptz) + interval '1 day' then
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
  exception when others then null; -- التنبيه ما يوقف الشراء أبد
  end;
  return null;
end $$;
revoke all on function public._sale_alert() from public, anon, authenticated;

drop trigger if exists sale_alert on public.licenses;
create trigger sale_alert after insert or update on public.licenses for each row execute function public._sale_alert();

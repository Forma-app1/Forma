-- FORMA 1.5: تكلفة مدرب فورما الحقيقية (من OpenRouter) باليوم، وقسم في اللوحة.

create table if not exists public.ai_cost (
  day date not null,
  kind text not null,
  calls int not null default 0,
  usd numeric not null default 0,
  primary key (day, kind)
);
alter table public.ai_cost enable row level security;

create or replace function public.ai_cost_add(p_kind text, p_usd numeric) returns void
language sql security definer set search_path = public as $$
  insert into ai_cost(day, kind, calls, usd)
  values ((now() at time zone 'Asia/Riyadh')::date, p_kind, 1, greatest(coalesce(p_usd, 0), 0))
  on conflict (day, kind) do update set calls = ai_cost.calls + 1, usd = ai_cost.usd + excluded.usd;
$$;
revoke all on function public.ai_cost_add(text, numeric) from public, anon, authenticated;
grant execute on function public.ai_cost_add(text, numeric) to service_role;

-- اللوحة: أسئلة المدرب وتكلفته آخر 30 يوم، وكم مستخدم، ومتوسط تكلفة المستخدم بالشهر
create or replace function public.admin_coach() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date; r jsonb;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  select jsonb_build_object(
    'calls_30d', (select coalesce(sum(calls), 0) from ai_cost where kind = 'coach' and day > t - 30),
    'usd_30d', (select round(coalesce(sum(usd), 0), 4) from ai_cost where kind = 'coach' and day > t - 30),
    'sar_30d', (select round(coalesce(sum(usd), 0) * 3.75, 2) from ai_cost where kind = 'coach' and day > t - 30),
    'calls_today', (select coalesce(sum(calls), 0) from ai_cost where kind = 'coach' and day = t),
    'users_30d', (select count(distinct hash) from photo_usage where hash like 'coach:%' and day > t - 30),
    'max_user_day', (select coalesce(max(n), 0) from photo_usage where hash like 'coach:%' and day > t - 30),
    'avg_usd_call', (select case when sum(calls) > 0 then round(sum(usd) / sum(calls), 5) else 0 end from ai_cost where kind = 'coach' and day > t - 30)
  ) into r;
  return r;
end $$;
revoke all on function public.admin_coach() from public, anon;
grant execute on function public.admin_coach() to authenticated;

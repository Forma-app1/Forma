-- ذاكرة الأكلات المشتركة (13 ديسمبر 2026)
-- كل بحث نصي بالذكاء ينحفظ هنا بمفتاح موحّد (food-photo، cacheKey).
-- الحالات: pending (تنتظر)، verified (معتمدة وتنعطى للكل بدون ذكاء)، rejected (قيمها غلط، ما تنعطى).
-- الرفض التلقائي (verified_by فاضي) يرجع pending لو جت إجابة سليمة. رفض جواد (verified_by إيميله) دايم.
-- الاعتماد: تلقائي إذا جت إجابتين متقاربتين وقيمها منطقية، أو جواد من اللوحة.
-- آمن لو انعاد.

create table if not exists public.food_cache(
  q text primary key,
  result jsonb not null,
  alt jsonb,
  status text not null default 'pending' check (status in ('pending', 'verified', 'rejected')),
  n int not null default 1,
  hits int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  verified_at timestamptz,
  verified_by text
);
create index if not exists food_cache_status on public.food_cache(status, n desc);
alter table public.food_cache enable row level security;
revoke all on table public.food_cache from anon, authenticated;

-- تسجيل نتيجة الذكاء (من food-photo بس)
create or replace function public.food_cache_put(p_q text, p_result jsonb, p_sane boolean, p_agree boolean) returns text
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(length(p_q), 0) not between 2 and 60 then return 'bad'; end if;
  insert into food_cache(q, result, status) values (p_q, p_result, case when p_sane then 'pending' else 'rejected' end)
  on conflict (q) do update set
    n = food_cache.n + 1,
    alt = excluded.result,
    updated_at = now(),
    result = case when food_cache.status = 'rejected' and food_cache.verified_by is null and p_sane then excluded.result else food_cache.result end,
    status = case
      when food_cache.status = 'pending' and p_sane and p_agree then 'verified'
      when food_cache.status = 'rejected' and food_cache.verified_by is null and p_sane then 'pending'
      else food_cache.status end,
    verified_at = case when food_cache.status = 'pending' and p_sane and p_agree then now() else food_cache.verified_at end,
    verified_by = case when food_cache.status = 'pending' and p_sane and p_agree then 'auto' else food_cache.verified_by end;
  return 'ok';
end $$;
revoke all on function public.food_cache_put(text, jsonb, boolean, boolean) from public, anon, authenticated;
grant execute on function public.food_cache_put(text, jsonb, boolean, boolean) to service_role;

create or replace function public.food_cache_hit(p_q text) returns void
language sql security definer set search_path = public as $$
  update food_cache set hits = hits + 1 where q = p_q and status = 'verified'
$$;
revoke all on function public.food_cache_hit(text) from public, anon, authenticated;
grant execute on function public.food_cache_hit(text) to service_role;

-- اللوحة: القائمة والاعتماد
create or replace function public.admin_food_cache(p_status text default 'pending') returns jsonb
language plpgsql security definer set search_path = public, auth as $$
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  return jsonb_build_object(
    'rows', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
      select q, result, alt, status, n, hits, updated_at, verified_by from food_cache
      where status = p_status order by n desc, updated_at desc limit 80) x),
    'counts', (select jsonb_object_agg(status, c) from (select status, count(*) c from food_cache group by status) y),
    'saved', (select coalesce(sum(hits), 0) from food_cache where status = 'verified')
  );
end $$;
revoke all on function public.admin_food_cache(text) from public, anon;
grant execute on function public.admin_food_cache(text) to authenticated;

create or replace function public.admin_food_cache_set(p_q text, p_status text, p_use_alt boolean default false) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text := public._admin_email();
begin
  if me is null then return jsonb_build_object('err','no'); end if;
  if p_status not in ('pending', 'verified', 'rejected') then return jsonb_build_object('err','bad'); end if;
  update food_cache set
    result = case when p_use_alt and alt is not null then alt else result end,
    status = p_status,
    verified_at = case when p_status in ('verified', 'rejected') then now() else null end,
    verified_by = case when p_status in ('verified', 'rejected') then me else null end,
    updated_at = now()
  where q = p_q;
  return jsonb_build_object('ok', found);
end $$;
revoke all on function public.admin_food_cache_set(text, text, boolean) from public, anon;
grant execute on function public.admin_food_cache_set(text, text, boolean) to authenticated;

-- أكواد المسوقين: كود واحد يكتبه الناس (حتى حرفين) ← كود أبل للسنوي وكود أبل للأسبوعي.
-- أبل أقلها 4 خانات، وكل كود لاشتراك واحد. فالتحويل هنا، وأي كود جديد سطر واحد بدون تحديث للتطبيق.
-- الأكواد نفسها ما تنكتب في هالملف (المستودع عام)، تنضاف من SQL Editor.
-- تشغيله مرة ثانية آمن.

create table if not exists public.promo_codes (
  name text primary key check (name ~ '^[A-Z0-9]{2,20}$'),
  yearly text unique check (yearly ~ '^[A-Z0-9]{4,64}$'),
  weekly text unique check (weekly ~ '^[A-Z0-9]{4,64}$'),
  yearly_sar numeric(8,2) not null default 85,
  weekly_sar numeric(8,2) not null default 6.99,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  check (yearly is not null or weekly is not null)
);
alter table public.promo_codes enable row level security;
revoke all on public.promo_codes from anon, authenticated;

-- يرد على كود واحد بس، فما أحد يقدر يسحب القائمة
create or replace function public.promo_lookup(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((
    select jsonb_build_object('ok', true, 'name', name, 'yearly', yearly, 'weekly', weekly,
             'yearly_sar', case when yearly is not null then yearly_sar end,
             'weekly_sar', case when weekly is not null then weekly_sar end)
    from promo_codes
    where active and name = upper(regexp_replace(left(coalesce(p_code, ''), 40), '[^A-Za-z0-9]', '', 'g'))
  ), jsonb_build_object('ok', false));
$$;
revoke all on function public.promo_lookup(text) from public;
grant execute on function public.promo_lookup(text) to anon, authenticated;

-- فورما بلس (اشتراك أبل): الحساب ياخذ خطة plus لين ينتهي الاشتراك.
-- iap-apple يتأكد من أبل ويستدعي iap_grant_sub مع تاريخ الانتهاء، ومع كل تجديد يمدّه.
alter table public.licenses add column if not exists expires_at timestamptz;

-- خطة الحساب: نتجاهل اللي انتهى
create or replace function public._acc_plan(p_uid uuid) returns text
language sql security definer set search_path = public stable as $$
  select plan from licenses where user_id = p_uid and (expires_at is null or expires_at > now())
  order by case plan when 'admin' then 0 when 'founder' then 1 when 'plus' then 2 else 3 end limit 1
$$;
revoke all on function public._acc_plan(uuid) from public, anon, authenticated;

create or replace function public.iap_grant_sub(p_user uuid, p_ref text, p_until timestamptz) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h text; owner uuid;
begin
  if p_user is null or coalesce(p_ref,'') = '' or p_until is null then return jsonb_build_object('err','bad'); end if;
  h := 'apple-sub:' || p_ref;
  select user_id into owner from licenses where hash = h for update;
  if found and owner is not null and owner <> p_user then return jsonb_build_object('err','taken'); end if;
  if not found then
    -- الإدخال مباشرة بخطة plus (منطق المؤسسين يشتغل على التحديث بس)
    insert into licenses(hash, source, plan, user_id, linked_at, activated_at, expires_at)
    values (h, 'apple', 'plus', p_user, now(), now(), p_until);
  else
    update licenses set user_id = p_user, linked_at = coalesce(linked_at, now()),
      expires_at = greatest(coalesce(expires_at, p_until), p_until) where hash = h;
  end if;
  return jsonb_build_object('ok', true, 'plan', public._acc_plan(p_user));
end $$;
revoke all on function public.iap_grant_sub(uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.iap_grant_sub(uuid, text, timestamptz) to service_role;

-- كود خصم المسوّق (Offer Code من أبل) على سطر العضوية
alter table public.licenses add column if not exists offer_code text;

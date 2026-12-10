-- لوحة جواد: قائمة كل الحسابات بالاسم (10 ديسمبر 2026)
-- الاسم من ملف المستخدم المتزامن (account_data -> profile -> name). اللي بدون حساب ما يطلعون، بياناتهم في جوالهم بس.
-- نفس صلاحية admin_dash: جواد وفواز بس. آمن لو انعاد.
create or replace function public.admin_users() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare me text;
begin
  select lower(email) into me from auth.users where id = auth.uid();
  if me is null or me not in ('mrjawad70@gmail.com', 'iifawaz77@gmail.com', 'iifawaz777@gmail.com') then return jsonb_build_object('err','no'); end if;
  return coalesce((select jsonb_agg(x order by x.created_at desc) from (
    select
      nullif(trim(d.data->'profile'->>'name'), '') as name,
      u.email,
      public._acc_plan(u.id) as plan,
      u.created_at,
      greatest(u.last_sign_in_at, d.updated_at) as last_seen
    from auth.users u
    left join lateral (
      select data, updated_at from account_data where user_id = u.id order by updated_at desc limit 1
    ) d on true
  ) x), '[]'::jsonb);
end $$;
revoke all on function public.admin_users() from public, anon;
grant execute on function public.admin_users() to authenticated;

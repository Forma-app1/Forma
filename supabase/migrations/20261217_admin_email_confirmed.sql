-- أمان (1.6): لوحة الإدارة تفتح بس لإيميل مؤكد.
-- قبل: أي حساب إيميله من القائمة يدخل، حتى لو ما تأكد الإيميل (لو انفتح التسجيل بكلمة مرور بدون تأكيد).
create or replace function public._admin_email() returns text
language sql security definer set search_path = public, auth stable as $$
  select e from (
    select lower(email) e from auth.users
    where id = auth.uid() and email_confirmed_at is not null
  ) x
  where e in ('mrjawad70@gmail.com', 'iifawaz77@gmail.com', 'iifawaz777@gmail.com')
$$;
revoke all on function public._admin_email() from public, anon, authenticated;

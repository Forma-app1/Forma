-- السنوي 79.99 بدل 89.99 (السعودية، من 28 ديسمبر)، والسنوي بكود المسوق 69.99 بدل 85 (جواد 27 ديسمبر).
-- عروض السنوي عند أبل صار اسمها الكود القديم ومعه 12 (أبل ما تسمح بتكرار الاسم)، والمبيعات تنحسب باسم العرض.
-- ينشغل بعد ما تتغير العروض عند أبل. تشغيله مرة ثانية آمن.
alter table public.promo_codes alter column yearly_sar set default 69.99;
update public.promo_codes set yearly = yearly || '12', yearly_sar = 69.99 where yearly is not null and yearly_sar = 85;
update public.promo_codes set yearly_sar = 69.99 where yearly is null and yearly_sar = 85;
insert into public.biz_changes(at, title, created_by)
select date '2026-12-28', 'السنوي 79.99 بدل 89.99، وبكود المسوق 69.99', 'claude'
where not exists (select 1 from public.biz_changes where title = 'السنوي 79.99 بدل 89.99، وبكود المسوق 69.99');

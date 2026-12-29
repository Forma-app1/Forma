-- مصروف رجع لصاحبه من الإيرادات (repaid_at): ما يرجع له مرة ثانية وقت القسمة، وينخصم من الفلوس الموجودة.
-- cash: الموجود في حساب المشروع = اللي وصل ناقص المدفوع من الإيرادات والمرجوع لأصحابه وعمولات المسوقين المدفوعة.
-- آمن لو انعاد. يحتاج 20261229_marketer_gross.sql قبله.
begin;
alter table public.acct_expenses add column if not exists repaid_at date;

create or replace function public.admin_acct() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  s acct_settings; t date := (now() at time zone 'Asia/Riyadh')::date;
  g numeric; n numeric; c numeric; cnt int; e numeric; inc numeric; pend numeric; apple_in numeric;
  r record; outp jsonb := '[]'::jsonb; prev date := '-infinity';
  exp_net numeric; cm numeric; cg numeric; extra numeric; n1 numeric; n2 numeric; nr numeric; need numeric; avail numeric; q numeric; lft numeric;
  c1 numeric := 0; c2 numeric := 0; cr numeric := 0;
begin
  if public._admin_email() is null then return jsonb_build_object('err','no'); end if;
  select * into s from acct_settings where id = 1;
  select coalesce(sum(x.gross),0), coalesce(sum(x.net),0), coalesce(sum(x.comm),0), count(*) into g, n, c, cnt from _acct_sales() x;
  select coalesce(sum(amount),0) into e from acct_expenses where deleted_at is null;
  select coalesce(sum(received),0), coalesce(sum(amount) filter (where received is null),0) into inc, pend from acct_income;
  select coalesce(sum(received),0) into apple_in from acct_payouts;

  -- القسمة: عمولة المسوقين، ثم المصاريف ترجع لصاحبها، ثم الباقي بين الشريكين. والعجز يترحل
  for r in select * from acct_payouts order by d_from loop
    select coalesce(sum(x.net),0), coalesce(sum(x.comm),0), coalesce(sum(x.comm_g),0) into exp_net, cm, cg from _acct_sales() x where x.d between r.d_from and r.d_to;
    if r.received is not null and exp_net > 0 then cm := round((cm - cg) * r.received / exp_net + cg, 2); end if;
    select coalesce(sum(received),0) into extra from acct_income where received is not null and received_at > prev and received_at <= r.d_to;
    select coalesce(sum(amount) filter (where paid_by='p1' and repaid_at is null),0), coalesce(sum(amount) filter (where paid_by='p2' and repaid_at is null),0), coalesce(sum(amount) filter (where paid_by='rev' or repaid_at is not null),0)
      into n1, n2, nr from acct_expenses where deleted_at is null and deduct = 'yes' and at > prev and at <= r.d_to;
    n1 := n1 + c1; n2 := n2 + c2; nr := nr + cr; need := n1 + n2 + nr;
    avail := greatest(coalesce(r.received, exp_net) + extra - cm, 0);
    q := case when need = 0 then 1 else least(1, avail / need) end;
    lft := greatest(avail - need, 0);
    c1 := n1 * (1 - q); c2 := n2 * (1 - q); cr := nr * (1 - q);
    if r.d_from <= t or exp_net > 0 then
      outp := outp || jsonb_build_object('d_from', r.d_from, 'd_to', r.d_to, 'pay_on', r.pay_on, 'expected', exp_net, 'received', r.received,
        'extra', extra, 'comm', round(cm,2), 'back1', round(n1*q,2), 'back2', round(n2*q,2), 'rev', round(nr*q,2), 'left', round(lft,2),
        'p1', round(lft*s.p1_share + n1*q,2), 'p2', round(lft*(1-s.p1_share) + n2*q,2), 'carry', round(c1+c2+cr,2));
    end if;
    prev := r.d_to;
  end loop;

  return jsonb_build_object(
    'p1_name', s.p1_name, 'p2_name', s.p2_name, 'p1_share', s.p1_share,
    'gross', g, 'net', n, 'comm', round(c,2), 'sales', cnt, 'expenses', e, 'income', inc, 'pending', pend,
    'profit', round(n + inc - c - e, 2), 'apple_in', apple_in,
    'cash', inc + apple_in - (select coalesce(sum(amount),0) from acct_expenses where deleted_at is null and (paid_by='rev' or repaid_at is not null)) - (select coalesce(sum(paid),0) from acct_marketers),
    'way', (select coalesce(sum(x.net),0) from _acct_sales() x where not exists (select 1 from acct_payouts o where o.received is not null and x.d between o.d_from and o.d_to)),
    'promo_left', greatest(0, s.promo_due - (select coalesce(sum(amount),0) from acct_expenses where deleted_at is null and paid_by='p2' and kind='marketing')),
    'refunds', (select count(*) from iap_payments where env='Production' and price > 0 and revoked_at is not null),
    'no_fx', (select count(*) from iap_payments i where i.env='Production' and i.kind<>'trial' and i.price > 0 and i.revoked_at is null and not (s.fx ? upper(coalesce(i.currency,'SAR')))),
    'payouts', outp,
    'expense_rows', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'at',at,'item',item,'amount',amount,'by',paid_by,'deduct',deduct,'kind',kind,'receipt',receipt,'repaid',repaid_at,'note',note,'who',split_part(created_by,'@',1)) order by at desc, id desc),'[]'::jsonb) from acct_expenses where deleted_at is null),
    'income_rows', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'at',at,'item',item,'amount',amount,'received',received) order by at desc),'[]'::jsonb) from acct_income),
    'marketers', (select coalesce(jsonb_agg(jsonb_build_object('code',m.code,'name',m.name,'pct',m.pct,'base',m.base,'of',m.pct_of,'d_from',m.d_from,'d_to',m.d_to,'paid',m.paid,
        'sales',(select count(*) from licenses l left join promo_codes pc on pc.name=m.code where l.source='apple' and l.env is distinct from 'Sandbox' and upper(l.offer_code) in (m.code, pc.yearly, pc.weekly)),
        'due', round(coalesce(m.pct,0) * coalesce((select sum(case when m.pct_of = 'gross' then p.gross else p.net end) from (
           select round(i.price*(s.fx->>upper(coalesce(i.currency,'SAR')))::numeric,2) gross,
             round(i.price*(s.fx->>upper(coalesce(i.currency,'SAR')))::numeric/(1+s.vat)*(1-s.apple_fee),2) net
           from iap_payments i where i.env='Production' and i.kind<>'trial' and i.price>0 and i.revoked_at is null and s.fx ? upper(coalesce(i.currency,'SAR'))
             and (i.at at time zone 'Asia/Riyadh')::date between coalesce(m.d_from,'-infinity'::date) and coalesce(m.d_to,'infinity'::date)
             and (m.base='all' or exists (select 1 from licenses l left join promo_codes pc on pc.name=m.code
               where l.hash in ('apple-sub:'||i.orig,'apple:'||i.orig) and upper(l.offer_code) in (m.code, pc.yearly, pc.weekly)))) p),0),2)
      ) order by (m.base='all') desc, m.name),'[]'::jsonb) from acct_marketers m),
    'months', (select coalesce(jsonb_agg(jsonb_build_object('m',to_char(q.m,'YYYY-MM'),'sales',q.sales,'gross',q.gross,'net',q.net,'comm',q.comm,'exp',q.exp,'inc',q.inc,'profit',q.net+q.inc-q.comm-q.exp) order by q.m desc),'[]'::jsonb) from (
        select z.m, sum(z.sales) sales, sum(z.gross) gross, sum(z.net) net, round(sum(z.comm),2) comm, sum(z.exp) exp, sum(z.inc) inc from (
          select date_trunc('month',x.d)::date m, 1 sales, x.gross, x.net, x.comm, 0::numeric exp, 0::numeric inc from _acct_sales() x
          union all select date_trunc('month',at)::date, 0,0,0,0, amount, 0 from acct_expenses where deleted_at is null
          union all select date_trunc('month',received_at)::date, 0,0,0,0,0, received from acct_income where received is not null) z group by z.m) q)
  );
end $$;
revoke all on function public.admin_acct() from public, anon;
grant execute on function public.admin_acct() to authenticated;

drop function if exists public.admin_acct_expense_set(bigint,boolean,text,boolean);
create or replace function public.admin_acct_expense_set(p_id bigint, p_receipt boolean default null, p_deduct text default null, p_delete boolean default false, p_repaid boolean default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  -- ما يرجع إلا مصروف دفعه شريك ومتفقين إنه ينخصم
  if p_repaid and not exists (select 1 from acct_expenses where id = p_id and deleted_at is null and paid_by in ('p1','p2') and coalesce(p_deduct, deduct) = 'yes') then
    return jsonb_build_object('err','bad'); end if;
  update acct_expenses set receipt = coalesce(p_receipt, receipt), deduct = coalesce(p_deduct, deduct),
    repaid_at = case when p_repaid is null then repaid_at when p_repaid then coalesce(repaid_at, (now() at time zone 'Asia/Riyadh')::date) end,
    deleted_at = case when p_delete then now() else deleted_at end, updated_by = a, updated_at = now()
  where id = p_id and deleted_at is null;
  return jsonb_build_object('ok', found);
exception when check_violation then return jsonb_build_object('err','bad');
end $$;
revoke all on function public.admin_acct_expense_set(bigint,boolean,text,boolean,boolean) from public, anon;
grant execute on function public.admin_acct_expense_set(bigint,boolean,text,boolean,boolean) to authenticated;
commit;

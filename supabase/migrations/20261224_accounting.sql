-- المحاسبة داخل لوحة الإدارة (24 ديسمبر 2026)
-- المبيعات تنقرى حية من iap_payments. المصاريف والمسوقين والدخل اليدوي في جداول مقفلة، والوصول من الدوال بس.
-- المبالغ والأسماء والنسب ما تنكتب هنا (المستودع عام)، تنضاف من SQL Editor أو من اللوحة.
-- آمن لو انعاد. يحتاج 20261213_business.sql قبله.

create table if not exists public.acct_settings(
  id int primary key default 1 check (id = 1),
  p1_name text not null default 'الشريك 1',
  p2_name text not null default 'الشريك 2',
  p1_share numeric(5,4) not null default 0.5 check (p1_share between 0 and 1),
  vat numeric(5,4) not null default 0.15 check (vat between 0 and 1),
  apple_fee numeric(5,4) not null default 0.15 check (apple_fee between 0 and 1),
  promo_due numeric(10,2) not null default 0,       -- التزام الشريك 2 للترويج
  fx jsonb not null default '{"SAR":1,"USD":3.75}'  -- عملة مو هنا ما تنحسب، وتطلع في التنبيه
);
insert into public.acct_settings(id) values (1) on conflict do nothing;

create table if not exists public.acct_expenses(
  id bigserial primary key,
  at date not null,
  item text not null check (length(item) between 1 and 120),
  amount numeric(10,2) not null check (amount > 0 and amount <= 1000000),
  paid_by text not null check (paid_by in ('p1','p2','rev')),
  deduct text not null default 'yes' check (deduct in ('yes','capital','open')), -- ينخصم قبل القسمة | رأس مال | غير محسوم
  kind text not null default 'other' check (kind in ('platform','ai','marketing','gov','other')),
  receipt boolean not null default false,
  note text check (length(note) <= 300),
  created_by text, created_at timestamptz not null default now(),
  updated_by text, updated_at timestamptz,
  deleted_at timestamptz
);

-- دخل مو من أبل (متجر قديم مثلا). ما ينحسب ربح لين يوصل
create table if not exists public.acct_income(
  id bigserial primary key,
  at date not null,
  item text not null,
  amount numeric(10,2) not null check (amount > 0),
  received numeric(10,2) check (received >= 0),
  received_at date,
  updated_by text, updated_at timestamptz
);

create table if not exists public.acct_marketers(
  code text primary key check (code ~ '^[A-Z0-9]{2,20}$'),
  name text not null,
  pct numeric(6,4) check (pct between 0 and 1),     -- فاضي: النسبة ما تحددت
  base text not null default 'code' check (base in ('all','code')),
  d_from date, d_to date,
  paid numeric(10,2) not null default 0 check (paid >= 0),
  updated_by text, updated_at timestamptz
);

-- شهور أبل المالية وموعد التحويل التقريبي (33 يوم بعد نهاية الشهر)
create table if not exists public.acct_payouts(
  d_from date primary key,
  d_to date not null,
  pay_on date not null,
  received numeric(10,2) check (received >= 0),
  updated_by text, updated_at timestamptz
);
insert into public.acct_payouts(d_from, d_to, pay_on)
select f, t, t + 33 from (values
  (date '2026-11-29', date '2027-01-02'), ('2027-01-03','2027-02-06'), ('2027-02-07','2027-03-06'),
  ('2027-03-07','2027-04-03'), ('2027-04-04','2027-05-08'), ('2027-05-09','2027-06-05'),
  ('2027-06-06','2027-07-03'), ('2027-07-04','2027-08-07'), ('2027-08-08','2027-09-04'),
  ('2027-09-05','2027-10-02')) v(f, t)
on conflict do nothing;

alter table public.acct_settings  enable row level security;
alter table public.acct_expenses  enable row level security;
alter table public.acct_income    enable row level security;
alter table public.acct_marketers enable row level security;
alter table public.acct_payouts   enable row level security;
revoke all on public.acct_settings, public.acct_expenses, public.acct_income, public.acct_marketers, public.acct_payouts from anon, authenticated;
revoke all on sequence public.acct_expenses_id_seq, public.acct_income_id_seq from anon, authenticated;

-- كل دفعة حقيقية من أبل بالريال: الإجمالي، الصافي، وعمولة المسوقين
create or replace function public._acct_sales()
returns table(d date, product text, gross numeric, net numeric, comm numeric)
language sql stable security definer set search_path = public as $$
  with s as (select * from acct_settings where id = 1),
  p as (
    select (i.at at time zone 'Asia/Riyadh')::date d, i.product, i.orig,
      round(i.price * (s.fx->>upper(coalesce(i.currency,'SAR')))::numeric, 2) gross,
      round(i.price * (s.fx->>upper(coalesce(i.currency,'SAR')))::numeric / (1 + s.vat) * (1 - s.apple_fee), 2) net
    from iap_payments i cross join s
    where i.env = 'Production' and i.kind <> 'trial' and i.price > 0 and i.revoked_at is null
      and s.fx ? upper(coalesce(i.currency,'SAR'))
  )
  select p.d, p.product, p.gross, p.net,
    round(p.net * coalesce((
      select sum(m.pct) from acct_marketers m
      where m.pct is not null
        and p.d >= coalesce(m.d_from, '-infinity'::date) and p.d <= coalesce(m.d_to, 'infinity'::date)
        and (m.base = 'all' or exists (
          select 1 from licenses l left join promo_codes c on c.name = m.code
          where l.hash in ('apple-sub:' || p.orig, 'apple:' || p.orig)
            and upper(l.offer_code) in (m.code, c.yearly, c.weekly)))
    ), 0), 4)
  from p
$$;
revoke all on function public._acct_sales() from public, anon, authenticated;

create or replace function public.admin_acct() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  s acct_settings; t date := (now() at time zone 'Asia/Riyadh')::date;
  g numeric; n numeric; c numeric; cnt int; e numeric; inc numeric; pend numeric; apple_in numeric;
  r record; outp jsonb := '[]'::jsonb; prev date := '-infinity';
  exp_net numeric; cm numeric; extra numeric; n1 numeric; n2 numeric; nr numeric; need numeric; avail numeric; q numeric; lft numeric;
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
    select coalesce(sum(x.net),0), coalesce(sum(x.comm),0) into exp_net, cm from _acct_sales() x where x.d between r.d_from and r.d_to;
    if r.received is not null and exp_net > 0 then cm := round(cm * r.received / exp_net, 2); end if;
    select coalesce(sum(received),0) into extra from acct_income where received is not null and received_at > prev and received_at <= r.d_to;
    select coalesce(sum(amount) filter (where paid_by='p1'),0), coalesce(sum(amount) filter (where paid_by='p2'),0), coalesce(sum(amount) filter (where paid_by='rev'),0)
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
    'way', (select coalesce(sum(x.net),0) from _acct_sales() x where not exists (select 1 from acct_payouts o where o.received is not null and x.d between o.d_from and o.d_to)),
    'promo_left', greatest(0, s.promo_due - (select coalesce(sum(amount),0) from acct_expenses where deleted_at is null and paid_by='p2' and kind='marketing')),
    'refunds', (select count(*) from iap_payments where env='Production' and price > 0 and revoked_at is not null),
    'no_fx', (select count(*) from iap_payments i where i.env='Production' and i.kind<>'trial' and i.price > 0 and i.revoked_at is null and not (s.fx ? upper(coalesce(i.currency,'SAR')))),
    'payouts', outp,
    'expense_rows', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'at',at,'item',item,'amount',amount,'by',paid_by,'deduct',deduct,'kind',kind,'receipt',receipt,'note',note,'who',split_part(created_by,'@',1)) order by at desc, id desc),'[]'::jsonb) from acct_expenses where deleted_at is null),
    'income_rows', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'at',at,'item',item,'amount',amount,'received',received) order by at desc),'[]'::jsonb) from acct_income),
    'marketers', (select coalesce(jsonb_agg(jsonb_build_object('code',m.code,'name',m.name,'pct',m.pct,'base',m.base,'d_from',m.d_from,'d_to',m.d_to,'paid',m.paid,
        'sales',(select count(*) from licenses l left join promo_codes pc on pc.name=m.code where l.source='apple' and l.env is distinct from 'Sandbox' and upper(l.offer_code) in (m.code, pc.yearly, pc.weekly)),
        'due', round(coalesce(m.pct,0) * coalesce((select sum(p.net) from (
           select round(i.price*(s.fx->>upper(coalesce(i.currency,'SAR')))::numeric/(1+s.vat)*(1-s.apple_fee),2) net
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

create or replace function public.admin_acct_expense_add(p_at date, p_item text, p_amount numeric, p_by text, p_deduct text, p_kind text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email(); i bigint;
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  if p_at is null or p_at < date '2026-01-01' or p_at > (now() at time zone 'Asia/Riyadh')::date + 1 or coalesce(btrim(p_item),'') = '' or coalesce(p_amount,0) <= 0 then
    return jsonb_build_object('err','bad'); end if;
  insert into acct_expenses(at,item,amount,paid_by,deduct,kind,note,created_by)
  values (p_at, left(btrim(p_item),120), round(p_amount,2), p_by, p_deduct, p_kind, nullif(left(btrim(coalesce(p_note,'')),300),''), a) returning id into i;
  return jsonb_build_object('ok',true,'id',i);
exception when check_violation or not_null_violation or numeric_value_out_of_range then return jsonb_build_object('err','bad');
end $$;

-- تعديل: إيصال، حالة الخصم، أو حذف (الحذف يخفي السطر وما يمسحه)
create or replace function public.admin_acct_expense_set(p_id bigint, p_receipt boolean default null, p_deduct text default null, p_delete boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  update acct_expenses set receipt = coalesce(p_receipt, receipt), deduct = coalesce(p_deduct, deduct),
    deleted_at = case when p_delete then now() else deleted_at end, updated_by = a, updated_at = now()
  where id = p_id and deleted_at is null;
  return jsonb_build_object('ok', found);
exception when check_violation then return jsonb_build_object('err','bad');
end $$;

-- وصلت فلوس: شهر أبل (p_from) أو دخل يدوي (p_income). مبلغ فاضي يرجعها «ما وصلت»
create or replace function public.admin_acct_received(p_amount numeric, p_from date default null, p_income bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  if p_amount < 0 or (p_from is null) = (p_income is null) then return jsonb_build_object('err','bad'); end if;
  if p_from is not null then
    update acct_payouts set received = round(p_amount,2), updated_by = a, updated_at = now() where d_from = p_from;
  else
    update acct_income set received = round(p_amount,2), received_at = case when p_amount is null then null else (now() at time zone 'Asia/Riyadh')::date end,
      updated_by = a, updated_at = now() where id = p_income;
  end if;
  return jsonb_build_object('ok', found);
exception when numeric_value_out_of_range then return jsonb_build_object('err','bad');
end $$;

-- نسبة المسوّق (0 إلى 100) واللي اندفع له
create or replace function public.admin_acct_marketer_set(p_code text, p_pct numeric, p_paid numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a text := public._admin_email();
begin
  if a is null then return jsonb_build_object('err','no'); end if;
  if p_pct < 0 or p_pct > 100 or coalesce(p_paid,0) < 0 then return jsonb_build_object('err','bad'); end if;
  update acct_marketers set pct = p_pct / 100, paid = round(coalesce(p_paid,0),2), updated_by = a, updated_at = now() where code = p_code;
  return jsonb_build_object('ok', found);
end $$;

revoke all on function public.admin_acct() from public, anon;
revoke all on function public.admin_acct_expense_add(date,text,numeric,text,text,text,text) from public, anon;
revoke all on function public.admin_acct_expense_set(bigint,boolean,text,boolean) from public, anon;
revoke all on function public.admin_acct_received(numeric,date,bigint) from public, anon;
revoke all on function public.admin_acct_marketer_set(text,numeric,numeric) from public, anon;
grant execute on function public.admin_acct() to authenticated;
grant execute on function public.admin_acct_expense_add(date,text,numeric,text,text,text,text) to authenticated;
grant execute on function public.admin_acct_expense_set(bigint,boolean,text,boolean) to authenticated;
grant execute on function public.admin_acct_received(numeric,date,bigint) to authenticated;
grant execute on function public.admin_acct_marketer_set(text,numeric,numeric) to authenticated;

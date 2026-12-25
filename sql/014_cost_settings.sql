-- cost_settings
-- 원가·환율 설정: 고칠 때마다 한 줄이 쌓이고, 마지막 줄이 지금 값이다 (이전 값이 남아 되돌릴 수 있음)
create table public.cost_settings (
  id bigint generated always as identity primary key,
  cny numeric check (cny > 0), usd numeric check (usd > 0), jpy100 numeric check (jpy100 > 0),
  vat numeric not null check (vat between 0 and 100), logistics numeric not null check (logistics between 0 and 100),
  fee_cafe24 numeric not null check (fee_cafe24 between 0 and 90),
  fee_paypal numeric not null check (fee_paypal between 0 and 45), fee_shopify numeric not null check (fee_shopify between 0 and 45),
  memo text, created_at timestamptz not null default now(), created_by uuid default auth.uid()
);
comment on column public.cost_settings.cny is '1위안 = 몇 원. 비우면 발주한 달의 월평균(발주 이력) 또는 원가를 넣을 때 쓴 환율';
comment on column public.cost_settings.usd is '1달러 = 몇 원. 비우면 가장 최근 달의 월평균';
comment on column public.cost_settings.jpy100 is '100엔 = 몇 원';
alter table public.cost_settings enable row level security;
create policy cset_select on public.cost_settings for select to authenticated using ((select private.is_member()));
create policy cset_insert on public.cost_settings for insert to authenticated with check ((select private.is_admin()));
revoke all on public.cost_settings from anon, authenticated;
grant select on public.cost_settings to authenticated;
grant insert (cny,usd,jpy100,vat,logistics,fee_cafe24,fee_paypal,fee_shopify,memo) on public.cost_settings to authenticated;
insert into public.cost_settings(vat,logistics,fee_cafe24,fee_paypal,fee_shopify,memo,created_by) values (10,10,10,5,2,'처음 값 (2026-12-24에 정한 기준)',null);

-- 지금 값. 저장하기 전 미리 계산할 때만 app.cost_preview의 값을 쓴다
create or replace function private.cost_set() returns table(cny numeric, usd numeric, jpy numeric, markup numeric, keep_c24 numeric, keep_shop numeric)
language plpgsql stable security definer set search_path to '' as $f$
declare p jsonb := nullif(current_setting('app.cost_preview', true), '')::jsonb; r public.cost_settings;
begin
  if p is not null then r := jsonb_populate_record(null::public.cost_settings, p);
  else select * into r from public.cost_settings s order by s.id desc limit 1; end if;
  return query select r.cny, r.usd, r.jpy100/100, 1+(r.vat+r.logistics)/100, 1-r.fee_cafe24/100, 1-(r.fee_paypal+r.fee_shopify)/100;
end $f$;
revoke all on function private.cost_set() from public, anon;
grant execute on function private.cost_set() to authenticated, service_role;

-- 직접 넣은 원가가 어떤 통화, 환율, 더한 비율로 계산됐는지. 있으면 설정을 따라 움직인다
alter table public.skus add column cost_cur text, add column cost_rate numeric, add column cost_markup numeric;
comment on column public.skus.cost_rate is '직접 넣은 원가를 계산할 때 쓴 환율 (1단위 = 몇 원)';
comment on column public.skus.cost_markup is '직접 넣은 원가에 곱해져 있는 부가세·물류 (1.2 = 20%)';

create temp table t_before on commit drop as select * from public.sku_margin;
create temp table t_ref on commit drop as
  select s.id, c.currency, c.cost_krw/(c.unit_price*c.markup) rate, c.markup from public.skus s
  join public.skus r on r.sku=substring(s.cost_note from '^같은 MASTER 기준 \(([^)]*)\)') join public.sku_cost c on c.sku_id=r.id
  where s.cost_krw is not null and c.source='purchase' and c.unit_price>0 and abs(c.cost_krw-s.cost_krw)<=1;
update public.skus s set cost_cur=x.cur, cost_rate=x.rate, cost_markup=1.2 from (
  select id, case when cost_note ~ '× 200 × 1\.2' then 'CNY' when cost_note ~ '× 13 × 1\.2' then 'JPY' when cost_note ~ 'USD × [0-9.]+ × 1\.2' then 'USD' else 'KRW' end cur,
    case when cost_note ~ '× 200 × 1\.2' then 200 when cost_note ~ '× 13 × 1\.2' then 13 when cost_note ~ 'USD × [0-9.]+ × 1\.2' then substring(cost_note from 'USD × ([0-9.]+) × 1\.2')::numeric else 1 end rate
  from public.skus where cost_krw is not null and (cost_note ~ '× (200|13) × 1\.2' or cost_note ~ 'USD × [0-9.]+ × 1\.2' or cost_note ~ '\(중국 매입\) × 1\.2' or cost_note ~ '중국 1,000원 × 1\.2')) x where x.id=s.id;
update public.skus s set cost_cur=r.currency, cost_rate=r.rate, cost_markup=r.markup from t_ref r where r.id=s.id;

create or replace function private.sku_cost_date() returns trigger language plpgsql set search_path='' as $f$
begin
  if new.cost_krw is null then new.cost_date:=null; new.cost_note:=null;
  elsif tg_op='INSERT' then new.cost_date:=coalesce(new.cost_date,(now() at time zone 'Asia/Seoul')::date);
  elsif new.cost_krw is distinct from old.cost_krw and new.cost_date is not distinct from old.cost_date then
    new.cost_date:=(now() at time zone 'Asia/Seoul')::date;
    if new.cost_note is not distinct from old.cost_note then new.cost_note:=null; end if;
  end if;
  -- 원가를 새로 적으면 예전 계산 근거를 지운다 (적은 금액 그대로 씀)
  if new.cost_krw is null or (tg_op='UPDATE' and new.cost_krw is distinct from old.cost_krw
    and (new.cost_cur,new.cost_rate,new.cost_markup) is not distinct from (old.cost_cur,old.cost_rate,old.cost_markup)) then
    new.cost_cur:=null; new.cost_rate:=null; new.cost_markup:=null;
  end if;
  return new;
end $f$;

create or replace view public.sku_cost with (security_invoker=true) as
with recursive st as materialized (select * from private.cost_set()),
buy as (
  select distinct on (pis.sku_id) pis.sku_id,p.unit_price,p.currency,p.order_date,p.order_no,
    case when v.country='KR' then 1::numeric else st.markup end as markup,
    coalesce(case p.currency when 'CNY' then st.cny when 'USD' then st.usd when 'JPY' then st.jpy end,p.krw_rate) as rate,
    round(p.unit_price*coalesce(case p.currency when 'CNY' then st.cny when 'USD' then st.usd when 'JPY' then st.jpy end,p.krw_rate)*case when v.country='KR' then 1::numeric else st.markup end,2) as krw
  from public.purchase_price_history p join public.purchase_item_skus pis on pis.item_id=p.item_id
    join public.purchase_orders po on po.id=p.order_id join public.vendors v on v.id=po.vendor_id cross join st
  where pis.sku_id is not null and p.unit_price_krw>0 and p.item_type='normal' and p.status not in ('draft','cancelled')
  order by pis.sku_id,p.order_date desc,p.item_id desc
), own as (
  select s.id as sku_id,(s.cost_krw is not null and (b.sku_id is null or s.cost_date>=b.order_date)) as man,
    case when s.cost_markup is null then s.cost_krw
      else round(s.cost_krw*(coalesce(case s.cost_cur when 'CNY' then st.cny when 'USD' then st.usd when 'JPY' then st.jpy end,s.cost_rate)/s.cost_rate)*(st.markup/s.cost_markup),2) end as cost_krw,
    s.cost_date,s.cost_note,b.krw,b.unit_price,b.currency,b.order_date,b.order_no,b.markup,b.rate,s.cost_markup is not null as follows
  from public.skus s left join buy b on b.sku_id=s.id cross join st
), one as (
  select sku_id,case when man then cost_krw else krw end as cost,case when man then cost_date else order_date end as cost_date,
    case when man then 'manual' when order_date is not null then 'purchase' end as source,
    case when not man then unit_price end as unit_price,case when not man then currency end as currency,
    case when not man then order_no end as order_no,case when man then cost_note end as note,
    case when not man then markup end as markup,case when not man then rate end as fx_rate,
    case when man then follows when order_date is not null then true end as follows from own
), ex as (
  select c.parent_id as root,c.component_id,c.qty::numeric as qty,1 as lvl from public.sku_components c
  union all
  select ex.root,c.component_id,ex.qty*c.qty::numeric,ex.lvl+1 from ex join public.sku_components c on c.parent_id=ex.component_id where ex.lvl<6
), bom as (
  select ex.root as sku_id,round(sum(ex.qty*o.cost),2) as cost,min(o.cost_date) as cost_date,count(*) filter (where o.cost is null) as missing
  from ex join one o on o.sku_id=ex.component_id
  where not exists(select 1 from public.sku_components c where c.parent_id=ex.component_id) group by ex.root
)
select o.sku_id,case when b.sku_id is not null then b.cost else o.cost end as cost_krw,
  case when b.sku_id is not null then b.cost_date else o.cost_date end as cost_date,
  case when b.sku_id is not null then 'bom'::text else o.source end as source,
  case when b.sku_id is null then o.unit_price end as unit_price,case when b.sku_id is null then o.currency end as currency,
  case when b.sku_id is null then o.order_no end as order_no,case when b.sku_id is null then o.note end as note,
  coalesce(b.missing,0::bigint)::integer as missing,case when b.sku_id is null then o.markup end as markup,
  case when b.sku_id is null then o.fx_rate end as fx_rate,case when b.sku_id is null then o.follows end as follows
from one o left join bom b on b.sku_id=o.sku_id;

create or replace view public.sku_margin with (security_invoker=true) as
with st as materialized (select * from private.cost_set()), one as (
  select product_id from public.channel_stock where channel='cafe24' group by product_id having count(*)=1
), hit as (
  select s.id sku_id,c.product_id,c.price from public.channel_stock c join public.skus s on s.sku=upper(c.sku)
  where c.channel='cafe24' and c.price>0 and c.status<>'stopped'
  union
  select k.sku_id,c.product_id,c.price from public.channel_stock c join one on one.product_id=c.product_id
    join public.sku_channels k on k.channel='cafe24' and k.channel_code=c.product_id
  where c.channel='cafe24' and c.price>0 and c.status<>'stopped' and not exists (select 1 from public.skus s where s.sku=upper(c.sku))
), pr as (
  select sku_id,min(price) price_c24,max(price) price_c24_max,(array_agg(product_id order by price,product_id))[1] product_c24 from hit group by sku_id
), sone as (
  select product_id from public.channel_stock where channel='shopify' group by product_id having count(*)=1
), shit as (
  select k.sku_id,c.product_id,c.price from public.channel_stock c
    join public.sku_channels k on k.channel='shopify' and k.channel_code=c.product_id and upper(k.channel_sku)=upper(c.sku)
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
  union
  select k.sku_id,c.product_id,c.price from public.channel_stock c join sone on sone.product_id=c.product_id
    join public.sku_channels k on k.channel='shopify' and k.channel_code=c.product_id and coalesce(k.channel_sku,'')=''
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
  union
  select s.id,c.product_id,c.price from public.channel_stock c join public.skus s on s.sku=upper(c.sku)
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
    and not exists (select 1 from public.sku_channels k where k.channel='shopify' and k.channel_code=c.product_id and upper(k.channel_sku)=upper(c.sku))
), spr as (
  select sku_id,min(price) price_shop,max(price) price_shop_max,(array_agg(product_id order by price,product_id))[1] product_shop from shit group by sku_id
), fx as (
  select coalesce(st.usd,l.rate) rate,case when st.usd is null then l.month end as month,st.keep_c24,st.keep_shop from st
  left join lateral (select krw_per_unit/unit::numeric rate,month from public.exchange_rates where currency='USD' order by month desc limit 1) l on true
)
select k.sku_id,k.cost_krw,k.cost_date,k.source,k.unit_price,k.currency,k.order_no,k.note,k.missing,k.markup,
  pr.price_c24,pr.price_c24_max,pr.product_c24,
  case when k.cost_krw is not null and k.missing=0 and pr.price_c24>0 then round((pr.price_c24*fx.keep_c24-k.cost_krw)/pr.price_c24*100,1) end margin_c24,
  spr.price_shop,spr.price_shop_max,spr.product_shop,fx.rate usd_krw,fx.month usd_month,
  round(spr.price_shop*fx.rate) price_shop_krw,
  case when k.cost_krw is not null and k.missing=0 and spr.price_shop>0 then round((spr.price_shop*fx.rate*fx.keep_shop-k.cost_krw)/(spr.price_shop*fx.rate)*100,1) end margin_shop,
  k.fx_rate,k.follows
from public.sku_cost k left join pr on pr.sku_id=k.sku_id left join spr on spr.sku_id=k.sku_id left join fx on true;

-- 안전장치: 숫자가 하나라도 달라지면 전체를 취소한다
do $c$ declare n int; m int; begin
  select count(*) into n from public.sku_margin a full join t_before b using (sku_id)
   where (a.cost_krw,a.cost_date,a.source,a.missing,a.markup,a.price_c24,a.margin_c24,a.price_shop,a.usd_krw,a.price_shop_krw,a.margin_shop)
     is distinct from (b.cost_krw,b.cost_date,b.source,b.missing,b.markup,b.price_c24,b.margin_c24,b.price_shop,b.usd_krw,b.price_shop_krw,b.margin_shop);
  if n>0 then raise exception '숫자가 달라진 SKU % 개', n; end if;
end $c$;

-- 저장하기 전에 결과를 미리 본다. 아무것도 저장하지 않는다
create or replace function public.cost_preview(p jsonb) returns jsonb language plpgsql volatile security definer set search_path to '' as $f$
declare r jsonb;
begin
  if not private.is_admin() then raise exception '관리자만 볼 수 있습니다'; end if;
  create temp table cp_a on commit drop as select sku_id,cost_krw,margin_c24,margin_shop from public.sku_margin;
  perform set_config('app.cost_preview', p::text, true);
  create temp table cp_b on commit drop as select sku_id,cost_krw,margin_c24,margin_shop from public.sku_margin;
  perform set_config('app.cost_preview', '', true);
  select jsonb_build_object(
    'total',count(*) filter (where a.cost_krw is not null),
    'changed',count(*) filter (where round(a.cost_krw,1) is distinct from round(b.cost_krw,1)),
    'up',count(*) filter (where b.cost_krw>a.cost_krw+0.05),'down',count(*) filter (where b.cost_krw<a.cost_krw-0.05),
    'pct',round(((percentile_cont(0.5) within group (order by b.cost_krw/nullif(a.cost_krw,0)) filter (where abs(b.cost_krw-a.cost_krw)>0.05))::numeric-1)*100,1),
    'c24',jsonb_build_object('n',count(a.margin_c24),'a60',count(*) filter (where a.margin_c24<60),'b60',count(*) filter (where b.margin_c24<60),'a40',count(*) filter (where a.margin_c24<40),'b40',count(*) filter (where b.margin_c24<40),
      'am',percentile_cont(0.5) within group (order by a.margin_c24),'bm',percentile_cont(0.5) within group (order by b.margin_c24)),
    'shop',jsonb_build_object('n',count(a.margin_shop),'a60',count(*) filter (where a.margin_shop<60),'b60',count(*) filter (where b.margin_shop<60),'a40',count(*) filter (where a.margin_shop<40),'b40',count(*) filter (where b.margin_shop<40),
      'am',percentile_cont(0.5) within group (order by a.margin_shop),'bm',percentile_cont(0.5) within group (order by b.margin_shop))
  ) into r from cp_a a join cp_b b using (sku_id);
  return r;
end $f$;
revoke all on function public.cost_preview(jsonb) from public, anon;
grant execute on function public.cost_preview(jsonb) to authenticated;

-- cost_basis_reset_on_reentry
create or replace function private.sku_cost_date() returns trigger language plpgsql set search_path='' as $f$
begin
  -- 원가를 새로 적으면(금액이나 날짜가 바뀌면) 예전 계산 근거를 지운다. 적은 금액 그대로 씀
  if new.cost_krw is null or (tg_op='UPDATE' and (new.cost_krw is distinct from old.cost_krw or new.cost_date is distinct from old.cost_date)
    and (new.cost_cur,new.cost_rate,new.cost_markup) is not distinct from (old.cost_cur,old.cost_rate,old.cost_markup)) then
    new.cost_cur:=null; new.cost_rate:=null; new.cost_markup:=null;
  end if;
  if new.cost_krw is null then new.cost_date:=null; new.cost_note:=null;
  elsif tg_op='INSERT' then new.cost_date:=coalesce(new.cost_date,(now() at time zone 'Asia/Seoul')::date);
  elsif new.cost_krw is distinct from old.cost_krw and new.cost_date is not distinct from old.cost_date then
    new.cost_date:=(now() at time zone 'Asia/Seoul')::date;
    if new.cost_note is not distinct from old.cost_note then new.cost_note:=null; end if;
  end if;
  return new;
end $f$;

-- 원가: 발주 이력의 최근 단가와 직접 입력한 원가 중 날짜가 최근인 것을 씀
alter table public.skus add column if not exists cost_date date, add column if not exists cost_note text;
comment on column public.skus.cost_krw is '직접 입력한 원가(원). 발주 이력에 더 최근 단가가 있으면 그것을 씀';
comment on column public.skus.cost_date is '직접 입력한 원가의 기준일';

create or replace function private.sku_cost_date() returns trigger language plpgsql set search_path='' as $f$
begin
  if new.cost_krw is null then new.cost_date:=null; new.cost_note:=null;
  elsif tg_op='INSERT' then new.cost_date:=coalesce(new.cost_date,(now() at time zone 'Asia/Seoul')::date);
  elsif new.cost_krw is distinct from old.cost_krw and new.cost_date is not distinct from old.cost_date then
    new.cost_date:=(now() at time zone 'Asia/Seoul')::date;
    if new.cost_note is not distinct from old.cost_note then new.cost_note:=null; end if;
  end if;
  return new;
end $f$;
drop trigger if exists skus_cost_date on public.skus;
create trigger skus_cost_date before insert or update of cost_krw,cost_date,cost_note on public.skus for each row execute function private.sku_cost_date();

create or replace view public.sku_cost with (security_invoker=true) as
with recursive buy as (
  select distinct on (pis.sku_id) pis.sku_id,p.unit_price_krw,p.unit_price,p.currency,p.order_date,p.order_no
  from public.purchase_price_history p join public.purchase_item_skus pis on pis.item_id=p.item_id
  where pis.sku_id is not null and p.unit_price_krw>0 and p.item_type='normal' and p.status not in ('draft','cancelled')
  order by pis.sku_id,p.order_date desc,p.item_id desc
), own as (
  select s.id as sku_id,(s.cost_krw is not null and (b.sku_id is null or s.cost_date>=b.order_date)) as man,
    s.cost_krw,s.cost_date,s.cost_note,b.unit_price_krw,b.unit_price,b.currency,b.order_date,b.order_no
  from public.skus s left join buy b on b.sku_id=s.id
), one as (
  select sku_id,case when man then cost_krw else unit_price_krw end as cost,
    case when man then cost_date else order_date end as cost_date,
    case when man then 'manual' when order_date is not null then 'purchase' end as source,
    case when not man then unit_price end as unit_price,case when not man then currency end as currency,
    case when not man then order_no end as order_no,case when man then cost_note end as note from own
), ex as (
  select c.parent_id as root,c.component_id,c.qty::numeric as qty,1 as lvl from public.sku_components c
  union all
  select ex.root,c.component_id,ex.qty*c.qty,ex.lvl+1 from ex join public.sku_components c on c.parent_id=ex.component_id where ex.lvl<6
), bom as (
  select ex.root as sku_id,round(sum(ex.qty*o.cost),2) as cost,min(o.cost_date) as cost_date,count(*) filter (where o.cost is null) as missing
  from ex join one o on o.sku_id=ex.component_id
  where not exists(select 1 from public.sku_components c where c.parent_id=ex.component_id) group by ex.root
)
select o.sku_id,case when b.sku_id is not null then b.cost else o.cost end as cost_krw,
  case when b.sku_id is not null then b.cost_date else o.cost_date end as cost_date,
  case when b.sku_id is not null then 'bom' else o.source end as source,
  case when b.sku_id is null then o.unit_price end as unit_price,case when b.sku_id is null then o.currency end as currency,
  case when b.sku_id is null then o.order_no end as order_no,case when b.sku_id is null then o.note end as note,
  coalesce(b.missing,0)::integer as missing
from one o left join bom b on b.sku_id=o.sku_id;
revoke all on public.sku_cost from anon,authenticated;
grant select on public.sku_cost to authenticated;

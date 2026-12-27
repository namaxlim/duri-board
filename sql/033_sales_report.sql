-- 판매실적리포트 자료 (2026-12-27)
-- sales_lines: 2026-11까지는 sales_history, 2026-12부터는 sales_orders + sales_order_items. 두 표가 11월 말에 겹치므로 날짜로 나눔
-- mall = 자사몰(고도몰 + 카페24). krw는 그 달 월평균 환율로 바꾼 원화이고, 그 달 환율이 아직 없으면 가장 가까운 앞 달을 씀
create or replace view public.sales_lines with (security_invoker = true) as
with l as (
  select channel, order_no, sold_on, sku_id, product_name, qty, amount, currency from public.sales_history where sold_on < date '2026-12-01'
  union all
  select i.channel, i.order_no, (case when i.channel='smartstore' then coalesce(o.paid_at,o.ordered_at) else o.ordered_at end at time zone 'Asia/Seoul')::date,
         i.sku_id, i.product_name, i.qty - i.claim_qty, (i.unit_price * i.qty - coalesce(i.discount,0)) * (i.qty - i.claim_qty) / nullif(i.qty,0), coalesce(o.currency,'KRW')
    from public.sales_order_items i join public.sales_orders o on o.channel=i.channel and o.order_no=i.order_no
   where o.paid and i.status_code !~ '^[CR]' and i.status_code <> 'N00' and i.qty > i.claim_qty
     and (case when i.channel='smartstore' then coalesce(o.paid_at,o.ordered_at) else o.ordered_at end at time zone 'Asia/Seoul')::date >= date '2026-12-01'
), m as (select distinct currency, date_trunc('month',sold_on)::date mon from l where currency<>'KRW'),
fx as (select m.currency, m.mon, (select e.krw_per_unit/e.unit from public.exchange_rates e where e.currency=m.currency and e.month<=m.mon order by e.month desc limit 1) r from m)
select case when l.channel in ('godo','cafe24') then 'mall' else l.channel end as channel, l.order_no, l.sold_on, l.sku_id, l.product_name, l.qty,
       case when l.currency='KRW' then l.amount else l.amount*fx.r end as krw
  from l left join fx on fx.currency=l.currency and fx.mon=date_trunc('month',l.sold_on)::date;
revoke all on public.sales_lines from anon, authenticated;
grant select on public.sales_lines to authenticated;

-- 화면에 한 번에 보내는 자료. 표마다 권한을 따로 확인하면 14초가 걸려서, 직원인지 먼저 확인하고 한 번에 읽음(security definer). 날짜는 base부터의 일수, 판매처는 chs의 순서로 줄여서 보냄
create or replace function public.sales_report_data() returns json language sql stable security definer set search_path to '' as $$
with b as (select date '2024-12-01' d0, array['mall','smartstore','ebay','shopify','amazon_jp'] chs),
l as materialized (select array_position(b.chs,s.channel)-1 ch, s.order_no, s.sold_on-b.d0 d, s.sku_id, s.product_name, s.qty, s.krw from public.sales_lines s, b where private.is_member() and s.channel=any(b.chs)),
g as (select d,ch,sku_id,sum(qty) q,round(sum(coalesce(krw,0))) k from l where sku_id is not null group by 1,2,3),
u as (select d,ch,coalesce(product_name,'(이름 없음)') n,sum(qty) q,round(sum(coalesce(krw,0))) k from l where sku_id is null group by 1,2,3),
nm as (select n,row_number() over(order by n)-1 i from (select distinct n from u) z),
use as (with recursive r as (select distinct sku_id id from g union select c.component_id from r join public.sku_components c on c.parent_id=r.id) select id from r)
select json_build_object('base',(select d0 from b),'chs',(select chs from b),
 's',(select coalesce(json_agg(json_build_array(d,ch,sku_id,q,k)),'[]') from g),
 'u',(select coalesce(json_agg(json_build_array(u.d,u.ch,nm.i,u.q,u.k)),'[]') from u join nm using(n)),
 'names',(select coalesce(json_agg(n order by i),'[]') from nm),
 'o',(select coalesce(json_agg(json_build_array(d,ch,c)),'[]') from (select d,ch,count(distinct order_no) c from l group by 1,2) z),
 'k',(select coalesce(json_agg(json_build_array(s.id,s.sku,s.master_id,s.color,s.inner_dia_mm)),'[]') from public.skus s join use on use.id=s.id),
 'c',(select coalesce(json_agg(json_build_array(c.parent_id,c.component_id,c.qty)),'[]') from public.sku_components c join use on use.id=c.parent_id),
 'm',(select coalesce(json_agg(json_build_array(m.id,m.code,coalesce(m.name_ko,m.name_en),m.category,m.status,m.kind,m.sold_alone,ls.master_id is not null)),'[]')
        from public.sku_masters m left join (select distinct s.master_id from public.channel_sku_plan p join public.skus s on s.sku=p.sku) ls on ls.master_id=m.id where private.is_member()),
 'p',(select coalesce(json_agg(json_build_array(master_id,inner_dia_mm,first_on,last_on,last_qty)),'[]') from (
        select master_id,inner_dia_mm,min(order_date) first_on,max(order_date) last_on,sum(qty) filter(where order_date=mx) last_qty
          from (select h.*,max(order_date) over(partition by master_id,inner_dia_mm) mx from public.purchase_price_history h where master_id is not null and private.is_member()) h group by 1,2) z))
$$;
revoke all on function public.sales_report_data() from public, anon;
grant execute on function public.sales_report_data() to authenticated;

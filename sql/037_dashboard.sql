-- 첫 화면 대시보드 자료 (2026-12-27). 게시글은 화면이 posts에서 따로 읽음. 날짜는 모두 한국 시간
-- o: 판매처별 오늘 들어온 주문(모두 취소된 것은 뺌), 보낼 주문(판매 주문 화면의 '보낼 주문'과 같은 기준)
-- s: 이번 달 1일부터 오늘까지와 작년 같은 기간의 매출·주문·수량. 아마존 미국은 넣지 않음
-- sl·ls는 큰 뷰를 먼저 한 번씩만 읽게 함 (따로 두지 않으면 4초 걸림)
-- z: 최근 90일에 팔렸는데 지금 그 판매처에서 살 수 없는 SKU. '품절 맞음'·'단종'으로 표시한 것은 빼고, 같은 판매처의 다른 상품에 재고가 남아 있으면 뺌
create or replace function public.dashboard_data() returns json language sql stable security definer set search_path to '' as $$
with d as materialized (select (now() at time zone 'Asia/Seoul')::date t where private.is_member()),
sl as materialized (select channel,order_no,sold_on,sku_id,qty,krw from public.sales_lines),
ls as materialized (select sku_id,channel,item_id,tracked,quantity from public.listing_sku where status='active'),
o as (select o.channel, o.order_no, (o.ordered_at at time zone 'Asia/Seoul')::date=d.t and bool_or(i.status_code !~ '^C') td,
        o.exported_at is null and bool_or(i.status_code='N20' or (o.channel='smartstore' and i.status_code='N10')) rd
        from d, public.sales_orders o join public.sales_order_items i on i.channel=o.channel and i.order_no=o.order_no
       where o.ordered_at >= now()-interval '31 days' and o.channel in ('cafe24','smartstore','ebay','shopify','amazon_jp') group by o.channel,o.order_no,o.ordered_at,o.exported_at,d.t),
s as (select l.channel, l.sold_on>=date_trunc('month',d.t)::date cur, sum(coalesce(l.krw,0)) k, count(distinct l.order_no) n, sum(l.qty) q
        from d, sl l where l.channel in ('mall','smartstore','ebay','shopify','amazon_jp')
         and (l.sold_on between date_trunc('month',d.t)::date and d.t or l.sold_on between (date_trunc('month',d.t)-interval '1 year')::date and (d.t-interval '1 year')::date) group by 1,2),
q as materialized (select l.sku_id, sum(l.qty) q from d, sl l where l.sold_on>d.t-90 and l.sku_id is not null group by 1),
z as (select l.sku_id, l.channel from ls l join q on q.sku_id=l.sku_id left join public.channel_stock_marks m on m.channel=l.channel and m.item_id=l.item_id
       group by 1,2 having bool_and(l.tracked and l.quantity<=0) and bool_or(coalesce(m.mark,'refill')='refill'))
select json_build_object('today',(select t from d),
 'o',(select coalesce(json_object_agg(channel,json_build_array(a,b)),'{}') from (select channel,count(*) filter(where td) a,count(*) filter(where rd) b from o group by 1) x),
 's',(select coalesce(json_agg(json_build_array(channel,cur,round(k),n,q)),'[]') from s),
 'z',(select coalesce(json_agg(json_build_array(k.id,k.sku,coalesce(m.name_ko,m.name_en),x.c,q.q) order by q.q desc,k.sku),'[]') from (select sku_id,array_agg(channel order by array_position(array['cafe24','smartstore','ebay','shopify'],channel)) c from z group by 1) x
        join q on q.sku_id=x.sku_id join public.skus k on k.id=x.sku_id join public.sku_masters m on m.id=k.master_id where k.status='active'),
 'r',(select coalesce(json_object_agg(channel,f),'{}') from (select r.channel,max(r.finished_at) f from d, public.channel_sync_runs r where r.ok and r.started_at>now()-interval '30 days' group by 1) x))
$$;
revoke all on function public.dashboard_data() from public, anon;
grant execute on function public.dashboard_data() to authenticated;

-- 쇼피파이 판매가와 수익률을 sku_margin 끝에 더한다.
-- 수수료 7% = 페이팔 5% + 쇼피파이 2%, 환율 = 가장 최근 달의 월평균 달러 환율 (2026-12-24 대표 결정)
-- 배송비는 고객이 내므로 넣지 않는다.
create or replace view public.sku_margin with (security_invoker=true) as
with one as (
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
  -- 1) 연결표: 상품번호와 채널 SKU가 모두 같은 것
  select k.sku_id,c.product_id,c.price from public.channel_stock c
    join public.sku_channels k on k.channel='shopify' and k.channel_code=c.product_id and upper(k.channel_sku)=upper(c.sku)
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
  union
  -- 2) 연결표에 채널 SKU가 없고 옵션이 하나뿐인 상품
  select k.sku_id,c.product_id,c.price from public.channel_stock c join sone on sone.product_id=c.product_id
    join public.sku_channels k on k.channel='shopify' and k.channel_code=c.product_id and coalesce(k.channel_sku,'')=''
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
  union
  -- 3) 우리 SKU와 글자가 같은 것 (연결표에 다른 뜻으로 적힌 채널 SKU는 뺀다)
  select s.id,c.product_id,c.price from public.channel_stock c join public.skus s on s.sku=upper(c.sku)
  where c.channel='shopify' and c.price>0 and c.status='active' and c.currency='USD'
    and not exists (select 1 from public.sku_channels k where k.channel='shopify' and k.channel_code=c.product_id and upper(k.channel_sku)=upper(c.sku))
), spr as (
  select sku_id,min(price) price_shop,max(price) price_shop_max,(array_agg(product_id order by price,product_id))[1] product_shop from shit group by sku_id
), fx as (
  select krw_per_unit/unit rate,month from public.exchange_rates where currency='USD' order by month desc limit 1
)
select k.sku_id,k.cost_krw,k.cost_date,k.source,k.unit_price,k.currency,k.order_no,k.note,k.missing,k.markup,
  pr.price_c24,pr.price_c24_max,pr.product_c24,
  case when k.cost_krw is not null and k.missing=0 and pr.price_c24>0 then round((pr.price_c24*0.9-k.cost_krw)/pr.price_c24*100,1) end margin_c24,
  spr.price_shop,spr.price_shop_max,spr.product_shop,fx.rate usd_krw,fx.month usd_month,
  round(spr.price_shop*fx.rate) price_shop_krw,
  case when k.cost_krw is not null and k.missing=0 and spr.price_shop>0 then round((spr.price_shop*fx.rate*0.93-k.cost_krw)/(spr.price_shop*fx.rate)*100,1) end margin_shop
from public.sku_cost k left join pr on pr.sku_id=k.sku_id left join spr on spr.sku_id=k.sku_id left join fx on true;

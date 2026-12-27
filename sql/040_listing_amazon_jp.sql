-- 리스팅 관리에 아마존 재팬 추가 (2026-12-27 대표 요청)
-- 셀러센트럴 파일로 연결한 상품을 channel_stock에 넣고(SKU, ASIN, 상태만. 수량·단가는 API 연결 뒤), listing_sku가 아마존 재팬 연결도 읽게 함
create or replace view public.listing_sku with (security_invoker=true) as
with lk as (select sku_id,channel,channel_code,channel_sku from public.sku_channels where channel in('cafe24','ebay','shopify','amazon_jp') and channel_code is not null
  union select sku_id,channel,channel_code,channel_sku from public.sku_channel_links where channel in('cafe24','ebay','shopify','amazon_jp') and channel_code is not null),
ky as (select sku_id,channel,channel_code,upper(channel_sku) k from lk where channel_sku is not null union select l.sku_id,l.channel,l.channel_code,s.sku from lk l join public.skus s on s.id=l.sku_id),
one as (select channel,product_id,min(item_id) item_id from public.channel_stock group by 1,2 having count(*)=1),
h0 as (select k.sku_id,c.channel,c.item_id from ky k join public.channel_stock c on c.channel=k.channel and c.product_id=k.channel_code and upper(c.sku)=k.k
  union select l.sku_id,o.channel,o.item_id from lk l join one o on o.channel=l.channel and o.product_id=l.channel_code),
hit as (select * from h0
  union select s.id,c.channel,c.item_id from public.channel_stock c join public.skus s on s.sku=c.sku left join h0 on h0.channel=c.channel and h0.item_id=c.item_id where c.channel in('cafe24','shopify') and h0.item_id is null
  union select s.id,c.channel,c.item_id from public.channel_stock c join public.channel_sku_plan p on p.channel=c.channel and p.item_id=c.item_id join public.skus s on s.sku=p.sku
    left join public.skus e on e.sku=c.sku where c.channel='cafe24' and e.id is null)
select h.sku_id,h.channel,c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from hit h join public.channel_stock c on c.channel=h.channel and c.item_id=h.item_id
union all
select s.id,'smartstore',c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from public.channel_sku_plan p join public.skus s on s.sku=p.sku join public.channel_stock c on c.channel=p.channel and c.item_id=p.item_id where p.channel='smartstore';

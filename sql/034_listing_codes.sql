-- 리스팅 관리: SKU를 못 찾던 카페24 상품 연결 (2026-12-27)
-- 옛 연결표(sku_channels, sku_channel_links)에 없어도, 판매처에 적힌 코드가 우리 SKU와 같으면 연결함(카페24, 쇼피파이).
-- 이미 연결된 것은 그대로 둠(12개 묶음에 낱개 SKU가 적힌 상품이 있음).
-- 이베이는 SKU 칸이 옵션과 바뀐 상품이 있어 넣지 않음. 카페24 코드가 SKU가 아니면 SKU 입력 기록(channel_sku_plan)에서 찾음
create or replace view public.listing_sku with (security_invoker=true) as
with lk as (select sku_id,channel,channel_code,channel_sku from public.sku_channels where channel in('cafe24','ebay','shopify') and channel_code is not null
  union select sku_id,channel,channel_code,channel_sku from public.sku_channel_links where channel in('cafe24','ebay','shopify') and channel_code is not null),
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

-- 카페24에서 옵션을 다시 만들어 품목코드가 비어 있는 두 상품은 색상으로 연결
insert into public.channel_sku_plan(channel,item_id,product_id,sku,state,note)
select 'cafe24',c.item_id,c.product_id,s.sku,'skipped','카페24에서 옵션을 다시 만들어 자체 품목코드가 비어 있음. 색상으로 연결함 (2026-12-27)'
from public.channel_stock c join public.skus s on s.sku=(case c.product_id when '2416' then 'W-E130-' else 'CK25-G190-' end)||substring(c.option_name from '\(([A-Z]+)\)$')
where c.channel='cafe24' and c.product_id in('2416','2803') on conflict do nothing;

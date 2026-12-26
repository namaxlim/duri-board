-- listing_page
-- 리스팅 관리(#listings): 카페24 상품을 기준으로 다른 판매처의 등록 여부, 단가, 재고, 대표 사진을 나란히 보기. 판매처에는 아무것도 쓰지 않음
create table public.listing_skip(
  product_id text not null, channel text not null check (channel in ('smartstore','ebay','shopify','amazon_jp')),
  updated_at timestamptz not null default now(), updated_by uuid default auth.uid() references public.members(user_id) on delete set null,
  primary key(product_id,channel));
comment on table public.listing_skip is '카페24 상품 가운데 그 판매처에는 일부러 올리지 않는 것';
alter table public.listing_skip enable row level security;
create policy ls_select on public.listing_skip for select to authenticated using ((select private.is_member()));
create policy ls_insert on public.listing_skip for insert to authenticated with check ((select private.is_member()));
create policy ls_delete on public.listing_skip for delete to authenticated using ((select private.is_member()));
revoke all on public.listing_skip from anon;

-- SKU 하나가 각 판매처의 어느 옵션인지. 스마트스토어는 네이버에 SKU 칸이 비어 있어 연결표(channel_sku_plan)로 찾음
create view public.listing_sku with (security_invoker=true) as
with lk as (select sku_id,channel,channel_code,channel_sku from public.sku_channels where channel in('cafe24','ebay','shopify') and channel_code is not null
  union select sku_id,channel,channel_code,channel_sku from public.sku_channel_links where channel in('cafe24','ebay','shopify') and channel_code is not null),
one as (select channel,product_id from public.channel_stock group by 1,2 having count(*)=1)
select l.sku_id,l.channel,c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from lk l join public.skus s on s.id=l.sku_id join public.channel_stock c on c.channel=l.channel and c.product_id=l.channel_code
 and (upper(c.sku)=upper(l.channel_sku) or upper(c.sku)=s.sku or exists(select 1 from one o where o.channel=c.channel and o.product_id=c.product_id))
union all
select s.id,'smartstore',c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from public.channel_sku_plan p join public.skus s on s.sku=p.sku join public.channel_stock c on c.channel=p.channel and c.item_id=p.item_id where p.channel='smartstore';

create function public.listing_bundle() returns json language sql stable security invoker set search_path=public set jit=off as $$
with v as materialized (select * from listing_sku),
base as (select product_id pid,min(title) t,min(image_url) img,case when bool_or(status='active') then 'active' else min(status) end st,min(price) p0,max(price) p1,count(*) n,
   min(quantity) filter(where tracked) q0,count(*) filter(where tracked and quantity<=0) z,bool_or(sku='C24-ONLY') only24 from channel_stock where channel='cafe24' group by 1),
cs as (select distinct product_id pid,sku_id,price from v where channel='cafe24'),
ms as (select cs.pid,array_agg(distinct m.code) codes,min(m.category) cat,count(distinct cs.sku_id) n from cs join skus s on s.id=cs.sku_id join sku_masters m on m.id=s.master_id group by 1),
x as (select cs.pid,o.channel,o.product_id cp,min(o.title) t,min(o.image_url) img,min(o.item_id) item,case when bool_or(o.status='active') then 'active' else min(o.status) end st,
   count(distinct o.sku_id) n,min(o.price) p0,max(o.price) p1,min(o.currency) cur,min(o.quantity) filter(where o.tracked) q0,count(*) filter(where o.tracked and o.quantity<=0) z,
   count(*) filter(where o.channel='smartstore' and o.price<>cs.price) pd
  from cs join v o on o.sku_id=cs.sku_id and o.channel<>'cafe24' group by 1,2,3),
nn as (select cs.pid,o.channel,count(distinct o.sku_id) n from cs join v o on o.sku_id=cs.sku_id and o.channel<>'cafe24' group by 1,2),
ch as (select x.pid,x.channel,json_build_object('n',min(nn.n),'l',json_agg(json_build_object('id',x.cp,'t',x.t,'i',x.img,'it',x.item,'st',x.st,'n',x.n,'p0',x.p0,'p1',x.p1,'c',x.cur,'q',x.q0,'z',x.z,'pd',x.pd) order by (x.st='active') desc,x.n desc,x.cp)) j
  from x join nn on nn.pid=x.pid and nn.channel=x.channel group by 1,2),
ca as (select pid,json_object_agg(channel,j) j from ch group by 1),
sk as (select product_id pid,json_agg(channel) j from listing_skip group by 1)
select coalesce(json_agg(json_build_object('p',b.pid,'t',b.t,'i',b.img,'st',b.st,'p0',b.p0,'p1',b.p1,'o',b.n,'q',b.q0,'z',b.z,'only',b.only24,'m',ms.codes,'cat',ms.cat,'n',coalesce(ms.n,0),'ch',coalesce(ca.j,'{}'::json),'skip',coalesce(sk.j,'[]'::json)) order by b.pid::bigint desc),'[]'::json)
from base b left join ms on ms.pid=b.pid left join ca on ca.pid=b.pid left join sk on sk.pid=b.pid $$;

-- 상품 하나를 펼쳤을 때: SKU별로 판매처마다 단가와 수량
create function public.listing_detail(pid text) returns json language sql stable security invoker set search_path=public set jit=off as $$
with c as (select distinct sku_id from listing_sku where channel='cafe24' and product_id=pid)
select coalesce(json_agg(json_build_object('id',s.id,'sku',s.sku,'ch',(select json_object_agg(channel,j) from (select v.channel,json_agg(json_build_object('p',v.price,'c',v.currency,'q',case when v.tracked then v.quantity end,'st',v.status,'id',v.product_id) order by (v.status='active') desc,v.product_id) j from listing_sku v where v.sku_id=s.id and (v.channel<>'cafe24' or v.product_id=pid) group by 1) z)) order by s.sku),'[]'::json)
from c join skus s on s.id=c.sku_id $$;
revoke all on function public.listing_bundle() from public,anon; grant execute on function public.listing_bundle() to authenticated;
revoke all on function public.listing_detail(text) from public,anon; grant execute on function public.listing_detail(text) to authenticated;
revoke all on public.listing_sku from anon;

-- listing_page_speed
create or replace view public.listing_sku with (security_invoker=true) as
with lk as (select sku_id,channel,channel_code,channel_sku from public.sku_channels where channel in('cafe24','ebay','shopify') and channel_code is not null
  union select sku_id,channel,channel_code,channel_sku from public.sku_channel_links where channel in('cafe24','ebay','shopify') and channel_code is not null),
ky as (select sku_id,channel,channel_code,upper(channel_sku) k from lk where channel_sku is not null union select l.sku_id,l.channel,l.channel_code,s.sku from lk l join public.skus s on s.id=l.sku_id),
one as (select channel,product_id,min(item_id) item_id from public.channel_stock group by 1,2 having count(*)=1),
hit as (select k.sku_id,c.channel,c.item_id from ky k join public.channel_stock c on c.channel=k.channel and c.product_id=k.channel_code and upper(c.sku)=k.k
  union select l.sku_id,o.channel,o.item_id from lk l join one o on o.channel=l.channel and o.product_id=l.channel_code)
select h.sku_id,h.channel,c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from hit h join public.channel_stock c on c.channel=h.channel and c.item_id=h.item_id
union all
select s.id,'smartstore',c.product_id,c.item_id,c.title,c.price,c.currency,c.quantity,c.tracked,c.status,c.image_url
from public.channel_sku_plan p join public.skus s on s.sku=p.sku join public.channel_stock c on c.channel=p.channel and c.item_id=p.item_id where p.channel='smartstore';

-- listing_detail_speed
create or replace function public.listing_detail(pid text) returns json language sql stable security invoker set search_path=public set jit=off as $$
with v as materialized (select * from listing_sku),
c as (select distinct sku_id from v where channel='cafe24' and product_id=pid),
a as (select v.sku_id,v.channel,json_agg(json_build_object('p',v.price,'c',v.currency,'q',case when v.tracked then v.quantity end,'st',v.status,'id',v.product_id) order by (v.status='active') desc,v.product_id) j
  from v join c using(sku_id) where v.channel<>'cafe24' or v.product_id=pid group by 1,2),
b as (select sku_id,json_object_agg(channel,j) j from a group by 1)
select coalesce(json_agg(json_build_object('id',s.id,'sku',s.sku,'ch',b.j) order by s.sku),'[]'::json) from b join skus s on s.id=b.sku_id $$;

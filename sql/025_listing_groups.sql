-- listing_groups_dups
-- 리스팅 관리: MASTER별 등록 수(g, MASTER가 2개 이상인 상품만)와 중복(같은 SKU가 한 판매처의 판매 중인 상품 2개 이상에 있음: ch.*.d, 카페24는 cd)
create or replace function public.listing_bundle() returns json language sql stable security invoker set search_path=public set jit=off as $$
with v as materialized (select * from listing_sku),
base as (select product_id pid,min(title) t,min(image_url) img,case when bool_or(status='active') then 'active' else min(status) end st,min(price) p0,max(price) p1,count(*) n,
   min(quantity) filter(where tracked) q0,count(*) filter(where tracked and quantity<=0) z,bool_or(sku='C24-ONLY') only24 from channel_stock where channel='cafe24' group by 1),
cs as materialized (select distinct v.product_id pid,v.sku_id,v.price,m.code,m.category from v join skus s on s.id=v.sku_id join sku_masters m on m.id=s.master_id where v.channel='cafe24'),
ms as (select pid,array_agg(distinct code) codes,min(category) cat,count(distinct sku_id) n from cs group by 1),
x as (select cs.pid,o.channel,o.product_id cp,min(o.title) t,min(o.image_url) img,min(o.item_id) item,case when bool_or(o.status='active') then 'active' else min(o.status) end st,
   count(distinct o.sku_id) n,min(o.price) p0,max(o.price) p1,min(o.currency) cur,min(o.quantity) filter(where o.tracked) q0,count(*) filter(where o.tracked and o.quantity<=0) z,
   count(*) filter(where o.channel='smartstore' and o.price<>cs.price) pd
  from cs join v o on o.sku_id=cs.sku_id and o.channel<>'cafe24' group by 1,2,3),
dp as (select channel,sku_id from v where status='active' group by 1,2 having count(distinct product_id)>1),
dn as (select cs.pid,dp.channel,count(distinct dp.sku_id) d from cs join dp on dp.sku_id=cs.sku_id group by 1,2),
gn as (select cs.pid,cs.code,o.channel,count(distinct o.sku_id) n from cs join v o on o.sku_id=cs.sku_id group by 1,2,3),
gc as (select pid,code,json_object_agg(channel,n) c from gn group by 1,2),
gg as (select pid,json_agg(json_build_object('m',code,'c',c) order by code) j from gc group by 1 having count(*)>1),
nn as (select pid,channel,sum(n) n from gn where channel<>'cafe24' group by 1,2),
ch as (select x.pid,x.channel,json_build_object('n',min(nn.n),'d',coalesce(min(dn.d),0),'l',json_agg(json_build_object('id',x.cp,'t',x.t,'i',x.img,'it',x.item,'st',x.st,'n',x.n,'p0',x.p0,'p1',x.p1,'c',x.cur,'q',x.q0,'z',x.z,'pd',x.pd) order by (x.st='active') desc,x.n desc,x.cp)) j
  from x join nn on nn.pid=x.pid and nn.channel=x.channel left join dn on dn.pid=x.pid and dn.channel=x.channel group by 1,2),
ca as (select pid,json_object_agg(channel,j) j from ch group by 1),
sk as (select product_id pid,json_agg(channel) j from listing_skip group by 1)
select coalesce(json_agg(json_build_object('p',b.pid,'t',b.t,'i',b.img,'st',b.st,'p0',b.p0,'p1',b.p1,'o',b.n,'q',b.q0,'z',b.z,'only',b.only24,'m',ms.codes,'cat',ms.cat,'n',coalesce(ms.n,0),'g',gg.j,'cd',coalesce(c4.d,0),'ch',coalesce(ca.j,'{}'::json),'skip',coalesce(sk.j,'[]'::json)) order by b.pid::bigint desc),'[]'::json)
from base b left join ms on ms.pid=b.pid left join gg on gg.pid=b.pid left join dn c4 on c4.pid=b.pid and c4.channel='cafe24' left join ca on ca.pid=b.pid left join sk on sk.pid=b.pid $$;

create or replace function public.listing_detail(pid text) returns json language sql stable security invoker set search_path=public set jit=off as $$
with v as materialized (select * from listing_sku),
c as (select distinct sku_id from v where channel='cafe24' and product_id=pid),
a as (select v.sku_id,v.channel,json_agg(json_build_object('p',v.price,'c',v.currency,'q',case when v.tracked then v.quantity end,'st',v.status,'id',v.product_id,'it',v.item_id) order by (v.product_id=pid and v.channel='cafe24') desc,(v.status='active') desc,v.product_id) j
  from v join c using(sku_id) group by 1,2),
b as (select sku_id,json_object_agg(channel,j) j from a group by 1)
select coalesce(json_agg(json_build_object('id',s.id,'sku',s.sku,'m',m.code,'ch',b.j) order by m.code,s.sku),'[]'::json) from b join skus s on s.id=b.sku_id join sku_masters m on m.id=s.master_id $$;

-- listing_plan
-- 임시 결과(CTE)의 줄 수를 작게 잘못 예측해 한 줄씩 비교하는 방식으로 느려지는 것을 막음
alter function public.listing_bundle() set enable_nestloop=off;
alter function public.listing_bundle() set work_mem='32MB';
alter function public.listing_detail(text) set enable_nestloop=off;
alter function public.listing_detail(text) set work_mem='32MB';

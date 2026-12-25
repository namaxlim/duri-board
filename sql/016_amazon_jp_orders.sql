-- 아마존 재팬 주문 (2026-12-25). 납품서 PDF를 브라우저에서 읽어 주문번호, 상품, 수량, 금액만 보낸다.
-- 받는 분 이름, 전화번호, 주소, 우편번호는 이 함수들이 받지도 저장하지도 않는다
-- stock_qty, stock_sku_id: 이 상품 줄 때문에 본사 재고에서 뺀 수량과 SKU. 비어 있으면 아직 빼지 않은 것 (두 번 빼는 것을 막고, 취소할 때 그대로 되돌림)
alter table public.sales_order_items add column if not exists stock_qty integer, add column if not exists stock_sku_id bigint references public.skus(id) on delete set null;
comment on column public.sales_order_items.stock_qty is '본사 재고에서 뺀 수량. 비어 있으면 빼지 않음';

-- SKU 찾기: 우리 SKU와 똑같은 것 → 아마존 재팬 연결 → 다른 판매처에서 확인된 옛 이름. 여러 개에 걸리면 연결하지 않음
create or replace function private.amazon_jp_sku(t text) returns bigint language plpgsql stable set search_path to '' as $f$
declare ids bigint[];
begin
  select array_agg(id) into ids from public.skus where sku = t;
  if ids is null then
    select array_agg(distinct x.sku_id) into ids from (select sku_id, channel, channel_sku from public.sku_channels union all select sku_id, channel, channel_sku from public.sku_channel_links) x where x.channel='amazon_jp' and x.channel_sku=t;
  end if;
  if ids is null then
    select array_agg(distinct x.sku_id) into ids from (select sku_id, channel_sku from public.sku_channels union all select sku_id, channel_sku from public.sku_channel_links) x where x.channel_sku=t;
  end if;
  return case when cardinality(ids)=1 then ids[1] end;
end $f$;

create or replace function public.amazon_jp_save(p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare o jsonb; i jsonb; sid bigint; nm text; added int:=0; seen int:=0; isnew boolean;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p) not between 1 and 200 then raise exception '형식이 맞지 않습니다'; end if;
  for o in select * from jsonb_array_elements(p) loop
    if coalesce(o->>'order_no','') !~ '^\d{3}-\d{7}-\d{7}$' or jsonb_typeof(o->'items') is distinct from 'array' or jsonb_array_length(o->'items')=0 then raise exception '주문번호가 올바르지 않습니다'; end if;
    insert into public.sales_orders(channel,order_no,ordered_at,paid,item_amount,shipping_fee,payment_amount,currency,country)
      values('amazon_jp',o->>'order_no',(o->>'date')::date::timestamp at time zone 'Asia/Tokyo',true,(o->>'item_amount')::numeric,(o->>'shipping_fee')::numeric,(o->>'payment_amount')::numeric,'JPY','JP')
      on conflict (channel,order_no) do nothing;
    isnew := found; if isnew then added:=added+1; else seen:=seen+1; end if;
    for i in select * from jsonb_array_elements(o->'items') loop
      if coalesce(i->>'item_no','') !~ '^\d{8,20}$' or (i->>'qty')::int not between 1 and 9999 then raise exception '상품 줄이 올바르지 않습니다: %', o->>'order_no'; end if;
      sid := private.amazon_jp_sku(i->>'sku'); nm := null; if sid is not null then select sku into nm from public.skus where id=sid; end if;
      -- 이미 있는 줄은 SKU 연결만 새로 맞춤. 상태와 뺀 수량은 건드리지 않음
      insert into public.sales_order_items as t(channel,item_no,order_no,product_no,product_name,sku_text,sku_id,qty,unit_price,discount,status_code,status_text)
        values('amazon_jp',i->>'item_no',o->>'order_no',i->>'asin',left(i->>'name',500),coalesce(nm,i->>'sku'),sid,(i->>'qty')::int,(i->>'unit_price')::numeric,0,'N20','보낼 주문')
        on conflict (channel,item_no) do update set sku_id=excluded.sku_id, sku_text=excluded.sku_text where t.stock_qty is null and t.order_no=excluded.order_no;
    end loop;
  end loop;
  return jsonb_build_object('added',added,'seen',seen);
end $f$;

-- 엑셀을 만들 때: 만든 때를 기록하고, 아직 빼지 않은 상품만 본사 재고에서 뺌. 다시 만들어도 한 번만 빠짐
create or replace function public.amazon_jp_done(p_orders text[]) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0; miss int:=0;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  perform 1 from public.sales_orders where channel='amazon_jp' and order_no=any(p_orders) order by order_no for update;
  if exists(select 1 from public.sales_order_items where channel='amazon_jp' and order_no=any(p_orders) and status_code like 'C%') then raise exception '취소한 주문이 들어 있습니다'; end if;
  for r in select i.item_no,i.order_no,i.sku_id,i.qty,m.track_stock from public.sales_order_items i left join public.skus s on s.id=i.sku_id left join public.sku_masters m on m.id=s.master_id
    where i.channel='amazon_jp' and i.order_no=any(p_orders) and i.stock_qty is null order by i.item_no loop
    if r.sku_id is null then miss:=miss+1; continue; end if;
    if r.track_stock then
      insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.sku_id,'out','domestic',-r.qty,'아마존 재팬 '||r.order_no,auth.uid());
      update public.sales_order_items set stock_qty=r.qty, stock_sku_id=r.sku_id where channel='amazon_jp' and item_no=r.item_no; n:=n+1;
    end if;
  end loop;
  update public.sales_orders set exported_at=now(), exported_by=auth.uid() where channel='amazon_jp' and order_no=any(p_orders);
  update public.sales_order_items set status_code='N40', status_text='엑셀 만듦' where channel='amazon_jp' and order_no=any(p_orders);
  return jsonb_build_object('out',n,'no_sku',miss);
end $f$;

-- 취소: 뺐던 재고를 되돌림. p_cancel=false면 취소를 풀고 다시 보낼 주문으로
create or replace function public.amazon_jp_cancel(p_order text, p_cancel boolean) returns integer language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  perform 1 from public.sales_orders where channel='amazon_jp' and order_no=p_order for update;
  if not found then raise exception '주문을 찾을 수 없습니다'; end if;
  if p_cancel then
    for r in select item_no,stock_sku_id,stock_qty from public.sales_order_items where channel='amazon_jp' and order_no=p_order and stock_qty is not null loop
      if r.stock_sku_id is not null then insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.stock_sku_id,'in','domestic',r.stock_qty,'아마존 재팬 '||p_order||' 취소',auth.uid()); n:=n+1; end if;
    end loop;
    update public.sales_order_items set status_code='C40', status_text='취소', stock_qty=null, stock_sku_id=null where channel='amazon_jp' and order_no=p_order;
  else
    update public.sales_order_items set status_code='N20', status_text='보낼 주문' where channel='amazon_jp' and order_no=p_order and status_code like 'C%';
    if found then update public.sales_orders set exported_at=null, exported_by=null where channel='amazon_jp' and order_no=p_order; end if;
  end if;
  return n;
end $f$;
revoke all on function private.amazon_jp_sku(text), public.amazon_jp_save(jsonb), public.amazon_jp_done(text[]), public.amazon_jp_cancel(text,boolean) from public, anon;
grant execute on function public.amazon_jp_save(jsonb), public.amazon_jp_done(text[]), public.amazon_jp_cancel(text,boolean) to authenticated;

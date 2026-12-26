-- 이베이 출고 (2026-12-26). K-Packet 엑셀을 만들거나 [린코스 출고]를 누르는 순간 본사 재고에서 빼고 출력완료로 옮김 (대표 결정)
alter table public.sales_orders add column if not exists ship_via text;
comment on column public.sales_orders.ship_via is '보낸 물류. kpacket = 우체국 K-Packet, rincos = 린코스 (이베이만 기록)';

-- 아직 빼지 않은 상품만 뺌. 다시 눌러도 한 번만 빠짐 (sales_order_items.stock_qty)
create or replace function public.ebay_ship_done(p_orders text[], p_via text) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0; miss int:=0; cnt int;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  if p_via is null or p_via not in ('kpacket','rincos') then raise exception '물류가 올바르지 않습니다'; end if;
  if coalesce(cardinality(p_orders),0) not between 1 and 200 then raise exception '주문을 골라 주세요'; end if;
  perform 1 from public.sales_orders where channel='ebay' and order_no=any(p_orders) order by order_no for update;
  get diagnostics cnt = row_count;
  if cnt <> (select count(distinct x) from unnest(p_orders) x) then raise exception '찾을 수 없는 주문이 들어 있습니다'; end if;
  if exists(select 1 from public.sales_order_items where channel='ebay' and order_no=any(p_orders) and status_code not in ('N20','N40')) then raise exception '취소했거나 입금 전인 주문이 들어 있습니다. 새로 가져온 뒤 다시 해 주세요'; end if;
  for r in select i.item_no,i.order_no,i.sku_id,i.qty,m.track_stock,
      (m.kind='set' and not exists(select 1 from public.sku_components c where c.parent_id=i.sku_id)) as empty_set
    from public.sales_order_items i left join public.skus s on s.id=i.sku_id left join public.sku_masters m on m.id=s.master_id
    where i.channel='ebay' and i.order_no=any(p_orders) and i.stock_qty is null and i.qty>0 order by i.item_no loop
    if r.sku_id is null or r.empty_set then miss:=miss+1; continue; end if;
    if r.track_stock then
      insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.sku_id,'out','domestic',-r.qty,'이베이 '||r.order_no||case p_via when 'rincos' then ' 린코스' else ' K-Packet' end,auth.uid());
      update public.sales_order_items set stock_qty=r.qty, stock_sku_id=r.sku_id where channel='ebay' and item_no=r.item_no; n:=n+1;
    end if;
  end loop;
  update public.sales_orders set exported_at=now(), exported_by=auth.uid(), ship_via=p_via where channel='ebay' and order_no=any(p_orders);
  return jsonb_build_object('out',n,'no_sku',miss);
end $f$;

-- 잘못 눌렀거나 취소된 주문: 뺐던 재고를 되돌리고 출고 처리를 지움
create or replace function public.ebay_ship_undo(p_order text) returns integer language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  perform 1 from public.sales_orders where channel='ebay' and order_no=p_order and exported_at is not null for update;
  if not found then raise exception '출고 처리한 주문이 아닙니다'; end if;
  for r in select item_no,stock_sku_id,stock_qty from public.sales_order_items where channel='ebay' and order_no=p_order and stock_qty is not null loop
    if r.stock_sku_id is not null then insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.stock_sku_id,'in','domestic',r.stock_qty,'이베이 '||p_order||' 출고 되돌림',auth.uid()); n:=n+1; end if;
  end loop;
  update public.sales_order_items set stock_qty=null, stock_sku_id=null where channel='ebay' and order_no=p_order;
  update public.sales_orders set exported_at=null, exported_by=null, ship_via=null where channel='ebay' and order_no=p_order;
  return n;
end $f$;
revoke all on function public.ebay_ship_done(text[],text), public.ebay_ship_undo(text) from public, anon;
grant execute on function public.ebay_ship_done(text[],text), public.ebay_ship_undo(text) to authenticated;

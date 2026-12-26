-- 쇼피파이 주문 (2026-12-26). 이베이와 같은 출고 처리를 쇼피파이에도 씀. 고객 정보는 저장하지 않음
create or replace function public.overseas_ship_done(p_channel text, p_orders text[], p_via text) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0; miss int:=0; cnt int; label text;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  if p_channel is null or p_channel not in ('ebay','shopify') then raise exception '판매처가 올바르지 않습니다'; end if;
  if p_via is null or p_via not in ('kpacket','rincos') then raise exception '물류가 올바르지 않습니다'; end if;
  if coalesce(cardinality(p_orders),0) not between 1 and 200 then raise exception '주문을 골라 주세요'; end if;
  label := case p_channel when 'ebay' then '이베이 ' else '쇼피파이 ' end;
  perform 1 from public.sales_orders where channel=p_channel and order_no=any(p_orders) order by order_no for update;
  get diagnostics cnt = row_count;
  if cnt <> (select count(distinct x) from unnest(p_orders) x) then raise exception '찾을 수 없는 주문이 들어 있습니다'; end if;
  -- 이베이는 주문 단위로 취소되지만, 쇼피파이는 일부 상품만 환불될 수 있음. 보낼 상품이 하나도 없는 주문만 막음
  if exists(select 1 from unnest(p_orders) x where not exists(select 1 from public.sales_order_items i where i.channel=p_channel and i.order_no=x and i.status_code in ('N20','N40')))
    then raise exception '취소했거나 입금 전인 주문이 들어 있습니다. 새로 가져온 뒤 다시 해 주세요'; end if;
  for r in select i.item_no,i.order_no,i.sku_id,i.qty,m.track_stock,
      (m.kind='set' and not exists(select 1 from public.sku_components c where c.parent_id=i.sku_id)) as empty_set
    from public.sales_order_items i left join public.skus s on s.id=i.sku_id left join public.sku_masters m on m.id=s.master_id
    where i.channel=p_channel and i.order_no=any(p_orders) and i.status_code in ('N20','N40') and i.stock_qty is null and i.qty>0 order by i.item_no loop
    if r.sku_id is null or r.empty_set then miss:=miss+1; continue; end if;
    if r.track_stock then
      insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.sku_id,'out','domestic',-r.qty,label||r.order_no||case p_via when 'rincos' then ' 린코스' else ' K-Packet' end,auth.uid());
      update public.sales_order_items set stock_qty=r.qty, stock_sku_id=r.sku_id where channel=p_channel and item_no=r.item_no; n:=n+1;
    end if;
  end loop;
  update public.sales_orders set exported_at=now(), exported_by=auth.uid(), ship_via=p_via where channel=p_channel and order_no=any(p_orders);
  return jsonb_build_object('out',n,'no_sku',miss);
end $f$;
create or replace function public.overseas_ship_undo(p_channel text, p_order text) returns integer language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  if p_channel is null or p_channel not in ('ebay','shopify') then raise exception '판매처가 올바르지 않습니다'; end if;
  perform 1 from public.sales_orders where channel=p_channel and order_no=p_order and exported_at is not null for update;
  if not found then raise exception '출고 처리한 주문이 아닙니다'; end if;
  for r in select item_no,stock_sku_id,stock_qty from public.sales_order_items where channel=p_channel and order_no=p_order and stock_qty is not null order by item_no loop
    if r.stock_sku_id is not null then insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.stock_sku_id,'in','domestic',r.stock_qty,case p_channel when 'ebay' then '이베이 ' else '쇼피파이 ' end||p_order||' 출고 되돌림',auth.uid()); n:=n+1; end if;
  end loop;
  update public.sales_order_items set stock_qty=null, stock_sku_id=null where channel=p_channel and order_no=p_order;
  update public.sales_orders set exported_at=null, exported_by=null, ship_via=null where channel=p_channel and order_no=p_order;
  return n;
end $f$;
revoke all on function public.overseas_ship_done(text,text[],text), public.overseas_ship_undo(text,text) from public, anon;
grant execute on function public.overseas_ship_done(text,text[],text), public.overseas_ship_undo(text,text) to authenticated;

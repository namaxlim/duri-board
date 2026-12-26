-- 국내 출고 (2026-12-26). CJ 엑셀을 내려받는 순간 본사 재고에서 뺌 (대표 결정). 재고가 마이너스가 되어도 막지 않음
-- cj_done: Edge Function cj-export만 부름. 엑셀에 실제로 들어간 상품 줄만 빼고, 만든 때를 함께 기록. 다시 뽑아도 한 번만 빠짐
create or replace function public.cj_done(p_orders jsonb, p_user uuid) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare o jsonb; r record; n int:=0; miss int:=0; label text;
begin
  for o in select x from jsonb_array_elements(p_orders) x order by x->>'channel', x->>'order_no' loop
    if o->>'channel' not in ('cafe24','smartstore') then raise exception '국내 주문만 처리합니다'; end if;
    label := case o->>'channel' when 'cafe24' then '카페24 ' else '스마트스토어 ' end;
    perform 1 from public.sales_orders where channel=o->>'channel' and order_no=o->>'order_no' for update;
    if not found then raise exception '주문을 찾을 수 없습니다: %', o->>'order_no'; end if;
    for r in select i.item_no,i.sku_id,(l->>'qty')::int as qty,m.track_stock,
        (m.kind='set' and not exists(select 1 from public.sku_components c where c.parent_id=i.sku_id)) as empty_set
      from jsonb_array_elements(o->'items') l
      join public.sales_order_items i on i.channel=o->>'channel' and i.order_no=o->>'order_no' and i.item_no=l->>'no'
      left join public.skus s on s.id=i.sku_id left join public.sku_masters m on m.id=s.master_id
      where i.stock_qty is null and (l->>'qty')::int>0 order by i.item_no loop
      if r.sku_id is null or r.empty_set then miss:=miss+1; continue; end if;
      if r.track_stock then
        insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.sku_id,'out','domestic',-r.qty,label||(o->>'order_no'),p_user);
        update public.sales_order_items set stock_qty=r.qty, stock_sku_id=r.sku_id where channel=o->>'channel' and item_no=r.item_no; n:=n+1;
      end if;
    end loop;
    update public.sales_orders set exported_at=now(), exported_by=p_user, bundle_no=o->>'bundle' where channel=o->>'channel' and order_no=o->>'order_no';
  end loop;
  return jsonb_build_object('out',n,'no_sku',miss);
end $f$;
revoke all on function public.cj_done(jsonb,uuid) from public, anon, authenticated;
grant execute on function public.cj_done(jsonb,uuid) to service_role;

-- 되돌리기. p_claims=true면 취소·교환·반품된 상품 줄만 재고에 다시 넣고 나머지는 그대로 둠. false면 주문 전체를 되돌려 보낼 주문으로
create or replace function public.cj_undo(p_channel text, p_order text, p_claims boolean) returns integer language plpgsql security definer set search_path to '' as $f$
declare r record; n int:=0;
begin
  if not public.can_export_orders() then raise exception '고객 정보를 볼 수 있는 사람만 쓸 수 있습니다'; end if;
  if p_channel is null or p_channel not in ('cafe24','smartstore') or p_claims is null then raise exception '국내 주문만 처리합니다'; end if;
  perform 1 from public.sales_orders where channel=p_channel and order_no=p_order and exported_at is not null for update;
  if not found then raise exception '출고 처리한 주문이 아닙니다'; end if;
  for r in select item_no,stock_sku_id,stock_qty from public.sales_order_items where channel=p_channel and order_no=p_order and stock_qty is not null and (not p_claims or status_code ~ '^[CRE]') order by item_no loop
    if r.stock_sku_id is not null then insert into public.stock_movements(sku_id,kind,location,qty,memo,created_by) values(r.stock_sku_id,'in','domestic',r.stock_qty,case p_channel when 'cafe24' then '카페24 ' else '스마트스토어 ' end||p_order||' 출고 되돌림',auth.uid()); n:=n+1; end if;
    update public.sales_order_items set stock_qty=null, stock_sku_id=null where channel=p_channel and item_no=r.item_no;
  end loop;
  if not p_claims then update public.sales_orders set exported_at=null, exported_by=null, bundle_no=null where channel=p_channel and order_no=p_order; end if;
  return n;
end $f$;
revoke all on function public.cj_undo(text,text,boolean) from public, anon;
grant execute on function public.cj_undo(text,text,boolean) to authenticated;

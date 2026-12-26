-- 쇼피파이 주문 저장 (2026-12-26). 앱에 주문 권한이 없는 동안 Claude 예약 작업이 하루 두 번 부름. 받는 분 정보는 받지도 저장하지도 않음
-- p: 쇼피파이 GraphQL orders.nodes 배열 그대로
create or replace function public.shopify_orders_save(p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare o jsonb; l jsonb; no text; fs text; paid boolean; sid bigint; nm text; code text; txt text; q int; unit numeric; net numeric; tot numeric; cnt int; ids bigint[]; norders int:=0; nitems int:=0; linked int:=0; ready text[]:='{}'; t0 timestamptz:=clock_timestamp();
begin
  if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p)>300 then raise exception '형식이 맞지 않습니다'; end if;
  for o in select x from jsonb_array_elements(p) x loop
    no:=o->>'name'; fs:=o->>'displayFinancialStatus';
    if coalesce(no,'') !~ '^#\d{3,8}$' or fs is null or o->>'createdAt' is null then raise exception '주문 형식이 맞지 않습니다: %',no; end if;
    if (o#>>'{lineItems,pageInfo,hasNextPage}')='true' then raise exception '상품이 100줄을 넘습니다: %',no; end if;
    -- 옮겨 적다 빠지거나 틀린 것을 막기 위해 상품 합계와 주문 소계를 맞춰 봄
    select coalesce(sum((x#>>'{discountedUnitPriceAfterAllDiscountsSet,shopMoney,amount}')::numeric*(x->>'quantity')::int),0),count(*) into tot,cnt from jsonb_array_elements(o#>'{lineItems,nodes}') x;
    if cnt=0 or abs(tot-(o#>>'{subtotalPriceSet,shopMoney,amount}')::numeric)>0.05+0.05*cnt then raise exception '상품 합계가 주문 소계와 다릅니다: % (% / %)',no,tot,o#>>'{subtotalPriceSet,shopMoney,amount}'; end if;
    paid:=fs not in ('PENDING','EXPIRED','AUTHORIZED','VOIDED');
    insert into public.sales_orders as t(channel,order_no,ordered_at,paid_at,paid,place,item_amount,shipping_fee,payment_amount,currency,country,synced_at)
      values('shopify',no,(o->>'createdAt')::timestamptz,case when paid then (o->>'processedAt')::timestamptz end,paid,o#>>'{shippingLine,title}',(o#>>'{subtotalPriceSet,shopMoney,amount}')::numeric,(o#>>'{totalShippingPriceSet,shopMoney,amount}')::numeric,(o#>>'{totalPriceSet,shopMoney,amount}')::numeric,coalesce(o->>'currencyCode','USD'),o#>>'{shippingAddress,countryCodeV2}',t0)
      on conflict(channel,order_no) do update set paid_at=excluded.paid_at,paid=excluded.paid,place=excluded.place,item_amount=excluded.item_amount,shipping_fee=excluded.shipping_fee,payment_amount=excluded.payment_amount,country=coalesce(excluded.country,t.country),synced_at=t0;
    norders:=norders+1;
    for l in select x from jsonb_array_elements(o#>'{lineItems,nodes}') x loop
      if coalesce(l->>'id','') !~ '^gid://shopify/LineItem/\d+$' then raise exception '상품 줄이 맞지 않습니다: %',no; end if;
      q:=(l->>'currentQuantity')::int;
      if o->>'cancelledAt' is not null or fs='VOIDED' then code:='C40'; txt:='취소완료';
      elsif fs='REFUNDED' or q=0 then code:='R40'; txt:='환불완료';
      elsif not paid then code:='N00'; txt:='입금전';
      elsif (l->>'unfulfilledQuantity')::int>0 and coalesce(l->>'requiresShipping','true')<>'false' then code:='N20'; txt:='배송준비중';
      else code:='N40'; txt:='발송완료'; end if;
      if q=0 then q:=(l->>'quantity')::int; end if;
      -- SKU: 상품번호와 쇼피파이 SKU가 연결 표에 있으면 그 SKU, 없으면 우리 SKU와 똑같을 때만
      select array_agg(distinct x.sku_id) into ids from (select sku_id,channel,channel_code,channel_sku from public.sku_channels union all select sku_id,channel,channel_code,channel_sku from public.sku_channel_links) x
        where x.channel='shopify' and x.channel_sku=l->>'sku' and x.channel_code=split_part(l#>>'{product,id}','/',5);
      sid:=case when cardinality(ids)=1 then ids[1] end;
      if sid is null then select id into sid from public.skus where sku=l->>'sku'; end if;
      nm:=nullif(l->>'sku',''); if sid is not null then select sku into nm from public.skus where id=sid; linked:=linked+1; end if;
      unit:=(l#>>'{originalUnitPriceSet,shopMoney,amount}')::numeric; net:=(l#>>'{discountedUnitPriceAfterAllDiscountsSet,shopMoney,amount}')::numeric;
      insert into public.sales_order_items as t(channel,item_no,order_no,product_no,product_name,option_name,sku_text,sku_id,qty,claim_qty,unit_price,discount,status_code,status_text,synced_at)
        values('shopify',split_part(l->>'id','/',5),no,split_part(l#>>'{product,id}','/',5),l->>'title',nullif(l->>'variantTitle',''),nm,sid,q,0,unit,round((unit-net)*q,2),code,txt,t0)
        on conflict(channel,item_no) do update set product_no=excluded.product_no,product_name=excluded.product_name,option_name=excluded.option_name,sku_text=excluded.sku_text,sku_id=excluded.sku_id,qty=excluded.qty,unit_price=excluded.unit_price,discount=excluded.discount,status_code=excluded.status_code,status_text=excluded.status_text,synced_at=t0;
      nitems:=nitems+1; if code='N20' and not no=any(ready) then ready:=ready||no; end if;
    end loop;
  end loop;
  insert into public.channel_sync_runs(channel,started_at,finished_at,ok,item_count) values('shopify_orders',t0,clock_timestamp(),true,norders);
  return jsonb_build_object('orders',norders,'items',nitems,'linked',linked,'ready',to_jsonb(ready));
end $f$;
revoke all on function public.shopify_orders_save(jsonb) from public, anon, authenticated;
grant execute on function public.shopify_orders_save(jsonb) to service_role;

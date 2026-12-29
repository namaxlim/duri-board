-- 쇼피파이 SKU 칸을 우리 SKU로 바꾼 뒤(2026-12-29), 옛 SKU로 들어온 주문도 연결되게 함. 적용 완료
-- 바꾸는 도구는 Edge Function shopify-sku, 실행은 private.shop_sku_call('{"action":"run"}')
create or replace function private.sales_item_sku() returns trigger language plpgsql security definer set search_path to '' as $function$
declare ids bigint[]; txt text; r record;
begin
  if new.channel='smartstore' and new.sku_id is null then
    txt := coalesce(nullif(new.option_name,''), new.product_name, '');
    select array_agg(distinct x.id) into ids
      from (select unnest(array[t, replace(t,'/','-')]) t from regexp_split_to_table(txt, '[\s(),:\[\]]+') t where length(t)>=4) k
      join (select id,sku from public.skus union all select sku_id,old_sku from public.sku_renames) x on x.sku = k.t;
    if cardinality(ids)=1 then new.sku_id := ids[1]; select sku into new.sku_text from public.skus where id=ids[1]; end if;
  -- 카페24 품목코드가 우리 SKU와 다르면 연결 기록(channel_sku_plan)에서 찾음. 예: EIM1625-A-G -> EIM1625-A-110-G
  elsif new.channel='cafe24' and new.sku_id is null and new.variant_code is not null then
    select s.id, s.sku into r from public.channel_sku_plan p join public.skus s on s.sku=p.sku where p.channel='cafe24' and p.item_id=new.variant_code limit 1;
    if found then new.sku_id := r.id; new.sku_text := r.sku; end if;
  -- 쇼피파이는 2026-12-29에 SKU 칸을 우리 SKU로 바꿈. 그 전에 들어온 주문은 옛 SKU로 오므로 바꾼 기록에서 찾음
  elsif new.channel='shopify' and new.sku_id is null and new.sku_text is not null then
    select array_agg(distinct s.id) into ids from public.channel_sku_plan p join public.skus s on s.sku=p.sku where p.channel='shopify' and p.product_id=new.product_no and p.old_code=new.sku_text;
    if cardinality(ids)=1 then new.sku_id := ids[1]; select sku into new.sku_text from public.skus where id=ids[1]; end if;
  end if;
  -- 2026-12-29에 바꾼 번호: 옛 번호로 들어온 주문 (이베이는 상품마다 옛 값을 따로 기억하므로 sync-ebay-orders에서 찾음)
  if new.channel<>'ebay' and new.sku_id is null and new.sku_text is not null then
    select s.id, s.sku into r from public.sku_renames n join public.skus s on s.id=n.sku_id where n.old_sku=new.sku_text and not exists(select 1 from public.skus z where z.sku=new.sku_text);
    if found then new.sku_id := r.id; new.sku_text := r.sku; end if;
  end if;
  return new;
end $function$;

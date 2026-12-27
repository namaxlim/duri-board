-- 카페24 주문: 품목코드가 우리 SKU와 다르면 연결 기록(channel_sku_plan)에서 찾음 (2026-12-27)
-- 예: EIM1625-A-G(카페24) -> EIM1625-A-110-G(우리 SKU). 스마트스토어 부분은 전과 같음
create or replace function private.sales_item_sku() returns trigger language plpgsql security definer set search_path to '' as $function$
declare ids bigint[]; txt text; r record;
begin
  if new.channel='smartstore' and new.sku_id is null then
    txt := coalesce(nullif(new.option_name,''), new.product_name, '');
    select array_agg(distinct s.id) into ids
      from (select unnest(array[t, replace(t,'/','-')]) t from regexp_split_to_table(txt, '[\s(),:\[\]]+') t where length(t)>=4) x
      join public.skus s on s.sku = x.t;
    if cardinality(ids)=1 then new.sku_id := ids[1]; select sku into new.sku_text from public.skus where id=ids[1]; end if;
  elsif new.channel='cafe24' and new.sku_id is null and new.variant_code is not null then
    select s.id, s.sku into r from public.channel_sku_plan p join public.skus s on s.sku=p.sku where p.channel='cafe24' and p.item_id=new.variant_code limit 1;
    if found then new.sku_id := r.id; new.sku_text := r.sku; end if;
  end if;
  return new;
end $function$;

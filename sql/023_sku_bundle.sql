-- SKU 화면용 묶음 읽기: 1만 개를 1,000개씩 나눠 받으면 재고·원가를 매번 다시 계산하므로 한 번에 받는다.
-- 권한(RLS)은 부른 사람 그대로. 값이 없는 칸은 빼고 보내 양을 줄인다.
create or replace function public.sku_bundle(part text) returns json
language plpgsql stable security invoker set search_path = public set jit = off as $$
declare r json;
begin
  if part='skus' then select json_agg(json_strip_nulls(row_to_json(x)) order by x.sku) into r from skus x;
  elsif part='channels' then select json_agg(json_strip_nulls(row_to_json(x))) into r from (select sku_id,channel,channel_code,channel_sku,price,currency,url from sku_channels order by id) x;
  elsif part='links' then select json_agg(row_to_json(x) order by x.id) into r from sku_channel_links x;
  elsif part='stock' then select json_agg(row_to_json(x)) into r from sku_stock x;
  elsif part='margin' then with v as materialized (select * from sku_margin) select json_agg(json_strip_nulls(row_to_json(v))) into r from v;
  else raise exception 'unknown part'; end if;
  return coalesce(r,'[]'::json);
end $$;
revoke all on function public.sku_bundle(text) from public, anon;
grant execute on function public.sku_bundle(text) to authenticated;

-- 재고 안 셈: BOM에는 적지만 재고를 세지 않는 부품 (예: EC-ABR)
alter table public.sku_masters add column if not exists track_stock boolean not null default true;
-- private.expand_bom_movement(): track_stock=false 부품은 세트 출고·조립 때 재고를 움직이지 않음
-- public.sku_stock: 세트 안의 세트까지 풀어 계산하고 track_stock=false 부품은 뺌

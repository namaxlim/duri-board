-- 단독판매 안 함 표시 (낱개로 팔지 않고 세트·제작품에만 쓰는 MASTER)
alter table public.sku_masters add column if not exists sold_alone boolean not null default true;

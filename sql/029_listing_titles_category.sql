-- 전 품목 제목안: 품목(category)으로 걸러 보고, 확인이 필요한 것(flag)을 표시
alter table public.listing_titles add column if not exists category text, add column if not exists flag boolean not null default false;

-- 쇼피파이 제목을 바꾸기 전 원본(제목·검색용 제목·설명·주소·상태). 서버만 씀
create table if not exists public.shopify_title_backup(no bigint primary key, doc jsonb not null, at timestamptz not null default now());
alter table public.shopify_title_backup enable row level security;
revoke all on public.shopify_title_backup from anon,authenticated;

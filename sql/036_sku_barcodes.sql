-- 코리안넷에 등록된 표준바코드(EAN-13) 전체 (2026-12-27). main만 skus.barcode에 넣음. 자료는 코리안넷 엑셀에서 한 번 넣었고 저장소에는 두지 않음
create table if not exists public.sku_barcodes (
  barcode text primary key check (barcode ~ '^[0-9]{13}$'),
  model text, sku_id bigint references public.skus(id) on delete set null,
  state text not null default 'none' check (state in ('main','ask','none')),
  note text, created_at timestamptz not null default now()
);
comment on table public.sku_barcodes is '코리안넷에 등록된 표준바코드(EAN-13) 전체. main=이 바코드를 skus.barcode에 씀, ask=대표 확인 필요, none=우리 SKU에 없음. model은 코리안넷 모델명 그대로';
create index if not exists sku_barcodes_sku on public.sku_barcodes(sku_id);
alter table public.sku_barcodes enable row level security;
create policy sb_select on public.sku_barcodes for select to authenticated using ((select private.is_member()));
revoke all on public.sku_barcodes from anon;
revoke insert, update, delete, truncate on public.sku_barcodes from authenticated;
create unique index if not exists skus_barcode_key on public.skus(barcode) where barcode is not null;

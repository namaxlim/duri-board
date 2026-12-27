-- 판매실적리포트 (2026-12-27): 과거 판매 기록과 리포트용 자료. 화면은 판매 > 판매실적리포트
-- 과거 기록(2024-12 ~ 2026-11). 실제 판매된 상품줄만 저장(취소, 환불, 반품, 미결제 제외). 고객 정보는 저장하지 않음
create table if not exists public.sales_history (
  channel text not null, item_no text not null, order_no text not null, sold_on date not null,
  product_no text, variant_code text, product_name text, option_name text, code text,
  sku_id bigint references public.skus(id) on delete set null, matched_by text,
  qty integer not null, amount numeric not null default 0, currency text not null default 'KRW',
  primary key (channel, item_no)
);
comment on table public.sales_history is '과거 판매 기록 2024-12 ~ 2026-11 (판매실적리포트용). amount는 그 줄의 할인 후 합계, 배송비 제외. godo는 카페24로 옮기기 전 고도몰';
create index if not exists sales_history_sold_on on public.sales_history (sold_on);
create index if not exists sales_history_sku on public.sales_history (sku_id);
alter table public.sales_history enable row level security;
drop policy if exists sh_select on public.sales_history;
create policy sh_select on public.sales_history for select to authenticated using ((select private.is_member()));
revoke insert, update, delete, truncate on public.sales_history from anon, authenticated;
revoke all on public.sales_history from anon;

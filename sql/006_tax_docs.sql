-- 세금 대조 화면(tax.html)의 자료. 관리자만 읽고 쓸 수 있음.
create table public.tax_docs (
  id text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
comment on table public.tax_docs is '세금 대조 자료 (홈택스 엑셀, 월별 매출·매입, 계산 입력값). 관리자 전용';
alter table public.tax_docs enable row level security;
revoke all on public.tax_docs from anon;
grant select, insert, update, delete on public.tax_docs to authenticated;
create policy tax_docs_admin on public.tax_docs for all to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));

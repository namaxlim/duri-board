-- 해외 판매 주문 (2026-12-25). 받는 분 이름·전화번호·주소는 넣지 않는다. 나라 코드만 넣는다
alter table public.sales_orders add column currency text not null default 'KRW', add column country text;
comment on column public.sales_orders.currency is '금액 통화. 원화가 아니면 원화 합계에 섞지 않음';
-- 주문마다 손으로 적는 포장·통관 정보
create table public.sales_customs (
  channel text not null, order_no text not null,
  svc text, mail text, item_name text, content text,
  qty integer check (qty > 0), value numeric check (value >= 0), currency text not null default 'USD',
  gross_g numeric check (gross_g > 0), net_g numeric check (net_g > 0),
  origin text, hs_code text,
  len_cm numeric check (len_cm > 0), wid_cm numeric check (wid_cm > 0), hei_cm numeric check (hei_cm > 0),
  updated_at timestamptz not null default now(), updated_by uuid default auth.uid(),
  primary key (channel, order_no),
  foreign key (channel, order_no) references public.sales_orders(channel, order_no) on delete cascade
);
alter table public.sales_customs enable row level security;
create policy sc_select on public.sales_customs for select to authenticated using ((select private.is_member()));
create policy sc_insert on public.sales_customs for insert to authenticated with check ((select private.is_member()));
create policy sc_update on public.sales_customs for update to authenticated using ((select private.is_member())) with check ((select private.is_member()));
revoke all on public.sales_customs from anon, authenticated;
grant select, insert, update on public.sales_customs to authenticated;
grant all on public.sales_customs to service_role;
create or replace function private.sales_customs_stamp() returns trigger language plpgsql set search_path to '' as $f$
begin new.updated_at := now(); new.updated_by := auth.uid(); return new; end $f$;
create trigger sales_customs_stamp before insert or update on public.sales_customs for each row execute function private.sales_customs_stamp();

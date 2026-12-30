-- 우체국 K-Packet API 접수 기록 (2026-12-30). 받는 분 정보는 저장하지 않음. 쓰기는 서버 함수 epost-send만 함
create table public.epost_shipments (
  id bigint generated always as identity primary key,
  channel text not null, order_no text not null,
  epost_no text not null unique,                 -- 우체국에 보낸 업체측 주문번호
  status text not null check (status in ('sending','unknown','sent','failed','cancelled')),
  regino text, reqno text, receiveseq text, price_krw numeric, country text, error text,
  created_at timestamptz not null default now(), created_by uuid, updated_at timestamptz not null default now(),
  foreign key (channel, order_no) references public.sales_orders(channel, order_no)
);
-- 한 주문은 한 번만 접수됨. 취소했거나 실패한 뒤에만 다시 보낼 수 있음
create unique index epost_shipments_one on public.epost_shipments(channel, order_no) where status in ('sending','unknown','sent');
create index epost_shipments_by on public.epost_shipments(created_by);
alter table public.epost_shipments enable row level security;
revoke all on public.epost_shipments from anon, authenticated;
grant select on public.epost_shipments to authenticated;
create policy ep_select on public.epost_shipments for select to authenticated using ((select private.is_member()));

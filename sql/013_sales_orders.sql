-- 판매 주문 (2026-12-25). 고객 이름·전화번호·주소는 넣지 않는다.
create table public.sales_orders (
  channel text not null, order_no text not null,
  ordered_at timestamptz, paid_at timestamptz, paid boolean, place text,
  item_amount numeric, shipping_fee numeric, payment_amount numeric,
  synced_at timestamptz not null default now(),
  exported_at timestamptz, exported_by uuid, bundle_no text,
  primary key (channel, order_no)
);
create table public.sales_order_items (
  channel text not null, item_no text not null, order_no text not null,
  product_no text, variant_code text, product_name text, option_name text,
  sku_text text, sku_id bigint references public.skus(id) on delete set null,
  qty integer not null default 0, claim_qty integer not null default 0,
  unit_price numeric, discount numeric,
  status_code text, status_text text, tracking_no text, shipped_at timestamptz,
  synced_at timestamptz not null default now(),
  primary key (channel, item_no),
  foreign key (channel, order_no) references public.sales_orders(channel, order_no) on delete cascade
);
create index on public.sales_order_items (channel, order_no);
create index on public.sales_order_items (sku_id);
create index on public.sales_order_items (status_code);
create index on public.sales_orders (ordered_at desc);
alter table public.sales_orders enable row level security;
alter table public.sales_order_items enable row level security;
create policy so_select on public.sales_orders for select to authenticated using ((select private.is_member()));
create policy soi_select on public.sales_order_items for select to authenticated using ((select private.is_member()));
revoke all on public.sales_orders, public.sales_order_items from anon, authenticated;
grant select on public.sales_orders, public.sales_order_items to authenticated;
grant all on public.sales_orders, public.sales_order_items to service_role;
-- 고객 정보가 든 엑셀을 만들 수 있는 사람은 private.customer_viewers에만 있음 (화면에서 바꿀 수 없음)
create table private.customer_viewers (user_id uuid primary key, note text);
create or replace function public.is_customer_viewer(u uuid) returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from private.customer_viewers v join public.members m on m.user_id=v.user_id where v.user_id=u and m.approved)
$f$;
revoke all on function public.is_customer_viewer(uuid) from public, anon, authenticated;
grant execute on function public.is_customer_viewer(uuid) to service_role;
create or replace function public.can_export_orders() returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from private.customer_viewers v join public.members m on m.user_id=v.user_id where v.user_id=(select auth.uid()) and m.approved)
$f$;
revoke all on function public.can_export_orders() from public, anon;
grant execute on function public.can_export_orders() to authenticated;

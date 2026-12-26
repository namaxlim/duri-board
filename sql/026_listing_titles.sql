-- 상품 제목(#titles): 판매처별 새 제목안. 관리자가 고치고 승인하며, 승인한 것만 판매처에 반영(done). old_title은 바꾸기 전 제목
create table public.listing_titles(
  channel text not null check (channel in ('ebay','shopify')), product_id text not null, master text not null,
  old_title text not null, new_title text not null, state text not null default 'draft' check (state in ('draft','approved','hold','done')), note text,
  done_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now(), updated_by uuid references public.members(user_id) on delete set null,
  primary key(channel,product_id), check (length(new_title) between 1 and case channel when 'ebay' then 80 else 70 end));
alter table public.listing_titles enable row level security;
revoke all on public.listing_titles from anon,authenticated;
grant select on public.listing_titles to authenticated;
grant update(new_title,state,updated_at,updated_by) on public.listing_titles to authenticated;
create policy lt_select on public.listing_titles for select to authenticated using ((select private.is_member()));
create policy lt_update on public.listing_titles for update to authenticated using ((select private.is_admin()) and state<>'done') with check ((select private.is_admin()) and state<>'done');

-- 채널 SEO 관리(#seo-spec) 상품 속성: 이베이 Item specifics 제안. 관리자가 고치고 승인하며, 승인한 것만 이베이에 반영(done). old_specs는 바꾸기 전 값 전체
create table public.listing_specifics(
  product_id text primary key, master text not null, old_specs jsonb not null, new_specs jsonb not null check (jsonb_typeof(new_specs)='object'),
  fixed text[] not null default '{}', note text, state text not null default 'draft' check (state in ('draft','approved','hold','done')),
  done_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now(), updated_by uuid references public.members(user_id) on delete set null);
comment on column public.listing_specifics.fixed is '옵션 이름으로 이미 쓰고 있어 속성에 넣을 수 없는 이름';
alter table public.listing_specifics enable row level security;
revoke all on public.listing_specifics from anon,authenticated;
grant select on public.listing_specifics to authenticated;
grant update(new_specs,state,updated_at,updated_by) on public.listing_specifics to authenticated;
create policy lsp_select on public.listing_specifics for select to authenticated using ((select private.is_member()));
create policy lsp_update on public.listing_specifics for update to authenticated using ((select private.is_admin()) and state<>'done') with check ((select private.is_admin()) and state<>'done');

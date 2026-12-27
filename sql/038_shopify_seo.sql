-- 쇼피파이 검색용 설명 (#seo-desc, 2026-12-27). Edge Function shopify-seo가 매일 판매 중인 상품을 읽어 지금 설명과 문제를 적고, 처음 보는 상품은 새 설명 초안을 만듦. 쇼피파이는 읽기만 함
-- cur_desc = 지금 쇼피파이에 있는 글, old_desc = 처음 읽었을 때의 글(되돌리기용), new_desc = 새 글, auto = 규칙이 만든 글(사람이 고치면 false가 되어 다시 만들지 않음), src = 초안을 만든 자료의 해시
create table public.shopify_seo(
  product_id text primary key, title text not null, model text, category text, image_url text, cur_desc text not null default '', old_desc text not null default '',
  new_desc text not null check (length(new_desc) between 1 and 200), issues text[] not null default '{}', state text not null default 'draft' check (state in ('draft','approved','hold','done')),
  auto boolean not null default true, src text, alt_none integer not null default 0, alt_count integer not null default 0, note text,
  shop_created_at timestamptz, created_at timestamptz not null default now(), seen_at timestamptz not null default now(), done_at timestamptz,
  updated_at timestamptz, updated_by uuid references public.members(user_id) on delete set null);
alter table public.shopify_seo enable row level security;
revoke all on public.shopify_seo from anon,authenticated;
grant select on public.shopify_seo to authenticated;
grant update(new_desc,state,auto,updated_at,updated_by) on public.shopify_seo to authenticated;
create policy ss_select on public.shopify_seo for select to authenticated using ((select private.is_member()));
create policy ss_update on public.shopify_seo for update to authenticated using ((select private.is_admin()) and state<>'done') with check ((select private.is_admin()) and state<>'done');
-- 초안을 만들 때 쓰는 SKU 자료 (서버만)
create or replace function public.shopify_seo_src() returns json language sql stable security definer set search_path to '' as $$
with e as materialized (select distinct product_id, sku_id from public.listing_sku where channel='shopify')
select json_build_object('p',(select json_object_agg(product_id,s) from (select e.product_id, json_agg(json_build_object('id',s.inner_dia_mm,'color',s.color,'attrs',s.attrs,'m',m.code) order by s.sku) s from e join public.skus s on s.id=e.sku_id join public.sku_masters m on m.id=s.master_id group by 1) x),
 'm',(select json_object_agg(m.code,json_build_object('code',m.code,'category',m.category,'kind',m.kind,'attrs',m.attrs)) from public.sku_masters m where m.id in (select s.master_id from e join public.skus s on s.id=e.sku_id)))
$$;
-- 매일 읽은 값으로 고침. 화면에서 그사이 승인하거나 고친 글은 건드리지 않음 (서버만)
create or replace function public.shopify_seo_refresh(rows jsonb) returns integer language sql security definer set search_path to '' as $$
with r as (select * from jsonb_to_recordset(rows) as x(product_id text,title text,model text,category text,image_url text,cur_desc text,new_desc text,issues jsonb,state text,done_at timestamptz,src text,alt_none int,alt_count int,shop_created_at timestamptz,seen_at timestamptz)),
u as (update public.shopify_seo t set title=r.title, model=r.model, category=r.category, image_url=r.image_url, cur_desc=r.cur_desc, issues=coalesce((select array_agg(v) from jsonb_array_elements_text(r.issues) v),'{}'), alt_none=r.alt_none, alt_count=r.alt_count, shop_created_at=r.shop_created_at, seen_at=r.seen_at,
  new_desc=case when t.auto and t.state='draft' then r.new_desc else t.new_desc end, src=case when t.auto and t.state='draft' then r.src else t.src end,
  state=case when t.state='approved' and r.state='done' then 'done' else t.state end, done_at=case when t.state='approved' and r.state='done' then r.done_at else t.done_at end
  from r where t.product_id=r.product_id returning 1) select count(*)::int from u
$$;
revoke all on function public.shopify_seo_src(), public.shopify_seo_refresh(jsonb) from public, anon, authenticated;
grant execute on function public.shopify_seo_src(), public.shopify_seo_refresh(jsonb) to service_role;
-- 매일 아침 7시 12분 (재고를 읽은 뒤)
select cron.schedule('shopify-seo','12 22 * * *',$c$select private.run_channel_sync('shopify-seo')$c$);

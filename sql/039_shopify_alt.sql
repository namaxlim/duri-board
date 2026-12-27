-- 쇼피파이 사진 설명(alt) (#seo-alt, 2026-12-27). Edge Function shopify-seo가 매일 글이 비어 있는 사진을 찾아 넣음. 쇼피파이는 읽기만 함
-- 한 사진을 여러 상품이 함께 쓰면 한 줄(product_ids). new_alt가 비어 있으면 아직 글을 쓰지 않은 새 사진
create table public.shopify_alt(
  media_id text primary key, product_ids text[] not null default '{}', title text not null, model text, category text, image_url text, cur_alt text not null default '',
  new_alt text not null default '' check (length(new_alt)<=200), state text not null default 'draft' check (state in ('draft','approved','hold','done')),
  created_at timestamptz not null default now(), seen_at timestamptz not null default now(), done_at timestamptz,
  updated_at timestamptz, updated_by uuid references public.members(user_id) on delete set null, check (state<>'approved' or new_alt<>''));
alter table public.shopify_alt enable row level security;
revoke all on public.shopify_alt from anon,authenticated;
grant select on public.shopify_alt to authenticated;
grant update(new_alt,state,updated_at,updated_by) on public.shopify_alt to authenticated;
create policy sa_select on public.shopify_alt for select to authenticated using ((select private.is_member()));
create policy sa_update on public.shopify_alt for update to authenticated using ((select private.is_admin()) and state<>'done') with check ((select private.is_admin()) and state<>'done');
-- 매일 읽은 사진으로 고침 (서버만): 비어 있는 새 사진 넣기, 지금 글 갱신, 승인한 글이 들어갔으면 done, 없어진 사진 중 아직 글이 없는 것 지우기
create or replace function public.shopify_alt_refresh(rows jsonb) returns integer language plpgsql security definer set search_path to '' as $$
declare n integer;
begin
  create temp table _a on commit drop as select x.*, array(select jsonb_array_elements_text(x.pj)) pids from (select r->>'media_id' id, r->'product_ids' pj, r->>'title' title, r->>'model' model, r->>'category' category, r->>'image_url' image_url, coalesce(r->>'cur_alt','') cur_alt, (r->>'seen_at')::timestamptz seen_at from jsonb_array_elements(rows) r) x;
  update public.shopify_alt t set product_ids=a.pids, title=a.title, model=a.model, category=a.category, image_url=a.image_url, cur_alt=a.cur_alt, seen_at=a.seen_at,
    state=case when t.state='approved' and a.cur_alt=t.new_alt then 'done' else t.state end, done_at=case when t.state='approved' and a.cur_alt=t.new_alt then a.seen_at else t.done_at end
    from pg_temp._a a where a.id=t.media_id;
  insert into public.shopify_alt(media_id,product_ids,title,model,category,image_url,cur_alt,seen_at) select id,pids,title,model,category,image_url,cur_alt,seen_at from pg_temp._a a where cur_alt='' on conflict do nothing;
  get diagnostics n = row_count;
  delete from public.shopify_alt t where t.state='draft' and t.new_alt='' and not exists(select 1 from pg_temp._a a where a.id=t.media_id and a.cur_alt='');
  return n;
end $$;
revoke all on function public.shopify_alt_refresh(jsonb) from public, anon, authenticated;
grant execute on function public.shopify_alt_refresh(jsonb) to service_role;

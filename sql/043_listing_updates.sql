-- 리스팅 업데이트(#updates): 카페24에서 사진·설명을 고친 뒤, 이미 올라가 있는 판매처 상품도 요청 → 초안 → 검토 → 승인으로 맞추는 자리
-- 새 등록(listing_drafts)과 달리 같은 상품을 여러 번 고칠 수 있으므로 기록을 남김. 진행 중인 것은 상품마다 하나
-- 승인해도 판매처가 바로 바뀌지 않음. before에 고치기 전 내용을 남겨 되돌릴 수 있게 함
create table public.listing_updates(
  id bigint generated always as identity primary key,
  product_id text not null check (product_id ~ '^\d+$'), name text not null, image_url text,
  parts text[] not null check (cardinality(parts)>0 and parts <@ array['images','body']),   -- 고칠 것: 사진, 설명
  note text check (length(note)<=2000),                                                      -- 카페24에서 무엇을 고쳤는지
  targets jsonb not null check (jsonb_typeof(targets)='array' and jsonb_array_length(targets) between 1 and 30), -- [{k:'판매처:상품번호',ch,id,it,t,i}]
  use_keys text[] not null check (cardinality(use_keys)>0),                                  -- targets 가운데 이번에 고칠 것
  state text not null default 'requested' check (state in ('requested','review','approved','listing','done')),
  questions jsonb not null default '[]' check (jsonb_typeof(questions)='array'),             -- [{q,a}]
  memo text,                                                                                 -- 초안을 보고 남기는 말
  draft jsonb not null default '{}' check (jsonb_typeof(draft)='object'),                    -- {k:{body,images[],notes[]}}
  before jsonb not null default '{}' check (jsonb_typeof(before)='object'),                  -- {k:{body,images[]}} 고치기 전 판매처 내용
  source jsonb not null default '{}',                                                        -- 카페24 원문 {body,images[]}
  applied jsonb not null default '{}',                                                       -- {k: 고친 시각}
  requested_by uuid references public.members(user_id) on delete set null, approved_by uuid references public.members(user_id) on delete set null,
  approved_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create unique index listing_updates_open on public.listing_updates(product_id) where state<>'done';
alter table public.listing_updates enable row level security;
revoke all on public.listing_updates from anon,authenticated;
grant select,delete on public.listing_updates to authenticated;
grant insert(product_id,name,image_url,parts,note,targets,use_keys) on public.listing_updates to authenticated;
grant update(state,use_keys,questions,memo,draft) on public.listing_updates to authenticated;
create policy lu_select on public.listing_updates for select to authenticated using ((select private.is_member()));
create policy lu_insert on public.listing_updates for insert to authenticated with check ((select private.is_member()));
create policy lu_update on public.listing_updates for update to authenticated using ((select private.is_member()) and state in ('requested','review','approved')) with check ((select private.is_member()) and state in ('requested','review','approved'));
create policy lu_delete on public.listing_updates for delete to authenticated using ((select private.is_member()) and state in ('requested','review'));

create function private.listing_updates_guard() returns trigger language plpgsql set search_path='' as $$
declare k text;
begin
  if tg_op='INSERT' and auth.uid() is not null then new.state:='requested'; new.requested_by:=auth.uid(); end if;
  if exists(select 1 from jsonb_array_elements(new.targets) t where coalesce(t->>'ch','') not in ('shopify','ebay','smartstore') or coalesce(t->>'id','') !~ '^\d+$' or t->>'k' is distinct from (t->>'ch')||':'||(t->>'id'))
    or exists(select 1 from unnest(new.use_keys) u where not exists(select 1 from jsonb_array_elements(new.targets) t where t->>'k'=u)) then raise exception '고칠 판매처 상품을 확인해 주세요'; end if;
  if tg_op='INSERT' then return new; end if;
  new.updated_at:=clock_timestamp();
  if auth.uid() is not null and old.state='approved' and (new.state='approved' or (new.draft,new.use_keys,new.questions) is distinct from (old.draft,old.use_keys,old.questions)) then raise exception '승인한 초안은 승인을 취소한 뒤 고쳐 주세요'; end if;
  if new.state='approved' and old.state<>'approved' then
    if old.state<>'review' then raise exception '검토할 초안만 승인할 수 있습니다'; end if;
    if exists(select 1 from jsonb_array_elements(new.questions) q where coalesce(btrim(q->>'a'),'')='') then raise exception '답하지 않은 질문이 있습니다'; end if;
    foreach k in array new.use_keys loop
      if new.before->k is null then raise exception '% 고치기 전 내용이 없습니다',k; end if;
      if 'body'=any(new.parts) and coalesce(btrim(new.draft->k->>'body'),'')='' then raise exception '% 설명이 비어 있습니다',k; end if;
      if 'images'=any(new.parts) and coalesce(jsonb_array_length(new.draft->k->'images'),0)=0 then raise exception '% 사진이 없습니다',k; end if;
    end loop;
    new.approved_by:=auth.uid(); new.approved_at:=now();
  elsif new.state in ('requested','review') then new.approved_by:=null; new.approved_at:=null; end if;
  return new;
end $$;
revoke all on function private.listing_updates_guard() from public,anon,authenticated;
create trigger listing_updates_guard before insert or update on public.listing_updates for each row execute function private.listing_updates_guard();

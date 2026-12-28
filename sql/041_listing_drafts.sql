-- 새 리스팅 초안(#drafts): 카페24 상품을 다른 판매처에 올리기 전에 요청 → 초안 → 검토 → 승인하는 자리. 상품 1개에 1줄
-- 여기서 승인해도 판매처에 바로 올라가지 않음. 승인한 것만 따로 올리고 done으로 바꿈
create table public.listing_drafts(
  product_id text primary key check (product_id ~ '^\d+$'), master text, name text not null, image_url text,
  state text not null default 'requested' check (state in ('requested','review','approved','listing','done')),
  channels text[] not null check (cardinality(channels)>0 and channels <@ array['shopify','ebay','smartstore']),
  questions jsonb not null default '[]' check (jsonb_typeof(questions)='array'),  -- [{q,a}]
  memo text,                                                                      -- 대표가 초안에 남기는 말
  draft jsonb not null default '{}' check (jsonb_typeof(draft)='object'),         -- {판매처:{title,body,images[],options[{sku,name,price,qty}],notes[]}}
  source jsonb not null default '{}',                                             -- 카페24 원문 {body}
  listed jsonb not null default '{}',                                             -- {판매처: 올린 상품번호}
  requested_by uuid references public.members(user_id) on delete set null, approved_by uuid references public.members(user_id) on delete set null,
  approved_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
alter table public.listing_drafts enable row level security;
revoke all on public.listing_drafts from anon,authenticated;
grant select,delete on public.listing_drafts to authenticated;
grant insert(product_id,master,name,image_url,channels) on public.listing_drafts to authenticated;
grant update(state,channels,questions,memo,draft) on public.listing_drafts to authenticated;
create policy ld_select on public.listing_drafts for select to authenticated using ((select private.is_member()));
create policy ld_insert on public.listing_drafts for insert to authenticated with check ((select private.is_member()));
create policy ld_update on public.listing_drafts for update to authenticated using ((select private.is_admin()) and state in ('requested','review','approved')) with check ((select private.is_admin()) and state in ('requested','review','approved'));
create policy ld_delete on public.listing_drafts for delete to authenticated using (((select private.is_admin()) and state in ('requested','review')) or ((select private.is_member()) and state='requested' and requested_by=(select auth.uid())));

create function private.listing_drafts_guard() returns trigger language plpgsql set search_path='' as $$
declare c text; lim int;
begin
  if tg_op='INSERT' then if auth.uid() is not null then new.state:='requested'; new.requested_by:=auth.uid(); end if; return new; end if;
  new.updated_at:=clock_timestamp();
  if auth.uid() is not null and old.state='approved' and (new.state='approved' or (new.draft,new.channels,new.questions) is distinct from (old.draft,old.channels,old.questions)) then raise exception '승인한 초안은 승인을 취소한 뒤 고쳐 주세요'; end if;
  if new.state='approved' and old.state<>'approved' then
    if old.state<>'review' then raise exception '검토할 초안만 승인할 수 있습니다'; end if;
    if exists(select 1 from jsonb_array_elements(new.questions) q where coalesce(btrim(q->>'a'),'')='') then raise exception '답하지 않은 질문이 있습니다'; end if;
    foreach c in array new.channels loop
      lim:=(case c when 'ebay' then 80 when 'shopify' then 70 else 100 end);
      if coalesce(btrim(new.draft->c->>'title'),'')='' or coalesce(new.draft->c->>'body','')='' or coalesce(jsonb_array_length(new.draft->c->'options'),0)=0 or coalesce(jsonb_array_length(new.draft->c->'images'),0)=0 then raise exception '% 초안에 빠진 것이 있습니다',c; end if;
      if length(new.draft->c->>'title')>lim then raise exception '% 제목이 너무 깁니다',c; end if;
      if exists(select 1 from jsonb_array_elements(new.draft->c->'options') o where coalesce((o->>'price')::numeric,0)<=0 or coalesce((o->>'qty')::numeric,-1)<0) then raise exception '% 단가나 수량을 확인해 주세요',c; end if;
    end loop;
    new.approved_by:=auth.uid(); new.approved_at:=now();
  elsif new.state in ('requested','review') then new.approved_by:=null; new.approved_at:=null; end if;
  return new;
end $$;
revoke all on function private.listing_drafts_guard() from public,anon,authenticated;
create trigger listing_drafts_guard before insert or update on public.listing_drafts for each row execute function private.listing_drafts_guard();

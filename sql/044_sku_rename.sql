-- 번호 규칙 확정(2026-12-29)에 따라 SKU·MASTER 번호를 한꺼번에 바꿈. 바꾸기 전 값은 backup_20261229에 보관
create schema backup_20261229; revoke all on schema backup_20261229 from public, anon, authenticated;
do $$ declare t text; begin foreach t in array array['skus','sku_masters','channel_sku_plan','channel_product_plan','purchase_items','purchase_item_skus','code_aliases','listing_titles','listing_specifics','listing_drafts','sku_channels','sku_channel_links','sku_components','sales_order_items','channel_stock'] loop execute format('create table backup_20261229.%I as table public.%I',t,t); end loop; end $$;
create table public.sku_renames(old_sku text primary key, new_sku text not null, sku_id bigint not null references public.skus(id) on delete cascade, renamed_at timestamptz not null default now());
alter table public.sku_renames enable row level security;
create policy sku_renames_read on public.sku_renames for select to authenticated using (private.is_member());
revoke insert,update,delete on public.sku_renames from anon, authenticated;
comment on table public.sku_renames is '바꾸기 전 SKU → 지금 SKU. 옛 번호로 들어온 주문을 이 표로 잇는다';
alter table public.channel_sku_plan add column prev_code text; comment on column public.channel_sku_plan.prev_code is 'old_code보다 앞서 쓰던 값 (2026-12-29 번호 변경 전의 old_code)';
alter table public.channel_product_plan add column prev_code text;
create temp table mm on commit drop as
 select id, code old, case when category='grip' then regexp_replace(case when attrs->>'등급'='C 등급' and code ~ '^C[A-Z]\d\dF?-X' then regexp_replace(regexp_replace(code,'-X','-Y'),'(\d{3})C$','\1') when attrs->>'등급'='B 등급' and code<>'CE29-XA040' and code ~ '^C[A-Z]\d\dF?-X' then regexp_replace(code,'-X','-Y') when code ~ '^GE25-W[HI]' then regexp_replace(code,'-W','-X') else code end,'^([ECG]E)\d\d-','\1-') else code end new, category, kind, brand from public.sku_masters;
create temp table sm on commit drop as
 with s as (select s.id,s.sku,s.color,m.old mc,m.new nc,m.category cat,m.kind,m.brand,s.inner_dia_mm d, case when starts_with(s.sku,m.old) then substr(s.sku,length(m.old)+1) end suf from public.skus s join mm m on m.id=s.master_id),
 t as (select *, substring(suf from '^-(\d{3})(?:-|$)') b1, substring(suf from '(?:^|-)(\d{3})(?:-|$)') b3 from s),
 u as (select id,sku,color,mc,cat,kind, case
  when cat='grip' and suf is not null then nc||case when b1 is not null and abs(b1::numeric/10-d)<=0.5 and b1::int%10=0 then '-'||lpad((b1::int/10)::text,2,'0')||substr(suf,5) else suf end
  when cat='end_cap' and d is not null and suf ~ '^\d{3}(-|$)' and left(suf,3)::int%10=0 then mc||'-'||lpad((left(suf,3)::int/10)::text,2,'0')||substr(suf,4)
  when cat='reel_seat' and kind='part' and brand in('fuji','own') and mc !~ '^RS16' and mc not in('TC-FBCSK','TC-NHSSK','WAC16-A','RBB16','RAS16','SAK','SAT','FCBRG-01-BODY','MKSS16','MKTS16','JKSS16','SKSS16','SKTS16','RSKS16','RSKT16') and (b3 is not null or d is not null) then
    case when suf='CC' then sku||'-'||lpad(round(d*10)::text,3,'0') else mc||'-'||coalesce(b3,lpad(round(d*10)::text,3,'0'))||coalesce('-'||nullif(trim(both '-' from regexp_replace(suf,'(^|-)\d{3}(?=-|$)','')),''),'') end
  else sku end n from t)
 select u.id,u.sku old,u.color,coalesce(k.n||substr(u.sku,length(k.sku)+1),u.n) new from u left join lateral (select p.sku,p.n from u p where p.cat='reel_seat' and p.kind='part' and p.n<>p.sku and u.cat='reel_seat' and u.kind<>'part' and (u.mc like '%-NUT' or u.mc like '%-3') and starts_with(u.sku,p.sku||'-') order by length(p.sku) desc limit 1) k on true;
create unique index on sm(old); create unique index on sm(new);
do $$ begin
 if (select md5(string_agg(old||'>'||new,',' order by old collate "C")) from sm where new<>old)<>'5353562d1c21724000e70ecfa6d3fb80' or (select md5(string_agg(old||'>'||new,',' order by old collate "C")) from mm where new<>old)<>'b6af9cd773bc5c75719b6e0ecf0c3248' then raise exception '계산이 검증한 목록과 다름'; end if;
end $$;
create temp table tok on commit drop as select distinct on (old) old,new from (
  select old,new,1 p from sm where old<>new union all select old,new,2 from mm where old<>new
  union all select distinct public.purchase_base(old,color), public.purchase_base(new,color),3 from sm where old<>new) x where old<>new order by old,p;
create unique index on tok(old);
create function pg_temp.rt(t text) returns text language sql as $$ select string_agg(coalesce((select k.new from tok k where k.old=x[1] and not exists(select 1 from mm where mm.old=x[1] and mm.new=x[1])),x[1])||x[2],'' order by o) from regexp_matches(t,'([A-Za-z0-9.\-]*)([^A-Za-z0-9.\-]*)','g') with ordinality r(x,o) $$;
insert into public.sku_renames(old_sku,new_sku,sku_id) select old,new,id from sm where old<>new;
update public.channel_sku_plan p set sku=m.new, prev_code=case when p.state='done' then p.old_code end, old_code=case when p.state='done' then m.old else p.old_code end, state=case when p.state='done' then 'ready' else p.state end, done_at=case when p.state='done' then null else p.done_at end
  from sm m where m.old=p.sku and m.new<>m.old;
update public.channel_product_plan p set prev_code=p.old_code, old_code=null, code=pg_temp.rt(p.code), state='ready', done_at=null where p.state='done' and pg_temp.rt(p.code)<>p.code;
update public.sku_masters t set code=m.new, name_ko=replace(t.name_ko,m.old,m.new), name_en=replace(t.name_en,m.old,m.new) from mm m where m.id=t.id and m.new<>m.old;
update public.skus t set sku=m.new from sm m where m.id=t.id and m.new<>m.old;
update public.purchase_items i set item_code=k.new from tok k where k.old=i.item_code;
update public.purchase_items i set item_code=regexp_replace(i.item_code,'-(\d\d)0$','-\1') from public.sku_masters m where m.id=i.master_id and m.category='grip' and i.item_code ~ '-\d\d0$';
update public.code_aliases a set new_code=k.new from tok k where k.old=a.new_code;
update public.listing_titles set master=pg_temp.rt(master) where pg_temp.rt(master)<>master;
update public.listing_specifics set master=pg_temp.rt(master) where pg_temp.rt(master)<>master;
update public.listing_drafts set master=pg_temp.rt(master) where pg_temp.rt(master)<>master;
create or replace function private.sales_item_sku() returns trigger language plpgsql security definer set search_path to '' as $function$
declare ids bigint[]; txt text; r record;
begin
  if new.channel='smartstore' and new.sku_id is null then
    txt := coalesce(nullif(new.option_name,''), new.product_name, '');
    select array_agg(distinct x.id) into ids
      from (select unnest(array[t, replace(t,'/','-')]) t from regexp_split_to_table(txt, '[\s(),:\[\]]+') t where length(t)>=4) k
      join (select id,sku from public.skus union all select sku_id,old_sku from public.sku_renames) x on x.sku = k.t;
    if cardinality(ids)=1 then new.sku_id := ids[1]; select sku into new.sku_text from public.skus where id=ids[1]; end if;
  -- 카페24 품목코드가 우리 SKU와 다르면 연결 기록(channel_sku_plan)에서 찾음. 예: EIM1625-A-G -> EIM1625-A-110-G
  elsif new.channel='cafe24' and new.sku_id is null and new.variant_code is not null then
    select s.id, s.sku into r from public.channel_sku_plan p join public.skus s on s.sku=p.sku where p.channel='cafe24' and p.item_id=new.variant_code limit 1;
    if found then new.sku_id := r.id; new.sku_text := r.sku; end if;
  end if;
  -- 2026-12-29에 바꾼 번호: 옛 번호로 들어온 주문 (이베이는 상품마다 옛 값을 따로 기억하므로 sync-ebay-orders에서 찾음)
  if new.channel<>'ebay' and new.sku_id is null and new.sku_text is not null then
    select s.id, s.sku into r from public.sku_renames n join public.skus s on s.id=n.sku_id where n.old_sku=new.sku_text and not exists(select 1 from public.skus z where z.sku=new.sku_text);
    if found then new.sku_id := r.id; new.sku_text := r.sku; end if;
  end if;
  return new;
end $function$;
-- 확인: 번호 말고 바뀐 것이 있으면 모두 취소
do $$ declare a int; b int; begin
  select count(*) into a from public.skus s join backup_20261229.skus o using(id) where (to_jsonb(s)-'sku'-'updated_at'-'updated_by') is distinct from (to_jsonb(o)-'sku'-'updated_at'-'updated_by'); if a>0 then raise exception 'skus 다른 값 %',a; end if;
  select count(*) into a from public.sku_masters s join backup_20261229.sku_masters o using(id) where (to_jsonb(s)-'code'-'name_ko'-'name_en'-'updated_at'-'updated_by') is distinct from (to_jsonb(o)-'code'-'name_ko'-'name_en'-'updated_at'-'updated_by'); if a>0 then raise exception 'masters 다른 값 %',a; end if;
  select count(*) into a from public.channel_sku_plan p where not exists(select 1 from public.skus s where s.sku=p.sku); select count(*) into b from backup_20261229.channel_sku_plan p where not exists(select 1 from backup_20261229.skus s where s.sku=p.sku); if a<>b then raise exception 'plan 연결 % %',a,b; end if;
  select count(*) into a from public.purchase_item_skus p join backup_20261229.purchase_item_skus o using(id) where p.sku_id is distinct from o.sku_id; if a>0 then raise exception '발주 연결 %',a; end if;
  select count(*) into a from public.purchase_items p join backup_20261229.purchase_items o using(id) where (to_jsonb(p)-'item_code') is distinct from (to_jsonb(o)-'item_code'); if a>0 then raise exception '발주 값 %',a; end if;
  if exists(select 1 from public.skus where sku ~ '[^A-Z0-9.\-/]' and id in(select sku_id from public.sku_renames)) then raise exception '이상한 글자'; end if;
end $$;

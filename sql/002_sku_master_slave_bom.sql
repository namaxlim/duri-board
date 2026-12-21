-- SKU 2단계(MASTER-SLAVE) + BOM(세트·제작품)
-- skus 테이블은 SLAVE(KEY SKU) 역할을 그대로 하고, MASTER는 sku_masters 로 분리

-- 1) 색상 코드표 (그룹별로 같은 글자가 다른 뜻일 수 있음: 블랭크 W=화이트, 카본 W=유광)
create table if not exists public.color_codes (
  grp text not null,            -- common / reelseat / blank / carbon / fuji
  code text not null,
  name_ko text not null,
  sort int not null default 0,
  primary key (grp, code)
);
insert into public.color_codes(grp, code, name_ko, sort) values
  ('common','G','골드',1),('common','LG','라이트골드',2),('common','S','실버 (광 없음)',3),('common','C','크롬 (광 있음)',4),
  ('common','BZ','브론즈',5),('common','GS','건스모그',6),('common','R','레드',7),('common','B','블루',8),
  ('common','V','바이올렛',9),('common','BL','블랙',10),
  ('reelseat','GM','건메탈',1),('reelseat','BL','블랙',2),('reelseat','AU','오로라',3),('reelseat','DW','다크우드',4),('reelseat','LW','라이트우드',5),
  ('blank','W','화이트',1),('blank','BL','블랙',2),
  ('carbon','W','유광',1),('carbon','M','무광',2),
  ('fuji','G','골드',1),('fuji','C','크롬',2),('fuji','A','오로라',3),('fuji','B','블랙',4),('fuji','X','건스모크',5)
on conflict do nothing;

-- 2) MASTER
create table if not exists public.sku_masters (
  id bigint generated always as identity primary key,
  code text not null unique check (code = upper(code) and code !~ '\s'),
  category text not null,       -- grip / winding_check / guide / reel_seat / blank / thread / carbon / etc
  kind text not null default 'part' check (kind in ('part','set','assembly')),  -- 부품 / 세트 / 제작품
  brand text not null default 'own',   -- own(자체) / fuji / 기타 브랜드명
  brand_part_no text,
  name_ko text not null,
  name_en text,
  supplier_id bigint references public.vendors(id) on delete set null,
  attrs jsonb not null default '{}'::jsonb,
  status text not null default 'active' check (status in ('active','soldout','discontinued')),
  memo text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.members(user_id) on delete set null
);
create index if not exists sku_masters_category_idx on public.sku_masters(category);
create index if not exists sku_masters_supplier_idx on public.sku_masters(supplier_id);
create index if not exists sku_masters_updated_by_idx on public.sku_masters(updated_by);
drop trigger if exists sku_masters_touch on public.sku_masters;
create trigger sku_masters_touch before update on public.sku_masters for each row execute function public.touch_updated();

-- 3) SLAVE = skus 확장
alter table public.skus add column if not exists master_id bigint references public.sku_masters(id) on delete restrict;
alter table public.skus add column if not exists color text;
alter table public.skus add column if not exists inner_dia_mm numeric(5,1);
alter table public.skus add column if not exists attrs jsonb not null default '{}'::jsonb;
alter table public.skus alter column name_ko drop not null;
alter table public.skus alter column master_id set not null;   -- 모든 SKU는 MASTER에 속함 (현재 0건)
create index if not exists skus_master_idx on public.skus(master_id);

-- 4) BOM: 세트·제작품의 구성품
create table if not exists public.sku_components (
  parent_id bigint not null references public.skus(id) on delete cascade,
  component_id bigint not null references public.skus(id) on delete restrict,
  qty int not null default 1 check (qty > 0),
  primary key (parent_id, component_id),
  check (parent_id <> component_id)
);
create index if not exists sku_components_component_idx on public.sku_components(component_id);

-- 5) 입출고: 조립(assemble)·부품 소모(consume) 추가, 어떤 세트/제작품 때문에 생긴 기록인지(ref_sku_id)
alter table public.stock_movements drop constraint if exists stock_movements_kind_check;
alter table public.stock_movements add constraint stock_movements_kind_check
  check (kind in ('in','out','adjust','transfer_out','transfer_in','assemble','consume'));
alter table public.stock_movements add column if not exists ref_sku_id bigint references public.skus(id) on delete set null;
create index if not exists stock_movements_ref_idx on public.stock_movements(ref_sku_id);

-- 6) 세트 판매 → 구성품 재고로 펼치기, 제작품 조립 → 구성품 소모
create or replace function private.expand_bom_movement() returns trigger
language plpgsql set search_path = '' as $$
declare k text; scode text; c record; n int;
begin
  select m.kind, s.sku into k, scode from public.skus s join public.sku_masters m on m.id = s.master_id where s.id = new.sku_id;
  if k = 'set' then
    if new.kind in ('assemble','consume') then raise exception '세트는 조립 기록을 쓰지 않습니다 (판매·반품만)'; end if;
    select count(*) into n from public.sku_components where parent_id = new.sku_id;
    if n = 0 then raise exception '세트 %의 구성품이 없습니다', scode; end if;
    for c in select component_id, qty from public.sku_components where parent_id = new.sku_id loop
      insert into public.stock_movements(sku_id, kind, location, qty, memo, created_by, ref_sku_id)
      values (c.component_id, new.kind, new.location, new.qty * c.qty,
              '세트 ' || scode || coalesce(' · ' || new.memo, ''), new.created_by, new.sku_id);
    end loop;
    return null;   -- 세트 자체에는 재고 기록을 남기지 않음
  elsif new.kind = 'assemble' then
    if k is distinct from 'assembly' then raise exception '조립 기록은 제작품에만 쓸 수 있습니다'; end if;
    if new.qty <= 0 then raise exception '조립 수량은 1 이상이어야 합니다'; end if;
    select count(*) into n from public.sku_components where parent_id = new.sku_id;
    if n = 0 then raise exception '제작품 %의 구성품이 없습니다', scode; end if;
    for c in select component_id, qty from public.sku_components where parent_id = new.sku_id loop
      insert into public.stock_movements(sku_id, kind, location, qty, memo, created_by, ref_sku_id)
      values (c.component_id, 'consume', new.location, -(new.qty * c.qty),
              '조립 ' || scode || coalesce(' · ' || new.memo, ''), new.created_by, new.sku_id);
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists stock_movements_bom on public.stock_movements;
create trigger stock_movements_bom before insert on public.stock_movements
  for each row execute function private.expand_bom_movement();

-- 7) 재고 뷰: 일반·제작품은 입출고 합계, 세트는 구성품 재고로 만들 수 있는 수량
create or replace view public.sku_stock with (security_invoker = true) as
with base as (
  select s.id as sku_id,
    coalesce(sum(m.qty) filter (where m.location = 'domestic'), 0) as domestic,
    coalesce(sum(m.qty) filter (where m.location = 'fba_us'), 0) as fba_us,
    coalesce(sum(m.qty) filter (where m.location = 'fba_jp'), 0) as fba_jp
  from public.skus s left join public.stock_movements m on m.sku_id = s.id
  group by s.id
), sets as (
  select c.parent_id as sku_id,
    min(greatest(floor(b.domestic::numeric / c.qty), 0)) as domestic,
    min(greatest(floor(b.fba_us::numeric / c.qty), 0)) as fba_us,
    min(greatest(floor(b.fba_jp::numeric / c.qty), 0)) as fba_jp
  from public.sku_components c
  join base b on b.sku_id = c.component_id
  join public.skus p on p.id = c.parent_id
  join public.sku_masters mm on mm.id = p.master_id and mm.kind = 'set'
  group by c.parent_id
)
select b.sku_id,
  coalesce(st.domestic, b.domestic)::int as domestic,
  coalesce(st.fba_us, b.fba_us)::int as fba_us,
  coalesce(st.fba_jp, b.fba_jp)::int as fba_jp,
  (coalesce(st.domestic, b.domestic) + coalesce(st.fba_us, b.fba_us) + coalesce(st.fba_jp, b.fba_jp))::int as total
from base b left join sets st on st.sku_id = b.sku_id;

-- 8) RLS
alter table public.color_codes enable row level security;
alter table public.sku_masters enable row level security;
alter table public.sku_components enable row level security;

create policy color_codes_select on public.color_codes for select to authenticated using ((select private.is_member()));
create policy color_codes_insert on public.color_codes for insert to authenticated with check ((select private.is_admin()));
create policy color_codes_update on public.color_codes for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy color_codes_delete on public.color_codes for delete to authenticated using ((select private.is_admin()));

create policy sku_masters_select on public.sku_masters for select to authenticated using ((select private.is_member()));
create policy sku_masters_insert on public.sku_masters for insert to authenticated with check ((select private.is_member()));
create policy sku_masters_update on public.sku_masters for update to authenticated using ((select private.is_member())) with check ((select private.is_member()));
create policy sku_masters_delete on public.sku_masters for delete to authenticated using ((select private.is_admin()));

create policy sku_components_select on public.sku_components for select to authenticated using ((select private.is_member()));
create policy sku_components_insert on public.sku_components for insert to authenticated with check ((select private.is_member()));
create policy sku_components_update on public.sku_components for update to authenticated using ((select private.is_member())) with check ((select private.is_member()));
create policy sku_components_delete on public.sku_components for delete to authenticated using ((select private.is_member()));

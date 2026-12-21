-- 두리피싱 내부 업무 게시판 (ERP 기반 1단계)
-- 직원/권한, 마스터(거래처·판매채널), 동적 게시판, 글·댓글·첨부, SKU 연결

-- ───────── 직원: 기존 members 테이블과 private.is_member()/is_admin() 그대로 사용 ─────────
-- 게시판 작성자 이름을 보여주려면 승인된 직원끼리 서로의 이름을 볼 수 있어야 함
drop policy if exists members_select on public.members;
create policy members_select on public.members for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_member()));

-- ───────── 마스터: 판매채널 ─────────
-- 코드는 기존 sku_channels.channel 값과 동일하게 맞춤
create table if not exists public.channels (
  id smallint generated always as identity primary key,
  code text not null unique,
  name text not null,
  region text not null default 'KR' check (region in ('KR','GLOBAL')),
  sort_order int not null default 0,
  is_active boolean not null default true
);
insert into public.channels(code, name, region, sort_order) values
  ('cafe24','카페24 자사몰','KR',10),
  ('smartstore','스마트스토어','KR',20),
  ('amazon_us','아마존 미국 (FBA)','GLOBAL',30),
  ('amazon_jp','아마존 재팬','GLOBAL',40),
  ('ebay','이베이','GLOBAL',50),
  ('shopify','쇼피파이 영문몰','GLOBAL',60)
on conflict (code) do nothing;

-- ───────── 마스터: 거래처 ─────────
create table if not exists public.vendors (
  id bigint generated always as identity primary key,
  name text not null,
  kind text not null default 'supplier' check (kind in ('supplier','maker','logistics','customer','etc')),
  contact_name text, phone text, email text, country text default 'KR',
  memo text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- ───────── 게시판 (자유롭게 생성/삭제) ─────────
create table if not exists public.boards (
  id bigint generated always as identity primary key,
  name text not null,
  description text not null default '',
  icon text not null default '',
  use_vendor boolean not null default false,   -- 거래처 필드 사용
  use_channel boolean not null default false,  -- 판매채널 필드 사용
  use_status boolean not null default false,   -- 진행상태/기한 사용
  use_sku boolean not null default true,       -- SKU 태그 사용
  sort_order int not null default 100,
  created_by uuid references public.members(user_id) default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz                       -- 삭제 = 휴지통 이동 (복구 가능)
);

-- ───────── 글 ─────────
create table if not exists public.posts (
  id bigint generated always as identity primary key,
  board_id bigint not null references public.boards(id) on delete cascade,
  title text not null check (length(title) between 1 and 200),
  body text not null default '',
  author_id uuid not null default auth.uid() references public.members(user_id),
  vendor_id bigint references public.vendors(id) on delete set null,
  channel_id smallint references public.channels(id) on delete set null,
  status text check (status in ('todo','doing','done','hold')),
  due_date date,
  is_pinned boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists posts_board_idx on public.posts(board_id, is_pinned desc, created_at desc) where deleted_at is null;
create index if not exists posts_vendor_idx on public.posts(vendor_id);
create index if not exists posts_channel_idx on public.posts(channel_id);
create index if not exists posts_author_idx on public.posts(author_id);

create or replace function private.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists posts_touch on public.posts;
create trigger posts_touch before update on public.posts
  for each row execute function private.touch_updated_at();

-- ───────── 글 ↔ SKU (SKU 마스터 생기면 FK로 연결) ─────────
create table if not exists public.post_skus (
  post_id bigint not null references public.posts(id) on delete cascade,
  sku_code text not null check (length(sku_code) between 1 and 64),
  primary key (post_id, sku_code)
);
create index if not exists post_skus_sku_idx on public.post_skus(sku_code);

-- ───────── 댓글 ─────────
create table if not exists public.comments (
  id bigint generated always as identity primary key,
  post_id bigint not null references public.posts(id) on delete cascade,
  author_id uuid not null default auth.uid() references public.members(user_id),
  body text not null check (length(body) between 1 and 5000),
  created_at timestamptz not null default now()
);
create index if not exists comments_post_idx on public.comments(post_id, created_at);
create index if not exists comments_author_idx on public.comments(author_id);

-- ───────── 첨부파일 ─────────
create table if not exists public.attachments (
  id bigint generated always as identity primary key,
  post_id bigint not null references public.posts(id) on delete cascade,
  path text not null unique,
  filename text not null,
  size_bytes bigint,
  uploaded_by uuid not null default auth.uid() references public.members(user_id),
  created_at timestamptz not null default now()
);
create index if not exists attachments_post_idx on public.attachments(post_id);
create index if not exists attachments_uploader_idx on public.attachments(uploaded_by);

-- 기타 FK 인덱스
create index if not exists boards_created_by_idx on public.boards(created_by);

-- ───────── RLS ─────────
alter table public.channels    enable row level security;
alter table public.vendors     enable row level security;
alter table public.boards      enable row level security;
alter table public.posts       enable row level security;
alter table public.post_skus   enable row level security;
alter table public.comments    enable row level security;
alter table public.attachments enable row level security;

-- channels / vendors: 직원 열람, 거래처는 직원 누구나 등록·수정, 채널은 관리자만
create policy channels_select on public.channels for select to authenticated using ((select private.is_member()));
create policy channels_insert on public.channels for insert to authenticated with check ((select private.is_admin()));
create policy channels_update on public.channels for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy vendors_select on public.vendors for select to authenticated using ((select private.is_member()));
create policy vendors_insert on public.vendors for insert to authenticated with check ((select private.is_member()));
create policy vendors_update on public.vendors for update to authenticated
  using ((select private.is_member())) with check ((select private.is_member()));
create policy vendors_delete on public.vendors for delete to authenticated using ((select private.is_admin()));

-- boards: 직원 열람, 직원 누구나 생성, 수정·삭제는 만든 사람 또는 관리자
create policy boards_select on public.boards for select to authenticated using ((select private.is_member()));
create policy boards_insert on public.boards for insert to authenticated
  with check ((select private.is_member()) and created_by = (select auth.uid()));
create policy boards_update on public.boards for update to authenticated
  using ((select private.is_member()) and ((select private.is_admin()) or created_by = (select auth.uid())))
  with check ((select private.is_member()) and ((select private.is_admin()) or created_by = (select auth.uid())));
create policy boards_delete on public.boards for delete to authenticated using ((select private.is_admin()));

-- posts: 직원 열람·작성, 수정은 작성자 또는 관리자
create policy posts_select on public.posts for select to authenticated using ((select private.is_member()));
create policy posts_insert on public.posts for insert to authenticated
  with check ((select private.is_member()) and author_id = (select auth.uid()));
create policy posts_update on public.posts for update to authenticated
  using ((select private.is_member()) and (author_id = (select auth.uid()) or (select private.is_admin())))
  with check ((select private.is_member()) and (author_id = (select auth.uid()) or (select private.is_admin())));
create policy posts_delete on public.posts for delete to authenticated using ((select private.is_admin()));

-- post_skus: 직원 열람, 글 작성자/관리자만 편집
create policy post_skus_select on public.post_skus for select to authenticated using ((select private.is_member()));
create policy post_skus_insert on public.post_skus for insert to authenticated
  with check (exists(select 1 from public.posts p where p.id = post_id and (p.author_id = (select auth.uid()) or (select private.is_admin()))));
create policy post_skus_delete on public.post_skus for delete to authenticated
  using (exists(select 1 from public.posts p where p.id = post_id and (p.author_id = (select auth.uid()) or (select private.is_admin()))));

-- comments
create policy comments_select on public.comments for select to authenticated using ((select private.is_member()));
create policy comments_insert on public.comments for insert to authenticated
  with check ((select private.is_member()) and author_id = (select auth.uid()));
create policy comments_delete on public.comments for delete to authenticated
  using (author_id = (select auth.uid()) or (select private.is_admin()));

-- attachments
create policy attachments_select on public.attachments for select to authenticated using ((select private.is_member()));
create policy attachments_insert on public.attachments for insert to authenticated
  with check ((select private.is_member()) and uploaded_by = (select auth.uid()));
create policy attachments_delete on public.attachments for delete to authenticated
  using (uploaded_by = (select auth.uid()) or (select private.is_admin()));

-- ───────── 첨부 저장소 (비공개 버킷) ─────────
insert into storage.buckets(id, name, public, file_size_limit)
values ('board-files','board-files', false, 52428800)
on conflict (id) do nothing;

create policy board_files_select on storage.objects for select to authenticated
  using (bucket_id = 'board-files' and (select private.is_member()));
create policy board_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'board-files' and (select private.is_member()));
create policy board_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'board-files' and (owner_id = (select auth.uid())::text or (select private.is_admin())));

-- ───────── 기본 게시판 ─────────
insert into public.boards(name, description, use_vendor, use_channel, use_status, use_sku, sort_order, created_by)
select * from (values
  ('공지사항','회사 공지와 업무 규칙', false, false, false, false, 10, null::uuid),
  ('거래처 발주 메모','거래처별 발주·입고·단가 메모', true, false, true, true, 20, null::uuid),
  ('채널별 이슈','판매채널별 문의·클레임·정책 이슈 기록', false, true, true, true, 30, null::uuid)
) v
where not exists (select 1 from public.boards);

-- 게시판 본문 편집기 (2027-01-02 대표 요청). 서식과 이미지가 든 본문은 body_html에, 검색용 글자는 지금처럼 body에 둠
-- 이미지는 주소가 아니라 <img data-p="board-files 경로">로 저장하고, 볼 때마다 짧은 시간만 쓰는 주소를 받음. 기존 글은 body_html이 비어 있고 글자 그대로 보임
alter table public.posts add column if not exists body_html text;
comment on column public.posts.body_html is '편집기로 쓴 본문 (HTML). 비어 있으면 body를 글자 그대로 보여 줌';
-- 새로고침하지 않은 옛 화면에서 글자만 고치면 옛 서식이 남아 고친 내용이 안 보이므로, 글자만 바뀐 때는 서식을 지움
create or replace function private.posts_html_sync() returns trigger language plpgsql set search_path = '' as $$
begin
  if new.body is distinct from old.body and new.body_html is not distinct from old.body_html then new.body_html := null; end if;
  return new;
end $$;
drop trigger if exists posts_html_sync on public.posts;
create trigger posts_html_sync before update of body on public.posts for each row execute function private.posts_html_sync();

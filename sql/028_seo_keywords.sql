-- 채널 SEO 관리(#seo-kw) 키워드: 품목별 검색어와 구글 검색량 구간. band 0 자료 없음, 1 월 10~100, 2 월 100~1천, 3 월 1천~1만
create table public.seo_keywords(
  keyword text primary key, lang text not null default 'en', category text not null, band smallint not null check (band between 0 and 5), competition text, use text not null default 'sub' check (use in ('main','sub','no')), note text,
  source text not null, period text, updated_at timestamptz not null default now(), updated_by uuid references public.members(user_id) on delete set null);
alter table public.seo_keywords enable row level security;
revoke all on public.seo_keywords from anon,authenticated;
grant select on public.seo_keywords to authenticated;
grant update(use,note,updated_at,updated_by) on public.seo_keywords to authenticated;
create policy sk_select on public.seo_keywords for select to authenticated using ((select private.is_member()));
create policy sk_update on public.seo_keywords for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));

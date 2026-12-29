-- 2단계 인증 (휴대폰 앱의 6자리 숫자). 아마존 재팬 API 신청 준비
-- 1단계: 휴대폰을 등록한 사람은 6자리 숫자를 거친 로그인(aal2)이어야 자료가 보임. 아직 등록하지 않은 사람은 그대로 씀
-- 2단계(다음 파일): 모두 등록한 뒤, 등록하지 않으면 자료를 볼 수 없게 함
create or replace function private.mfa_ok() returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select auth.jwt())->>'aal','')='aal2'
    or not exists(select 1 from auth.mfa_factors f where f.user_id=(select auth.uid()) and f.status='verified') $$;
revoke all on function private.mfa_ok() from public;
grant execute on function private.mfa_ok() to authenticated;

create or replace function private.is_member() returns boolean language sql stable security definer set search_path to '' as $$
  select private.mfa_ok() and exists (select 1 from public.members m where m.user_id = (select auth.uid()) and m.approved) $$;
create or replace function private.is_admin() returns boolean language sql stable security definer set search_path to '' as $$
  select private.mfa_ok() and exists (select 1 from public.members m where m.user_id = (select auth.uid()) and m.approved and m.role = 'admin') $$;
create or replace function public.can_export_orders() returns boolean language sql stable security definer set search_path to '' as $$
  select private.mfa_ok() and exists (select 1 from private.customer_viewers v join public.members m on m.user_id=v.user_id where v.user_id=(select auth.uid()) and m.approved) $$;

-- 직원 관리 화면: 누가 등록했는지, 휴대폰을 잃어버린 직원 초기화 (관리자만)
create or replace function public.mfa_status() returns json language sql stable security definer set search_path to '' as $$
  select coalesce(json_agg(distinct f.user_id),'[]') from auth.mfa_factors f where f.status='verified' and private.is_admin() $$;
create or replace function public.mfa_reset(p_user uuid) returns void language plpgsql security definer set search_path to '' as $$
begin
  if not private.is_admin() or coalesce(auth.jwt()->>'aal','')<>'aal2' then raise exception '휴대폰 인증을 마친 관리자만 할 수 있습니다.'; end if;
  if p_user=auth.uid() then raise exception '본인 것은 다른 관리자가 초기화해야 합니다.'; end if;
  delete from auth.sessions where user_id=p_user;
  delete from auth.mfa_factors where user_id=p_user;
end $$;
revoke all on function public.mfa_status(), public.mfa_reset(uuid) from public, anon;
grant execute on function public.mfa_status(), public.mfa_reset(uuid) to authenticated;

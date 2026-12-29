-- 2단계 인증을 모두 필수로 (2026-12-29 대표 승인. 3명 모두 등록한 뒤)
-- 6자리 숫자를 거친 로그인(aal2)이 아니면 자료를 볼 수 없음. 새 직원과 초기화된 직원은 화면에서 먼저 등록해야 함
create or replace function private.mfa_ok() returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select auth.jwt())->>'aal','')='aal2' $$;

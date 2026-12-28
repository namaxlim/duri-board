-- 관리자 메뉴(세금 대조·백업·직원 관리·휴지통의 완전 삭제)만 관리자 전용으로 두고,
-- 나머지는 승인된 직원 모두 관리자와 같은 권한으로 바꿈 (2026-12-28 대표 요청)
-- 관리자 전용으로 남는 것: backup_logs, members, tax_docs, posts·boards의 완전 삭제, backup_export(), import_legacy_posts()
do $$
declare r record; q text; w text;
begin
  for r in select * from pg_policies
    where schemaname in ('public','storage')
      and (coalesce(qual,'')||coalesce(with_check,'')) like '%private.is_admin()%'
      and tablename not in ('backup_logs','members','tax_docs')
      and policyname not in ('posts_delete','boards_delete')
  loop
    q := replace(replace(r.qual,'private.is_admin()','private.is_member()'),'AS is_admin','AS is_member');
    w := replace(replace(r.with_check,'private.is_admin()','private.is_member()'),'AS is_admin','AS is_member');
    execute format('alter policy %I on %I.%I', r.policyname, r.schemaname, r.tablename)
      || coalesce(' using ('||q||')','') || coalesce(' with check ('||w||')','');
  end loop;
  -- 환율·비율 설정의 "결과 미리 보기"
  execute replace(replace(pg_get_functiondef('public.cost_preview(jsonb)'::regprocedure),
    'private.is_admin()','private.is_member()'),'관리자만 볼 수 있습니다','승인된 직원만 볼 수 있습니다');
end $$;

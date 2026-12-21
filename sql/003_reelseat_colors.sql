-- 릴시트 색상 4개 추가 (2026-12-22, DB에는 이미 적용됨)
insert into public.color_codes (grp, code, name_ko, sort) values
  ('reelseat','WM','우드마블',6),('reelseat','SM','스톤마블',7),('reelseat','BM','블랙마블',8),('reelseat','GS','건스모크',9)
on conflict (grp, code) do nothing;

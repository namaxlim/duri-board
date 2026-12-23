-- 스마트스토어 수량 (사무실 NAS가 가져옴). DB에는 마이그레이션 smartstore_nas_key, channel_sync_requests 로 적용됨
--   channel_sync_requests  '지금 새로 가져오기' 요청. NAS가 10분마다 확인
--   Edge Function          smartstore-relay (NAS가 부르는 창구. 네이버 키는 Supabase Secrets, NAS 키는 Vault에만 보관)
create table public.channel_sync_requests (
  channel text primary key check (channel in ('smartstore')),
  requested_at timestamptz not null default now()
);
alter table public.channel_sync_requests enable row level security;
create policy csq_select on public.channel_sync_requests for select to authenticated using ((select private.is_member()));
create policy csq_insert on public.channel_sync_requests for insert to authenticated with check ((select private.is_member()));
create policy csq_update on public.channel_sync_requests for update to authenticated using ((select private.is_member())) with check ((select private.is_member()));

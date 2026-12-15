-- 피클톡 이미지 공유 — Supabase Storage 버킷 + RLS 정책 (SQL Editor에서 1회 실행)
-- 버킷: chat-images (public read)
--   · 읽기: 공개 URL  {SUPABASE_URL}/storage/v1/object/public/chat-images/<경로>
--   · 쓰기: anon 키로 INSERT만 허용(덮어쓰기·삭제·목록은 막힘)
--   · 제한: 이미지 MIME 4종, 파일당 5MB
-- 2026-12-16 적용 완료(프로젝트 dqujolqexxhwxzvfnqsb)

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat-images', 'chat-images', true, 5242880,
        array['image/png', 'image/jpeg', 'image/webp', 'image/gif'])
on conflict (id) do update
  set public = true,
      file_size_limit = 5242880,
      allowed_mime_types = array['image/png', 'image/jpeg', 'image/webp', 'image/gif'];

drop policy if exists pt_chat_images_insert on storage.objects;
create policy pt_chat_images_insert on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'chat-images');

drop policy if exists pt_chat_images_read on storage.objects;
create policy pt_chat_images_read on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'chat-images');

-- 확인용
-- select id, name, public, file_size_limit, allowed_mime_types from storage.buckets where id = 'chat-images';
-- select policyname, cmd, roles from pg_policies where schemaname = 'storage' and tablename = 'objects';

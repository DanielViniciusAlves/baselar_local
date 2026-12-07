-- Private buckets and owner-scoped Storage policies.
--
-- Object paths are part of the authorization contract:
--   documents/{auth.uid()}/{contentHash}/...
--   audio/{auth.uid()}/{fingerprint}/...
--   baseline/... (platform-owned, read-only to authenticated users)

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  (
    'documents',
    'documents',
    false,
    26214400,
    array['application/pdf', 'text/plain', 'text/markdown', 'text/x-markdown']
  ),
  (
    'audio',
    'audio',
    false,
    52428800,
    array['audio/aac', 'audio/mpeg', 'audio/mp4', 'audio/ogg', 'audio/wav', 'audio/webm', 'audio/x-wav']
  ),
  (
    'baseline',
    'baseline',
    false,
    26214400,
    array['application/pdf', 'text/plain', 'text/markdown', 'text/x-markdown']
  )
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "documents_select_own" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "documents_insert_own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "documents_update_own" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  )
  with check (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "documents_delete_own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "audio_select_own" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'audio'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "audio_insert_own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'audio'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "audio_update_own" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'audio'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  )
  with check (
    bucket_id = 'audio'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

create policy "audio_delete_own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'audio'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and name like (select auth.uid())::text || '/%'
    and private.is_safe_storage_path(name)
  );

-- Baseline content is platform-owned. Direct reads are allowed to authenticated
-- users; writes remain a service-role-only server capability.
create policy "baseline_select_authenticated" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'baseline'
    and private.is_safe_storage_path(name)
  );

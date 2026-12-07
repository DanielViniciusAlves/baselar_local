begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

insert into auth.users (id, email, aud, role)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'document-a@example.com', 'authenticated', 'authenticated'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'document-b@example.com', 'authenticated', 'authenticated');

set local role service_role;

insert into public.user_exam_contexts (id, owner_id, exam_id)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  '11111111-1111-4111-8111-111111111111'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';

select lives_ok(
  $$ insert into public.source_documents (
       id, owner_id, exam_context_id, exam_id, title, format, content_hash, storage_path,
       origin, extraction_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'Administrative notes', 'markdown', 'sha256:document-a-v1',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/sha256-document-a-v1/notes.md',
       'user_upload', 'extractor-1'
     ) $$,
  'an owner can create a source document in their exam context'
);

select is((select count(*)::int from public.source_documents), 1, 'owners can read their source documents');

select throws_ok(
  $$ insert into public.source_documents (
       owner_id, exam_context_id, exam_id, title, format, content_hash, storage_path
     ) values (
       'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'Forged', 'text', 'sha256:forged', 'forged/file.txt'
     ) $$,
  '42501', null, 'an owner cannot create a document in another owner context'
);

select lives_ok(
  $$ insert into public.ingestion_jobs (
       id, owner_id, exam_context_id, exam_id, source_document_id, document_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 1
     ) $$,
  'a source document has one idempotent queued ingestion job'
);

reset role;
set local role service_role;
select throws_ok(
  $$ update public.ingestion_jobs set status = 'processing' $$,
  '23514', null, 'processing jobs require a start timestamp'
);

select lives_ok(
  $$ update public.ingestion_jobs set status = 'processing', started_at = now() $$,
  'a processing job records its start timestamp'
);

select throws_ok(
  $$ update public.ingestion_jobs set status = 'failed' $$,
  '23514', null, 'failed jobs require an actionable error'
);

select lives_ok(
  $$ update public.ingestion_jobs
     set status = 'failed', last_error = 'Text could not be extracted. Retry the document.',
         failure_category = 'extraction-failed',
         failure_message = 'Text could not be extracted. Retry the document.', attempt_count = 1,
         next_retry_at = now() + interval '1 minute'
  $$,
  'failed jobs retain retry metadata and an error'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ insert into public.document_chunks (
       id, owner_id, exam_id, exam_context_id, source_document_id,
       document_version, chunk_index, text_content, content_hash,
       start_offset, end_offset, source_location
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa3001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 1, 0,
       'Legality is a foundational principle of public administration.',
       'sha256:chunk-a-v1', 0, 65, '{"page":1}'
     ) $$,
  'an ingestion job can persist a provenance-bearing chunk'
);

select throws_ok(
  $$ insert into public.document_chunks (
       owner_id, exam_id, exam_context_id, source_document_id,
       document_version, chunk_index, text_content, content_hash
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '22222222-2222-4222-8222-222222222222',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 1, 9,
       'Wrong exam context', 'sha256:wrong-exam'
     ) $$,
  '23503', null, 'chunks cannot mix an exam with a different exam context'
);

select lives_ok(
  $$ insert into public.chunk_embeddings (
       id, owner_id, exam_id, exam_context_id, chunk_id, embedding,
       model, model_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa4001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa3001',
       array_fill(1.0::real, array[768])::extensions.vector,
       'fixture-embedding', 'v1'
     ) $$,
  'a chunk can persist a deterministic 768-dimensional embedding'
);

select is(
  (select embedding <=> array_fill(1.0::real, array[768])::extensions.vector
     from public.chunk_embeddings
    where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa4001'),
  0::double precision,
  'stored vectors support cosine-distance search'
);

select throws_ok(
  $$ update public.document_chunks set text_content = 'tampered' $$,
  '42501', null, 'authenticated users cannot mutate immutable chunks'
);

select throws_ok(
  $$ delete from public.document_chunks $$,
  '42501', null, 'authenticated users cannot delete immutable chunks'
);

reset role;
set local role service_role;
select lives_ok(
  $$ update public.ingestion_jobs set next_retry_at = now() - interval '1 second'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001' $$,
  'the initial job retry time has arrived'
);
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001') $$,
  'the failed initial job can be retried'
);
reset role;
set local role service_role;
-- This file tests persistence/search constraints. Verified readiness through
-- extraction receipts and complete vectors is covered in ingestion_stages.test.sql.
-- Prepare the ready fixture directly rather than call the retired coarse RPC.
update public.ingestion_jobs set status='processing',started_at=now()
 where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001';
update public.source_documents set status='processing'
 where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001';
update public.ingestion_jobs set status='ready',finished_at=now()
 where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001';
update public.source_documents set status='ready'
 where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001';

select is(
  (select count(*)::int from public.search_user_chunk_embeddings(
    array_fill(1.0::real, array[768])::extensions.vector,
    '11111111-1111-4111-8111-111111111111',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001', 20
  )),
  1,
  'the nearest-neighbor boundary scopes owner, exam, context, and ready status'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ select public.remove_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001') $$,
  'the owner can remove a ready source'
);
select is(
  (select count(*)::int from public.search_user_chunk_embeddings(
    array_fill(1.0::real, array[768])::extensions.vector,
    '11111111-1111-4111-8111-111111111111',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001', 20
  )),
  0, 'removed source content is excluded from retrieval'
);
reset role;
set local role service_role;

select lives_ok(
  $$ insert into public.source_documents (
       id, owner_id, exam_context_id, exam_id, title, format, content_hash, storage_path
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1002',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'Retry notes', 'pdf', 'sha256:document-a-v2',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/retry/notes.txt'
     ) $$,
  'an owner can create a second source for lifecycle coverage'
);
select lives_ok(
  $$ insert into public.ingestion_jobs (
       id, owner_id, exam_context_id, exam_id, source_document_id, document_version, max_attempts
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1002', 1, 4
     ) $$,
  'a lifecycle fixture starts with one durable queued job'
);
reset role;
create temporary table lifecycle_claims(sequence bigserial,job_id uuid,claim jsonb);
grant all on lifecycle_claims to service_role;
grant all on sequence lifecycle_claims_sequence_seq to service_role;
create function pg_temp.claim_fixture(p_job_id uuid) returns jsonb language plpgsql as $claim$
declare v_claim jsonb;
begin
 v_claim:=public.claim_extraction_dispatch(public.create_ingestion_dispatch(p_job_id,'fixture-native','sha256:'||repeat('a',64)));
 insert into lifecycle_claims(job_id,claim) values(p_job_id,v_claim);
 return v_claim;
end $claim$;
set local role service_role;
select lives_ok(
  $$ select pg_temp.claim_fixture('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'a worker can claim the lifecycle fixture'
);
select lives_ok(
  $$ select public.fail_ingestion_job(
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002', (select (claim->>'lease_token')::uuid from lifecycle_claims order by sequence desc limit 1), 'extraction-failed'
     ) $$,
  'a worker can fail the lifecycle fixture before retry'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select throws_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  '23514', null, 'a failed job cannot be retried before its scheduled time'
);
reset role;
set local role service_role;
select lives_ok(
  $$ update public.ingestion_jobs set next_retry_at = now() - interval '1 second'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002' $$,
  'the retry schedule becomes eligible'
);
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","role":"authenticated"}';
select throws_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'P0002', null, 'another owner cannot retry a private ingestion job'
);
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'an owner can move a failed job back to queued'
);
select lives_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'repeating retry is idempotent'
);
select is(
  (select status from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  'queued', 'retry reuses the existing job row'
);

reset role;
set local role service_role;
select lives_ok(
  $$ select pg_temp.claim_fixture('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'a worker atomically claims a queued job'
);
select is(
  (select attempt_count from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  2, 'claim increments the attempt count'
);
select lives_ok(
  $$ select public.fail_ingestion_job(
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002', (select (claim->>'lease_token')::uuid from lifecycle_claims order by sequence desc limit 1), 'extraction-failed'
     ) $$,
  'a current lease can record a failure'
);
select is(
  (select failure_category || ':' || failure_message
     from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  'extraction-failed:Text could not be extracted. Check that the document is readable and retry.',
  'failure metadata is categorized and safe to show users'
);
select lives_ok(
  $$ update public.ingestion_jobs set next_retry_at = now() - interval '1 second'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002' $$,
  'the retry schedule becomes eligible'
);
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ select public.retry_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'an owner can enqueue a failed attempt once its retry time arrives'
);
reset role;
set local role service_role;
select lives_ok(
  $$ select pg_temp.claim_fixture('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'a due retry can be claimed'
);
select lives_ok(
  $$ update public.ingestion_jobs set lease_expires_at = now() - interval '1 second'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002' $$,
  'a worker crash leaves an expired lease to recover'
);
select lives_ok(
  $$ select pg_temp.claim_fixture('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'a worker can recover an expired processing lease'
);
select is(
  (select attempt_count from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  4, 'lease recovery increments the attempt count'
);
select is(
  (select lease_token from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  (select (claim->>'lease_token')::uuid from lifecycle_claims order by sequence desc limit 1),
  'recovery records the newly generated lease token'
);
select is(
  (select lease_expires_at > now() from public.ingestion_jobs where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002'),
  true, 'the recovered lease expires in the future'
);
select throws_ok(
  $$ select public.complete_ingestion_job(
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002', (select (claim->>'lease_token')::uuid from lifecycle_claims order by sequence desc limit 1)
     ) $$,
  '23514', null, 'a recovered lease cannot bypass verified indexing completion'
);
select throws_ok(
  $$ select public.complete_ingestion_job(
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa9001'
     ) $$,
  '23514', null, 'a stale worker cannot use the retired completion boundary'
);
select throws_ok(
  $$ update public.ingestion_jobs set status = 'queued'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002' $$,
  '23514', null, 'processing jobs cannot transition back to queued'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select lives_ok(
  $$ select public.remove_ingestion_job('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002') $$,
  'the owner can remove a processing job'
);
select is(
  (select status from public.source_documents where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1002'),
  'removed', 'removal tombstones the source document'
);
reset role;
set local role service_role;
select throws_ok(
  $$ update public.ingestion_jobs set status = 'processing'
      where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2002' $$,
  '23514', null, 'removed jobs are terminal'
);

select throws_ok(
  $$ insert into public.chunk_embeddings (
       owner_id, exam_id, exam_context_id, chunk_id, embedding, model, model_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa3001',
       array_fill(1.0::real, array[767])::extensions.vector,
       'fixture-embedding', 'wrong-dimension'
     ) $$,
  '22000', null, 'mismatched embedding dimensions are rejected'
);

select throws_ok(
  $$ insert into public.ingestion_jobs (
       owner_id, exam_context_id, exam_id, source_document_id, document_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 1
     ) $$,
  '23505', null, 'retries cannot create a duplicate ingestion job for a document version'
);

select throws_ok(
  $$ insert into public.document_chunks (
       owner_id, exam_id, exam_context_id, source_document_id,
       document_version, chunk_index, text_content, content_hash
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 1, 0,
       'Duplicate chunk', 'sha256:duplicate-chunk'
     ) $$,
  '23505', null, 'retries cannot duplicate a chunk position'
);

select throws_ok(
  $$ insert into public.chunk_embeddings (
       owner_id, exam_id, exam_context_id, chunk_id, embedding, model, model_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa3001',
       array_fill(1.0::real, array[768])::extensions.vector,
       'fixture-embedding', 'v1'
     ) $$,
  '23505', null, 'retries cannot duplicate an embedding model version'
);

select lives_ok(
  $$ insert into public.playback_sources (
       id, owner_id, exam_context_id, exam_id, source_document_id, title,
       text_content, content_hash, extraction_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa5001',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001', 'Read-aloud notes',
       'Legality is a foundational principle of public administration.',
       'sha256:playback-a-v1', 'extractor-1'
     ) $$,
  'an owner can create authorized playback text'
);

select lives_ok(
  $$ insert into public.playback_segments (
       owner_id, exam_context_id, exam_id, playback_source_id, segment_index,
       text_content, start_offset, end_offset, start_seconds, end_seconds
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa5001', 0,
       'Legality is a foundational principle of public administration.',
       0, 65, 0, 4.25
     ) $$,
  'playback text can retain synchronized segment timing'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","role":"authenticated"}';

select is((select count(*)::int from public.source_documents), 0, 'another owner cannot read private source documents');
select is((select count(*)::int from public.playback_sources), 0, 'another owner cannot read private playback sources');

reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select count(*) from public.source_documents $$, '42501', null, 'anonymous users cannot read source documents');

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select is((select count(*)::int from public.baseline_sources), 2, 'baseline sources remain catalog data, not user-owned documents');

reset role;
set local role service_role;

select lives_ok(
  $$ insert into public.baseline_chunks (
       id, exam_id, baseline_source_id, document_version, chunk_index,
       text_content, content_hash, source_location
     ) select
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa6001', exam_id, id, content_version, 0,
       'Baseline administrative law fixture.', 'sha256:baseline-chunk-a', '{"page":1}'
       from public.baseline_sources
       where source_key = 'administrative-law-basics'
  $$,
  'service role can index a platform baseline chunk'
);

select lives_ok(
  $$ insert into public.baseline_chunk_embeddings (
       id, exam_id, chunk_id, embedding, model, model_version
     ) values (
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa7001',
       '11111111-1111-4111-8111-111111111111',
       'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa6001',
       array_fill(1.0::real, array[768])::extensions.vector,
       'fixture-embedding', 'v1'
     ) $$,
  'service role can index a platform baseline vector'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';
select is((select count(*)::int from public.baseline_chunks), 1, 'authenticated users can read baseline chunks without owning them');

reset role;
set local role service_role;
select is((select count(*)::int from pg_indexes where indexname = 'chunk_embeddings_embedding_hnsw_idx'), 1, 'embeddings have an HNSW cosine index');
select is((select count(*)::int from pg_indexes where indexname = 'ingestion_jobs_owner_status_retry_idx'), 1, 'jobs have a retry lookup index');
select is((select count(*)::int from pg_indexes where indexname = 'playback_segments_source_idx'), 1, 'playback segments have an ordered source index');

delete from public.user_exam_contexts where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001';
select is((select count(*)::int from public.source_documents where owner_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'), 0, 'deleting an exam context cascades to source documents');
select is((select count(*)::int from public.document_chunks where owner_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'), 0, 'deleting an exam context cascades to chunks');
select is((select count(*)::int from public.playback_sources where owner_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'), 0, 'deleting an exam context cascades to playback text');

select * from finish();

rollback;

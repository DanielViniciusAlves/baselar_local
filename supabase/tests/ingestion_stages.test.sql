begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();
select has_function('public', 'claim_extraction_dispatch', array['uuid','integer'], 'dispatch claim is authoritative');
select has_function('public', 'report_extraction_outcome', array['uuid','uuid','uuid','uuid','text','text'], 'outcome verifies persisted extraction');
select ok(not has_function_privilege('authenticated', 'public.claim_extraction_dispatch(uuid,integer)', 'EXECUTE'), 'browser cannot claim work');
insert into auth.users(id,email,aud,role) values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','stages@example.com','authenticated','authenticated');
insert into public.user_exam_contexts(id,owner_id,exam_id) values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111');
insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,format,content_hash,storage_path) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1001','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','Lifecycle PDF','pdf','sha256:source','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/source.pdf');
insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1001',1);
create temporary table claims(dispatch_id uuid, claim jsonb);
insert into claims(dispatch_id) select public.create_ingestion_dispatch('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001','native-release','sha256:'||repeat('a',64));
select is((select count(*)::integer from private.ingestion_dispatch_outbox where dispatch_id=(select dispatch_id from claims)),1,
 'creating extraction work creates one durable delivery intent');
select is((select public.create_ingestion_dispatch('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001','native-release','sha256:'||repeat('a',64)))::text,
 (select dispatch_id::text from claims),'recreating extraction work reuses its dispatch identity');
create temporary table outbox_claim(claim jsonb);
insert into outbox_claim select public.claim_ingestion_dispatch_outbox(20,60);
select is((select claim->>'stage' from outbox_claim where claim->>'dispatch_id'=(select dispatch_id::text from claims)),
 'extraction','outbox delivery exposes only the stage and dispatch identity');
select lives_ok($q$select public.complete_ingestion_dispatch_outbox(
 (select (claim->>'id')::uuid from outbox_claim where claim->>'dispatch_id'=(select dispatch_id::text from claims)),
 (select (claim->>'lease_token')::uuid from outbox_claim where claim->>'dispatch_id'=(select dispatch_id::text from claims)))$q$,
 'successful queue publication acknowledges the delivery lease');
update claims set claim=public.claim_extraction_dispatch(dispatch_id);
select is((select claim->>'kind' from claims),'work','eligible dispatch acquires a lease');
select is((select public.claim_extraction_dispatch(dispatch_id)->>'kind' from claims),'skip','duplicate claim cannot conflict');
select throws_ok($q$select public.complete_ingestion_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001',(select (claim->>'lease_token')::uuid from claims))$q$,
 '23514','verified indexing completion is required','coarse completion cannot publish ready');
select throws_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb9999','sha256:forged') from claims$q$,
 '23514','persisted extraction does not match execution','forged success cannot advance extraction');
select lives_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 null,null,'invalid-page-range') from claims$q$,'worker failure records a safe category');
select is((select failure_category from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001'),'extraction-failed','range failure maps to safe extraction error');
select is((select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 null,null,'invalid-page-range')->>'duplicate' from claims),'true','identical failed outcome is idempotent');
select throws_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 null,null,'timeout') from claims$q$,'40001','conflicting outcome','conflicting failed outcome cannot overwrite result');
-- Expired executions and terminal removal are checked independently of payload validity.
update public.ingestion_jobs set next_retry_at=null where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001';
set local request.jwt.claim.sub='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
select public.retry_ingestion_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001');
update claims set claim=public.claim_extraction_dispatch(dispatch_id);
update private.ingestion_executions set lease_expires_at=clock_timestamp()-interval '1 second' where id=(select (claim->>'execution_id')::uuid from claims);
select throws_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 null,null,'timeout') from claims$q$,'40001','execution lease is no longer current','expired execution cannot fail current ingestion');
select public.remove_ingestion_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2001');
select is((select public.claim_extraction_dispatch(dispatch_id)->>'kind' from claims),'skip','removed source cannot be reclaimed');
select throws_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 null,null,'timeout') from claims$q$,'40001','execution unavailable','removed source rejects outcomes');
-- Fixture a durable full result, then drive only the public outcome/indexing RPCs.
insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,format,content_hash,storage_path) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','Indexing PDF','pdf','sha256:'||repeat('b',64),'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/index.pdf');
insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002',1);
update public.ingestion_jobs set max_attempts=1 where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002';
delete from claims;
insert into claims(dispatch_id) select public.create_ingestion_dispatch('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002','native-release','sha256:'||repeat('a',64));
update claims set claim=public.claim_extraction_dispatch(dispatch_id);
insert into public.extraction_snapshots(id,owner_id,source_document_id,document_version,schema_version,extractor_release,source_hash,options_hash,result_hash,coverage,page_count,diagnostics,canonical_result,dispatch_id,execution_id,lease_token)
 select 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002',1,'3','native-release',
 'sha256:'||repeat('b',64),'sha256:'||repeat('a',64),'sha256:'||repeat('c',64),'{"kind":"full","page_start":1,"page_end":1}',1,'{}','{}',
 dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid from claims;
insert into private.extraction_receipts select (claim->>'execution_id')::uuid,dispatch_id,(claim->>'lease_token')::uuid,
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','sha256:'||repeat('c',64) from claims;
insert into public.extraction_chunks(snapshot_id,owner_id,id,ordinal,page_start,page_end,native) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','native-1',0,1,1,
 '{"id":"native-1","text":"Native study passage","content_hash":"native-hash","metadata":{"element_ids":["el-1"],"bboxes":[[1,0,0,20,20]]}}');
select lives_ok($q$select public.reconcile_extraction_outcome(dispatch_id) from claims$q$,'durable receipt permits recovery of a missed outcome');
select is((select status||':'||stage from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002'),
 'processing:indexing','extraction completion does not imply ready');
select is((select count(*)::integer from private.ingestion_dispatch_outbox where job_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002' and stage='indexing'),1,
 'verified extraction creates one durable indexing delivery intent');
select is((select attempt_count from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002'),0,'indexing receives an independent stage attempt budget');
select is((select active_snapshot_id::text from public.source_documents where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002'),
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','verified full result is readable before embeddings');
update claims set claim=public.claim_indexing_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002');
update claims set dispatch_id=(claim->>'dispatch_id')::uuid;
select is((select claim->>'kind' from claims),'work','max-attempts-one extraction still permits the first indexing claim');
-- Permit a second indexing attempt for the failure/retry scenario below.
update public.ingestion_jobs set max_attempts=2 where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002';
select throws_ok($q$select public.complete_indexing_job(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'fixture','v1','[]') from claims$q$,'23514','complete native chunk vector set is required','incomplete vector set cannot publish ready');
-- Exercise empty and blank native sets before allowing the valid fixture to publish.
create temporary table saved_native_chunks as select * from public.extraction_chunks;
delete from public.extraction_chunks;
select throws_ok($q$select public.complete_indexing_job(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'fixture','v1','[]') from claims$q$,'23514','complete native chunk vector set is required','zero chunks cannot publish ready');
insert into public.extraction_chunks
select snapshot_id,owner_id,id,ordinal,page_start,page_end,jsonb_set(native,'{text}',to_jsonb(E' \n\t'::text)) from saved_native_chunks;
select throws_ok($q$select public.complete_indexing_job(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'fixture','v1',jsonb_build_array(jsonb_build_object('native_chunk_id','native-1','embedding',
 (select jsonb_agg(case when i=1 then 1 else 0 end) from generate_series(1,768) i)))) from claims$q$,
 '23514','complete native chunk vector set is required','whitespace-only chunks cannot publish ready');
delete from public.extraction_chunks;
insert into public.extraction_chunks select * from saved_native_chunks;
select is((select count(*)::integer from public.document_chunks where source_document_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002'),0,'rejected sets publish no passages');
select lives_ok($q$select public.fail_indexing_job(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid) from claims$q$,
 'indexing failure is independently recorded');
select is((select active_snapshot_id::text from public.source_documents where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002'),
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','index failure preserves readable extraction');
update public.ingestion_jobs set next_retry_at=null where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002';
select public.retry_ingestion_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002');
update claims set claim=public.claim_indexing_job('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002');
update claims set dispatch_id=(claim->>'dispatch_id')::uuid;
select is((select claim->>'snapshot_id' from claims),'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3002','indexing retry reuses full result without extraction');
select lives_ok($q$select public.complete_indexing_job(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'fixture','v1',jsonb_build_array(jsonb_build_object('native_chunk_id','native-1','embedding',
 (select jsonb_agg(case when i=1 then 1 else 0 end) from generate_series(1,768) i)))) from claims$q$,'complete vectors atomically publish ready');
select is((select status||':'||stage from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2002'),'ready:complete','only completed indexing reaches ready');
select is((select count(*)::integer from public.document_chunks c join public.chunk_embeddings e on e.chunk_id=c.id where c.source_document_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1002'),1,'ready includes durable native chunk and vector');

-- An outbox lease that expires after its delivery budget fails the queued stage.
insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,filename,format,mime_type,file_size,content_hash,storage_path) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1004','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','Budget PDF','budget.pdf','pdf','application/pdf',100,'sha256:'||repeat('f',64),'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/budget.pdf');
insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version,dispatch_extractor_release,dispatch_options_hash) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2004','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1004',1,'native-release','sha256:'||repeat('a',64));
create temporary table budget_dispatch(dispatch_id uuid);
insert into budget_dispatch select public.create_ingestion_dispatch('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2004','native-release','sha256:'||repeat('a',64));
update private.ingestion_dispatch_outbox
   set status='leased', attempts=5, lease_token=gen_random_uuid(), lease_expires_at=clock_timestamp()-interval '1 second'
 where dispatch_id=(select dispatch_id from budget_dispatch);
select public.claim_ingestion_dispatch_outbox(20,60);
select is((select status from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2004'),
 'failed','an exhausted delivery lease fails the queued stage safely');

-- Bounded extraction is a terminal execution, but remains separate from the
-- full-ingestion publication and indexing stages.
insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,format,content_hash,storage_path) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1003','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','Window PDF','pdf','sha256:'||repeat('d',64),'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/window.pdf');
insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2003','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb0001',
 '11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1003',1);
insert into private.ingestion_dispatches(id,job_id,stage,source_document_id,document_version,source_hash,
 schema_version,extractor_release,options_hash,page_selection) values (
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb4003','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2003','extraction','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1003',1,
 'sha256:'||repeat('d',64),'3','native-release','sha256:'||repeat('a',64),
 '{"kind":"window","page_start":1,"page_end":1}');
delete from claims;
insert into claims(dispatch_id) values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb4003');
update claims set claim=public.claim_extraction_dispatch(dispatch_id);
insert into public.extraction_snapshots(id,owner_id,source_document_id,document_version,schema_version,extractor_release,source_hash,options_hash,result_hash,coverage,page_count,diagnostics,canonical_result,dispatch_id,execution_id,lease_token)
 select 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3003','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1003',1,'3','native-release',
 'sha256:'||repeat('d',64),'sha256:'||repeat('a',64),'sha256:'||repeat('e',64),'{"kind":"window","page_start":1,"page_end":1}',1,'{}','{}',
 dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid from claims;
insert into private.extraction_receipts select (claim->>'execution_id')::uuid,dispatch_id,(claim->>'lease_token')::uuid,
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3003','sha256:'||repeat('e',64) from claims;
select lives_ok($q$select public.report_extraction_outcome(dispatch_id,(claim->>'execution_id')::uuid,(claim->>'lease_token')::uuid,
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb3003','sha256:'||repeat('e',64)) from claims$q$,'bounded extraction completion is accepted');
select is((select status||':'||stage from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2003'),
 'processing:extraction','bounded extraction does not publish or advance the job');
select is((select lease_token is null and lease_expires_at is null from public.ingestion_jobs where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb2003'),
 true,'bounded extraction releases its lease for a later full dispatch');
select is((select active_snapshot_id is null from public.source_documents where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbb1003'),
 true,'bounded extraction does not publish a reader snapshot');
select * from finish();
rollback;

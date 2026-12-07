begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();
grant baselar_extractor_writer to postgres;
grant usage on schema extensions to baselar_extractor_writer;

select ok(has_function_privilege('baselar_extractor_writer','public.write_extraction_snapshot(jsonb)','execute'), 'writer can execute native schema 3 RPC');
select ok(not has_table_privilege('baselar_extractor_writer','public.extraction_snapshots','INSERT') and not has_table_privilege('baselar_extractor_writer','public.source_documents','SELECT'), 'writer has no direct table access');
select ok(not has_table_privilege('service_role','public.extraction_snapshots','INSERT') and has_table_privilege('service_role','public.extraction_chunks','SELECT'), 'service can read native chunks but cannot bypass writer');
select ok(not has_table_privilege('authenticated','public.extraction_elements','SELECT'), 'browser cannot query native elements');
select ok(to_regprocedure('public.write_extraction_snapshot(uuid,integer,text,text,text,text,jsonb,jsonb)') is null, 'legacy write API removed');

insert into auth.users(id,email,aud,role) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','native-snapshot@example.test','authenticated','authenticated');
insert into public.user_exam_contexts(id,owner_id,exam_id) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111');
insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,format,content_hash,storage_path,origin) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001','11111111-1111-4111-8111-111111111111','Native fixture','pdf','sha256:'||repeat('a',64),'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/native.pdf','user_upload');
insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001',1);

-- Known native fixture. Canonical bytes are evidence for this fixture, not a Python encoder replacement.
do $$ declare claim jsonb; payload jsonb; immutable jsonb; dispatch uuid; begin
  dispatch := public.create_ingestion_dispatch('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa2001','2.2.0','sha256:'||repeat('b',64));
  claim := public.claim_extraction_dispatch(dispatch);
  immutable := jsonb_build_object('document_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001','document_version',1,'schema_version','3','extractor_release','2.2.0','source_hash','sha256:'||repeat('a',64),'option_hash','sha256:'||repeat('b',64), 'content', '{"page_count":1,"coverage":{"kind":"full","page_start":1,"page_end":1},"elements":[{"id":"e1","page":1,"box":0,"boxclass":"text","text":"Body","bbox":[1,2,30,40],"is_header_footer":false},{"id":"h1","page":1,"box":1,"boxclass":"text","text":"Header","bbox":[1,1,30,2],"is_header_footer":true}],"chunks":[{"id":"c1","text":"Body","content_hash":"1111111111111111111111111111111111111111111111111111111111111111","metadata":{"page_start":1,"page_end":1,"element_ids":["e1"],"bboxes":[[1,1,2,30,40]],"ocr":false}}],"diagnostics":{"page_count":1,"element_count":2,"chunk_count":1}}'::jsonb);
  payload := immutable || jsonb_build_object('dispatch_id',dispatch,'execution_id',claim->>'execution_id','lease_token',claim->>'lease_token','canonical_result',immutable::text,'result_hash','sha256:'||encode(extensions.digest(convert_to(immutable::text,'UTF8'),'sha256'),'hex'));
  perform set_config('test.native_payload',payload::text,true);
end $$;
set local role baselar_extractor_writer;
select lives_ok($$select public.write_extraction_snapshot(current_setting('test.native_payload')::jsonb)$$,'actual native payload accepted through restricted writer');
select lives_ok($$select public.write_extraction_snapshot(current_setting('test.native_payload')::jsonb)$$,'same lease and content write is idempotent');
select throws_ok($$select public.write_extraction_snapshot(jsonb_set(current_setting('test.native_payload')::jsonb,'{result_hash}',to_jsonb('sha256:'||repeat('0',64))))$$,'22023','invalid immutable extraction result','forged result hash rejected independently');
select throws_ok($$select public.write_extraction_snapshot(jsonb_set(current_setting('test.native_payload')::jsonb,'{content,page_count}','2'))$$,'22023','invalid immutable extraction result','canonical evidence cannot hide modified content');
reset role;
-- Mutating evidence and recomputing the hash still cannot bypass coverage/claim checks.
do $$ declare payload jsonb; immutable jsonb; begin
  payload := current_setting('test.native_payload')::jsonb;
  immutable := jsonb_set(payload - array['dispatch_id','execution_id','lease_token','result_hash','canonical_result'],'{content,coverage,page_end}','2');
  payload := immutable || (payload - array['document_id','document_version','schema_version','extractor_release','source_hash','option_hash','content','result_hash','canonical_result']) || jsonb_build_object('canonical_result',immutable::text,'result_hash','sha256:'||encode(extensions.digest(convert_to(immutable::text,'UTF8'),'sha256'),'hex'));
  perform set_config('test.invalid_bounds',payload::text,true);
end $$;
set local role baselar_extractor_writer;
select throws_ok($$select public.write_extraction_snapshot(current_setting('test.invalid_bounds')::jsonb)$$,'22023','invalid extraction bounds','out-of-document coverage rejected at persistence boundary');
reset role;
select is((select count(*)::int from public.extraction_snapshots where source_document_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001'),1,'duplicate write creates one immutable result');
select is((select count(*)::int from private.extraction_receipts where execution_id=(current_setting('test.native_payload')::jsonb->>'execution_id')::uuid),1,'committed unreported result has durable receipt');
select is((select native->>'text' from public.extraction_elements where id='h1'),'Header','native headers retained');
select ok((select active_snapshot_id is null from public.source_documents where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001'),'writer does not publish before verified outcome');
update private.ingestion_executions set lease_expires_at=clock_timestamp()-interval '1 second' where id=(current_setting('test.native_payload')::jsonb->>'execution_id')::uuid;
set local role baselar_extractor_writer;
select throws_ok($$select public.write_extraction_snapshot(current_setting('test.native_payload')::jsonb)$$,'40001','extraction lease is no longer writable','expired execution cannot repeat a successful write');
reset role;
update public.source_documents set status='removed' where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001';
set local role baselar_extractor_writer;
select throws_ok($$select public.write_extraction_snapshot(current_setting('test.native_payload')::jsonb)$$,'40001','extraction lease is no longer writable','removed source cannot be restored');
reset role;
select is((select count(*)::int from public.extraction_snapshots where source_document_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001'),0,'removal deletes native results');
select * from finish();
rollback;

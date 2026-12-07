-- Indexing is independently leased and always reuses the verified full result.
create or replace function public.claim_indexing_job(p_job_id uuid,p_lease_seconds integer default 300)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_job public.ingestion_jobs; v_doc public.source_documents; v_snapshot public.extraction_snapshots;
 v_dispatch_id uuid; v_exec private.ingestion_executions;
begin
 if p_lease_seconds is null or p_lease_seconds not between 1 and 3600 then
  raise exception 'invalid lease duration' using errcode='22023';
 end if;
 select d.* into v_doc from public.source_documents d join public.ingestion_jobs j on j.source_document_id=d.id
  where j.id=p_job_id for update of d;
 select * into v_job from public.ingestion_jobs where id=p_job_id for update;
 if v_job.id is null or v_doc.status='removed' or v_job.stage<>'indexing'
  or v_job.status not in ('processing','queued') or v_job.attempt_count>=v_job.max_attempts
  or v_job.next_retry_at>clock_timestamp()
  or (v_job.lease_token is not null and v_job.lease_expires_at>clock_timestamp()) then
  return jsonb_build_object('kind','skip','reason','ineligible');
 end if;
 select * into v_snapshot from public.extraction_snapshots where id=v_job.extraction_snapshot_id
  and source_document_id=v_doc.id and document_version=v_doc.content_version and source_hash=v_doc.content_hash
  and schema_version='3' and coverage->>'kind'='full' and coverage->>'page_start'='1'
  and coverage->>'page_end'=page_count::text;
 if not found then raise exception 'verified full extraction is unavailable' using errcode='23514'; end if;
 insert into private.ingestion_dispatches(job_id,stage,source_document_id,document_version,source_hash,
  schema_version,extractor_release,options_hash,page_selection)
 values(v_job.id,'indexing',v_doc.id,v_doc.content_version,v_doc.content_hash,'3',v_snapshot.extractor_release,
  v_snapshot.options_hash,'{"kind":"full"}') returning id into v_dispatch_id;
 insert into private.ingestion_executions(dispatch_id,lease_expires_at)
 values(v_dispatch_id,clock_timestamp()+make_interval(secs=>p_lease_seconds)) returning * into v_exec;
 update public.ingestion_jobs set status='processing',attempt_count=attempt_count+1,
  lease_token=v_exec.lease_token,lease_expires_at=v_exec.lease_expires_at where id=v_job.id;
 update public.source_documents set status='processing' where id=v_doc.id;
 return jsonb_build_object('kind','work','dispatch_id',v_dispatch_id,'execution_id',v_exec.id,
  'lease_token',v_exec.lease_token,'lease_expires_at',v_exec.lease_expires_at,'snapshot_id',v_snapshot.id);
end $$;

create or replace function public.complete_indexing_job(p_dispatch_id uuid,p_execution_id uuid,p_lease_token uuid,
 p_model text,p_model_version text,p_vectors jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_dispatch private.ingestion_dispatches; v_exec private.ingestion_executions;
 v_job public.ingestion_jobs; v_doc public.source_documents; v_chunk public.extraction_chunks;
 v_vector jsonb; v_chunk_id uuid; v_count integer; v_completion_hash text;
begin
 select * into v_dispatch from private.ingestion_dispatches where id=p_dispatch_id and stage='indexing';
 if not found then raise exception 'execution unavailable' using errcode='40001'; end if;
 select * into v_doc from public.source_documents where id=v_dispatch.source_document_id for update;
 select * into v_job from public.ingestion_jobs where id=v_dispatch.job_id for update;
 select * into v_exec from private.ingestion_executions where id=p_execution_id and dispatch_id=p_dispatch_id for update;
 if v_exec.id is null or v_exec.lease_token is distinct from p_lease_token or v_doc.status='removed' or v_job.status='removed'
  or v_doc.content_version<>v_dispatch.document_version or v_doc.content_hash<>v_dispatch.source_hash then
  raise exception 'execution unavailable' using errcode='40001';
 end if;
 if p_model is null or length(trim(p_model))=0 or p_model_version is null or length(trim(p_model_version))=0
  or jsonb_typeof(p_vectors) is distinct from 'array' then
  raise exception 'invalid indexing result' using errcode='22023';
 end if;
 v_completion_hash:='sha256:'||encode(extensions.digest(convert_to(jsonb_build_object('model',p_model,
  'version',p_model_version,'vectors',p_vectors)::text,'UTF8'),'sha256'),'hex');
 if v_exec.status='succeeded' and v_exec.result_hash=v_completion_hash then
  return jsonb_build_object('kind','accepted','duplicate',true);
 end if;
 if v_exec.status<>'processing' or v_exec.lease_expires_at<=clock_timestamp()
  or v_job.lease_token is distinct from p_lease_token or v_job.lease_expires_at<=clock_timestamp()
  or v_job.status<>'processing' or v_job.stage<>'indexing' then
  raise exception 'execution lease is no longer current' using errcode='40001';
 end if;
 if not exists(select 1 from public.extraction_snapshots where id=v_job.extraction_snapshot_id
  and source_document_id=v_doc.id and document_version=v_doc.content_version and source_hash=v_doc.content_hash
  and coverage->>'kind'='full') then
  raise exception 'verified full extraction is unavailable' using errcode='23514';
 end if;
 select count(*) into v_count from public.extraction_chunks where snapshot_id=v_job.extraction_snapshot_id;
 if jsonb_array_length(p_vectors)<>v_count or
  (select count(distinct value->>'native_chunk_id') from jsonb_array_elements(p_vectors))<>v_count or
  exists(select 1 from jsonb_array_elements(p_vectors) v where not exists(
   select 1 from public.extraction_chunks c where c.snapshot_id=v_job.extraction_snapshot_id and c.id=v->>'native_chunk_id')) then
  raise exception 'complete native chunk vector set is required' using errcode='23514';
 end if;
 -- Replacement is atomic. No caller-provided text or provenance is accepted.
 delete from public.document_chunks where source_document_id=v_doc.id and document_version=v_doc.content_version;
 for v_chunk in select * from public.extraction_chunks where snapshot_id=v_job.extraction_snapshot_id order by ordinal loop
  select value into v_vector from jsonb_array_elements(p_vectors) where value->>'native_chunk_id'=v_chunk.id;
  if jsonb_typeof(v_vector->'embedding') is distinct from 'array' or jsonb_array_length(v_vector->'embedding')<>768 then
   raise exception 'embedding dimension must be 768' using errcode='22023';
  end if;
  if coalesce(v_vector->>'input_version','native-context-v1') <> 'native-context-v1'
   or coalesce(v_vector->>'input_hash','') !~ '^$|^sha256:[0-9a-f]{64}$' then
   raise exception 'invalid embedding input metadata' using errcode='22023';
  end if;
  if extensions.vector_norm((v_vector->'embedding')::text::extensions.vector(768))=0 then
   raise exception 'embedding must have nonzero magnitude' using errcode='22023';
  end if;
  insert into public.document_chunks(owner_id,exam_id,exam_context_id,source_document_id,document_version,
   chunk_index,text_content,content_hash,source_location)
  values(v_doc.owner_id,v_doc.exam_id,v_doc.exam_context_id,v_doc.id,v_doc.content_version,v_chunk.ordinal,
   v_chunk.native->>'text',v_chunk.native->>'content_hash',jsonb_build_object('snapshot_id',v_job.extraction_snapshot_id,
    'native_chunk_id',v_chunk.id,'page_start',v_chunk.page_start,'page_end',v_chunk.page_end,'metadata',v_chunk.native->'metadata'))
  returning id into v_chunk_id;
  insert into public.chunk_embeddings(owner_id,exam_id,exam_context_id,chunk_id,embedding,model,model_version,
   embedding_input_version,embedding_input_hash)
  values(v_doc.owner_id,v_doc.exam_id,v_doc.exam_context_id,v_chunk_id,
   (v_vector->'embedding')::text::extensions.vector(768),p_model,p_model_version,
   coalesce(v_vector->>'input_version','native-context-v1'),coalesce(v_vector->>'input_hash',''));
 end loop;
 if (select count(*) from public.document_chunks c join public.chunk_embeddings e on e.chunk_id=c.id
  where c.source_document_id=v_doc.id and c.document_version=v_doc.content_version
  and e.model=p_model and e.model_version=p_model_version)<>v_count then
  raise exception 'complete durable indexing result is required' using errcode='23514';
 end if;
 update private.ingestion_executions set status='succeeded',snapshot_id=v_job.extraction_snapshot_id,
  result_hash=v_completion_hash,finished_at=clock_timestamp() where id=v_exec.id;
 update public.ingestion_jobs set status='ready',stage='complete',lease_token=null,lease_expires_at=null,
  finished_at=clock_timestamp(),last_error=null,failure_category=null,failure_message=null,
  embedding_model=p_model,embedding_model_version=p_model_version where id=v_job.id;
 update public.source_documents set status='ready' where id=v_doc.id;
 return jsonb_build_object('kind','accepted','duplicate',false);
end $$;

create or replace function public.fail_indexing_job(p_dispatch_id uuid,p_execution_id uuid,p_lease_token uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_dispatch private.ingestion_dispatches; v_exec private.ingestion_executions;
begin
 select * into v_dispatch from private.ingestion_dispatches where id=p_dispatch_id and stage='indexing';
 if not found then raise exception 'execution unavailable' using errcode='40001'; end if;
 perform 1 from public.source_documents where id=v_dispatch.source_document_id and status<>'removed' for update;
 if not found then raise exception 'execution unavailable' using errcode='40001'; end if;
 perform 1 from public.ingestion_jobs where id=v_dispatch.job_id for update;
 select * into v_exec from private.ingestion_executions where id=p_execution_id and dispatch_id=p_dispatch_id for update;
 if v_exec.id is null or v_exec.lease_token is distinct from p_lease_token then
  raise exception 'execution lease is no longer current' using errcode='40001';
 end if;
 if v_exec.status='failed' then return jsonb_build_object('kind','accepted','duplicate',true); end if;
 if v_exec.status<>'processing' or v_exec.lease_expires_at<=clock_timestamp() then
  raise exception 'execution lease is no longer current' using errcode='40001';
 end if;
 perform public.fail_ingestion_job(v_dispatch.job_id,p_lease_token,'embedding-failed');
 update private.ingestion_executions set status='failed',failure_category='embedding-failed',finished_at=clock_timestamp() where id=v_exec.id;
 return jsonb_build_object('kind','accepted','duplicate',false);
end $$;
revoke all on function public.claim_indexing_job(uuid,integer),
 public.complete_indexing_job(uuid,uuid,uuid,text,text,jsonb),public.fail_indexing_job(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.claim_indexing_job(uuid,integer),
 public.complete_indexing_job(uuid,uuid,uuid,text,text,jsonb),public.fail_indexing_job(uuid,uuid,uuid) to service_role;
do $$ begin
 if not exists (select 1 from pg_roles where rolname='baselar_indexing_writer') then
  create role baselar_indexing_writer login;
 end if;
end $$;
grant execute on function public.claim_indexing_job(uuid,integer),
 public.complete_indexing_job(uuid,uuid,uuid,text,text,jsonb),public.fail_indexing_job(uuid,uuid,uuid)
 to baselar_indexing_writer;

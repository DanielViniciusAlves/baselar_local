-- Dispatch and execution identities are private control-plane records. Launch
-- delivery is deliberately separate from extraction completion (#59/#60).
alter table public.ingestion_jobs
  add column stage text not null default 'extraction' check (stage in ('extraction', 'indexing', 'complete')),
  add column extraction_snapshot_id uuid;

create table private.ingestion_dispatches (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.ingestion_jobs(id) on delete cascade,
  stage text not null check (stage in ('extraction', 'indexing')),
  source_document_id uuid not null references public.source_documents(id) on delete cascade,
  document_version integer not null,
  source_hash text not null,
  schema_version text not null check (schema_version = '3'),
  extractor_release text not null check (length(trim(extractor_release)) between 1 and 128),
  options_hash text not null check (options_hash ~ '^sha256:[0-9a-f]{64}$'),
  page_selection jsonb not null,
  created_at timestamptz not null default now(),
  check (page_selection = '{"kind":"full"}'::jsonb or (
    page_selection->>'kind' = 'window'
    and jsonb_typeof(page_selection->'page_start') = 'number'
    and jsonb_typeof(page_selection->'page_end') = 'number'
    and (page_selection->>'page_start')::integer > 0
    and (page_selection->>'page_end')::integer >= (page_selection->>'page_start')::integer
    and (page_selection->>'page_end')::integer - (page_selection->>'page_start')::integer < 10))
);
create table private.ingestion_executions (
  id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references private.ingestion_dispatches(id) on delete cascade,
  lease_token uuid not null default gen_random_uuid(),
  lease_expires_at timestamptz not null,
  status text not null default 'processing' check (status in ('processing', 'succeeded', 'failed')),
  snapshot_id uuid,
  result_hash text,
  failure_category text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index ingestion_executions_dispatch_idx on private.ingestion_executions(dispatch_id, created_at desc);
revoke all on private.ingestion_dispatches, private.ingestion_executions from public, anon, authenticated, service_role;

create or replace function public.create_ingestion_dispatch(
  p_job_id uuid, p_extractor_release text, p_options_hash text,
  p_page_selection jsonb default '{"kind":"full"}'::jsonb
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_job public.ingestion_jobs; v_doc public.source_documents; v_id uuid;
begin
  select d.* into v_doc from public.source_documents d join public.ingestion_jobs j
    on j.source_document_id=d.id where j.id=p_job_id for update of d;
  select * into v_job from public.ingestion_jobs where id=p_job_id for update;
  if v_job.id is null or v_doc.status='removed' or v_job.status='removed'
    or v_doc.content_version<>v_job.document_version or v_doc.format<>'pdf'
    or v_job.stage<>'extraction' or v_job.status not in ('queued','processing') then
    raise exception 'work is not dispatchable' using errcode='23514';
  end if;
  -- This API creates full-ingestion work only. Explicit bounded work uses a
  -- separate future authorization boundary; identifiers from queues cannot select pages.
  if p_page_selection is distinct from '{"kind":"full"}'::jsonb then
    raise exception 'ingestion requires full coverage' using errcode='22023';
  end if;
  insert into private.ingestion_dispatches(job_id,stage,source_document_id,document_version,
    source_hash,schema_version,extractor_release,options_hash,page_selection)
  values(v_job.id,'extraction',v_doc.id,v_doc.content_version,v_doc.content_hash,'3',
    p_extractor_release,p_options_hash,p_page_selection) returning id into v_id;
  return v_id;
end $$;

create or replace function public.claim_extraction_dispatch(p_dispatch_id uuid,p_lease_seconds integer default 300)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_dispatch private.ingestion_dispatches; v_job public.ingestion_jobs;
  v_doc public.source_documents; v_exec private.ingestion_executions;
begin
  if p_lease_seconds is null or p_lease_seconds not between 1 and 3600 then
    raise exception 'invalid lease duration' using errcode='22023';
  end if;
  select * into v_dispatch from private.ingestion_dispatches where id=p_dispatch_id;
  if not found then return jsonb_build_object('kind','skip','reason','unavailable'); end if;
  select * into v_doc from public.source_documents where id=v_dispatch.source_document_id for update;
  select * into v_job from public.ingestion_jobs where id=v_dispatch.job_id for update;
  if v_doc.status='removed' or v_job.status not in ('queued','processing')
    or v_doc.content_version<>v_dispatch.document_version or v_doc.content_hash<>v_dispatch.source_hash
    or v_job.stage<>'extraction' or v_dispatch.stage<>'extraction'
    or v_job.attempt_count>=v_job.max_attempts
    or v_job.next_retry_at>clock_timestamp()
    or (v_job.status='processing' and v_job.lease_expires_at>clock_timestamp()) then
    return jsonb_build_object('kind','skip','reason','ineligible');
  end if;
  -- A committed result is available for explicit reconciliation; an expired
  -- execution cannot silently replace it or publish readiness.
  if exists(select 1 from private.ingestion_executions where dispatch_id=p_dispatch_id and status='succeeded') then
    return jsonb_build_object('kind','skip','reason','completed');
  end if;
  insert into private.ingestion_executions(dispatch_id,lease_expires_at)
    values(p_dispatch_id,clock_timestamp()+make_interval(secs=>p_lease_seconds)) returning * into v_exec;
  update public.ingestion_jobs set status='processing',attempt_count=attempt_count+1,
    lease_token=v_exec.lease_token,lease_expires_at=v_exec.lease_expires_at,started_at=clock_timestamp(),finished_at=null
    where id=v_job.id;
  update public.source_documents set status='processing' where id=v_doc.id;
  return jsonb_build_object('kind','work','dispatch_id',v_dispatch.id,'execution_id',v_exec.id,
    'lease_token',v_exec.lease_token,'lease_expires_at',v_exec.lease_expires_at,
    'document_id',v_doc.id,'document_version',v_doc.content_version,'owner_id',v_doc.owner_id,
    'exam_id',v_doc.exam_id,'exam_context_id',v_doc.exam_context_id,'source_hash',v_doc.content_hash,
    'storage_bucket',v_doc.storage_bucket,'storage_path',v_doc.storage_path,
    'schema_version',v_dispatch.schema_version,'extractor_release',v_dispatch.extractor_release,
    'options_hash',v_dispatch.options_hash,'page_selection',v_dispatch.page_selection);
end $$;

create or replace function public.report_extraction_outcome(
  p_dispatch_id uuid,p_execution_id uuid,p_lease_token uuid,p_snapshot_id uuid default null,
  p_result_hash text default null,p_failure_category text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_dispatch private.ingestion_dispatches; v_exec private.ingestion_executions;
  v_job public.ingestion_jobs; v_doc public.source_documents; v_snapshot public.extraction_snapshots;
  v_category text;
begin
  select * into v_dispatch from private.ingestion_dispatches where id=p_dispatch_id;
  if not found then raise exception 'execution unavailable' using errcode='40001'; end if;
  select * into v_doc from public.source_documents where id=v_dispatch.source_document_id for update;
  select * into v_job from public.ingestion_jobs where id=v_dispatch.job_id for update;
  select * into v_exec from private.ingestion_executions where id=p_execution_id and dispatch_id=p_dispatch_id for update;
  if v_exec.id is null or v_exec.lease_token is distinct from p_lease_token or v_doc.status='removed'
    or v_job.status='removed' or v_doc.content_version<>v_dispatch.document_version
    or v_doc.content_hash<>v_dispatch.source_hash then
    raise exception 'execution unavailable' using errcode='40001';
  end if;
  if v_exec.status<>'processing' then
    if (v_exec.status='succeeded' and p_failure_category is null and v_exec.snapshot_id=p_snapshot_id
      and v_exec.result_hash=p_result_hash) or (v_exec.status='failed' and p_snapshot_id is null
      and p_result_hash is null and v_exec.failure_category=p_failure_category) then
      return jsonb_build_object('kind','accepted','duplicate',true);
    end if;
    raise exception 'conflicting outcome' using errcode='40001';
  end if;
  if v_exec.lease_expires_at<=clock_timestamp() or v_job.lease_token is distinct from p_lease_token
    or v_job.lease_expires_at<=clock_timestamp() or v_job.status<>'processing' then
    raise exception 'execution lease is no longer current' using errcode='40001';
  end if;
  if p_failure_category is not null then
    if p_snapshot_id is not null or p_result_hash is not null or p_failure_category not in (
      'resource-limit','source-hash-mismatch','invalid-pdf','invalid-page-range','password-protected',
      'no-extractable-text','timeout','source-unavailable','persistence-failed','invalid-extraction','work-unavailable','embedding-failed') then
      raise exception 'invalid outcome' using errcode='22023';
    end if;
    v_category:=case when p_failure_category='timeout' then 'dependency-timeout' else 'extraction-failed' end;
    perform public.fail_ingestion_job(v_job.id,p_lease_token,v_category);
    update private.ingestion_executions set status='failed',failure_category=p_failure_category,finished_at=clock_timestamp()
      where id=v_exec.id;
  else
    select * into v_snapshot from public.extraction_snapshots where id=p_snapshot_id;
    -- Dynamic JSON field access permits this migration to precede the schema-3
    -- table extension, without weakening the runtime validation.
    if v_snapshot.id is null or v_snapshot.source_document_id<>v_doc.id
      or v_snapshot.document_version<>v_dispatch.document_version or v_snapshot.source_hash<>v_dispatch.source_hash
      or v_snapshot.schema_version<>v_dispatch.schema_version or v_snapshot.extractor_release<>v_dispatch.extractor_release
      or v_snapshot.result_hash is distinct from p_result_hash
      or to_jsonb(v_snapshot)->>'options_hash' is distinct from v_dispatch.options_hash
      or not exists(select 1 from private.extraction_receipts r where r.execution_id=p_execution_id
        and r.dispatch_id=p_dispatch_id and r.lease_token=p_lease_token and r.snapshot_id=p_snapshot_id and r.result_hash=p_result_hash)
      or (to_jsonb(v_snapshot)->'coverage'->>'kind') is distinct from (v_dispatch.page_selection->>'kind')
      or (v_dispatch.page_selection->>'kind'='window' and to_jsonb(v_snapshot)->'coverage' is distinct from v_dispatch.page_selection)
      or (v_dispatch.page_selection->>'kind'='full' and (
        to_jsonb(v_snapshot)->'coverage'->>'page_start'<>'1'
        or to_jsonb(v_snapshot)->'coverage'->>'page_end' is distinct from v_snapshot.page_count::text)) then
      raise exception 'persisted extraction does not match execution' using errcode='23514';
    end if;
    update private.ingestion_executions set status='succeeded',snapshot_id=p_snapshot_id,
      result_hash=p_result_hash,finished_at=clock_timestamp() where id=v_exec.id;
    if v_dispatch.page_selection->>'kind'='full' then
      update public.source_documents set active_snapshot_id=p_snapshot_id where id=v_doc.id;
      update public.ingestion_jobs set stage='indexing',attempt_count=0,extraction_snapshot_id=p_snapshot_id,
        lease_token=null,lease_expires_at=null where id=v_job.id;
    else
      -- A bounded result is a terminal execution, but it is not the document's
      -- published extraction. Release the lease so a later authorized full
      -- dispatch can claim the same ingestion job without waiting for expiry.
      update public.ingestion_jobs set lease_token=null,lease_expires_at=null
        where id=v_job.id;
    end if;
  end if;
  return jsonb_build_object('kind','accepted','duplicate',false);
end $$;

-- The legacy completion boundary cannot prove chunks/vectors exist. Preserve
-- its signature for old callers, but fail closed instead of publishing ready.
create or replace function public.complete_ingestion_job(p_job_id uuid,p_lease_token uuid)
returns public.ingestion_jobs language plpgsql security definer set search_path='' as $$
begin
  raise exception 'verified indexing completion is required' using errcode='23514';
end $$;
revoke all on function public.claim_ingestion_job(uuid,uuid,integer) from service_role;
revoke all on function public.create_ingestion_dispatch(uuid,text,text,jsonb),
  public.claim_extraction_dispatch(uuid,integer),public.report_extraction_outcome(uuid,uuid,uuid,uuid,text,text)
  from public,anon,authenticated;
grant execute on function public.create_ingestion_dispatch(uuid,text,text,jsonb),
  public.claim_extraction_dispatch(uuid,integer),public.report_extraction_outcome(uuid,uuid,uuid,uuid,text,text)
  to service_role;

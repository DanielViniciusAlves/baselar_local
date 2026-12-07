-- Durable delivery intents keep Postgres authoritative when queue publication
-- fails after a lifecycle transaction commits. Queue payloads contain IDs only.
create table private.ingestion_dispatch_outbox (
  id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references private.ingestion_dispatches(id) on delete cascade,
  job_id uuid not null references public.ingestion_jobs(id) on delete cascade,
  stage text not null check (stage in ('extraction', 'indexing')),
  idempotency_key text not null unique,
  status text not null default 'pending'
    check (status in ('pending', 'leased', 'delivered', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  max_attempts integer not null default 5 check (max_attempts > 0),
  available_at timestamptz not null default now(),
  lease_token uuid,
  lease_expires_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  check ((lease_token is null) = (lease_expires_at is null)),
  unique (dispatch_id)
);

create index ingestion_dispatch_outbox_due_idx
  on private.ingestion_dispatch_outbox (status, available_at, created_at);
create index ingestion_dispatch_outbox_job_idx
  on private.ingestion_dispatch_outbox (job_id, stage, status);

alter table private.ingestion_dispatches
  add constraint ingestion_dispatches_stage_identity_unique
  unique (job_id, stage, document_version, source_hash, page_selection);

insert into private.ingestion_failure_categories (category, safe_message)
values ('dispatch-unavailable', 'Processing could not be scheduled. Retry the document shortly.')
on conflict (category) do nothing;

alter table public.ingestion_jobs
  add column dispatch_extractor_release text,
  add column dispatch_options_hash text,
  add constraint ingestion_jobs_dispatch_contract_check check (
    (dispatch_extractor_release is null and dispatch_options_hash is null)
    or (length(trim(dispatch_extractor_release)) between 1 and 128
        and dispatch_options_hash ~ '^sha256:[0-9a-f]{64}$')
  );

create or replace function private.enqueue_initial_ingestion_dispatch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.dispatch_extractor_release is not null then
    perform public.create_ingestion_dispatch(
      new.id, new.dispatch_extractor_release, new.dispatch_options_hash
    );
  end if;
  return new;
end;
$$;

create trigger ingestion_jobs_enqueue_initial_dispatch
after insert on public.ingestion_jobs
for each row execute function private.enqueue_initial_ingestion_dispatch();

create or replace function private.validate_ingestion_status_transition()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = old.status then
    return new;
  end if;

  if (old.status = 'queued' and new.status in ('processing', 'failed'))
     or (old.status = 'processing' and new.status in ('ready', 'failed'))
     or (old.status = 'failed' and new.status = 'queued')
     or (old.status <> 'removed' and new.status = 'removed') then
    return new;
  end if;

  raise exception 'invalid ingestion status transition: % -> %', old.status, new.status
    using errcode = '23514';
end;
$$;

create or replace function public.create_ingestion_dispatch(
  p_job_id uuid, p_extractor_release text, p_options_hash text,
  p_page_selection jsonb default '{"kind":"full"}'::jsonb
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_job public.ingestion_jobs;
  v_doc public.source_documents;
  v_id uuid;
begin
  select d.* into v_doc
    from public.source_documents d
    join public.ingestion_jobs j on j.source_document_id = d.id
   where j.id = p_job_id
   for update of d;
  select * into v_job from public.ingestion_jobs where id = p_job_id for update;
  if v_job.id is null or v_doc.status = 'removed' or v_job.status = 'removed'
    or v_doc.content_version <> v_job.document_version or v_doc.format <> 'pdf'
    or v_job.stage <> 'extraction' or v_job.status not in ('queued', 'processing') then
    raise exception 'work is not dispatchable' using errcode = '23514';
  end if;
  if p_page_selection is distinct from '{"kind":"full"}'::jsonb then
    raise exception 'ingestion requires full coverage' using errcode = '22023';
  end if;

  insert into private.ingestion_dispatches(
    job_id, stage, source_document_id, document_version, source_hash,
    schema_version, extractor_release, options_hash, page_selection
  ) values (
    v_job.id, 'extraction', v_doc.id, v_doc.content_version, v_doc.content_hash,
    '3', p_extractor_release, p_options_hash, p_page_selection
  ) on conflict (job_id, stage, document_version, source_hash, page_selection)
    do nothing returning id into v_id;
  if v_id is null then
    select id into v_id from private.ingestion_dispatches
     where job_id = v_job.id and stage = 'extraction'
       and document_version = v_doc.content_version and source_hash = v_doc.content_hash
       and page_selection = p_page_selection;
  end if;

  insert into private.ingestion_dispatch_outbox(
    dispatch_id, job_id, stage, idempotency_key
  ) values (
    v_id, v_job.id, 'extraction', 'baselar:extraction:' || v_id::text
  ) on conflict (dispatch_id) do update
    set status = case when private.ingestion_dispatch_outbox.status = 'failed'
                      then 'pending' else private.ingestion_dispatch_outbox.status end,
        available_at = case when private.ingestion_dispatch_outbox.status = 'failed'
                            then clock_timestamp() else private.ingestion_dispatch_outbox.available_at end,
        lease_token = case when private.ingestion_dispatch_outbox.status = 'failed'
                           then null else private.ingestion_dispatch_outbox.lease_token end,
        lease_expires_at = case when private.ingestion_dispatch_outbox.status = 'failed'
                               then null else private.ingestion_dispatch_outbox.lease_expires_at end;
  return v_id;
end;
$$;

create or replace function public.claim_ingestion_dispatch_outbox(
  p_limit integer default 20, p_lease_seconds integer default 60
) returns setof jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_row private.ingestion_dispatch_outbox;
  v_message text;
begin
  if p_limit is null or p_limit not between 1 and 100
     or p_lease_seconds is null or p_lease_seconds not between 1 and 3600 then
    raise exception 'invalid outbox lease parameters' using errcode = '22023';
  end if;

  for v_row in
    select o.*
      from private.ingestion_dispatch_outbox o
      join public.ingestion_jobs j on j.id = o.job_id
      join public.source_documents d on d.id = j.source_document_id
     where ((o.status = 'pending' and o.available_at <= clock_timestamp())
        or (o.status = 'leased' and o.lease_expires_at <= clock_timestamp()))
       and j.status <> 'removed'
       and d.status <> 'removed'
       and o.stage = j.stage
     order by o.available_at, o.created_at
     limit p_limit
     for update of o skip locked
  loop
    if v_row.attempts >= v_row.max_attempts then
      update private.ingestion_dispatch_outbox
         set status = 'failed', lease_token = null, lease_expires_at = null,
             last_error = 'queue delivery lease expired after maximum attempts'
       where id = v_row.id;
      select safe_message into v_message from private.ingestion_failure_categories
       where category = 'dispatch-unavailable';
      update public.ingestion_jobs
         set status = 'failed', lease_token = null, lease_expires_at = null,
             failure_category = 'dispatch-unavailable', failure_message = v_message,
             last_error = v_message, next_retry_at = null, finished_at = clock_timestamp()
       where id = v_row.job_id and status in ('queued', 'processing');
      update public.source_documents d
         set status = 'failed'
        from public.ingestion_jobs j
       where j.id = v_row.job_id and d.id = j.source_document_id and d.status <> 'removed';
      continue;
    end if;
    update private.ingestion_dispatch_outbox
       set status = 'leased', attempts = attempts + 1,
           lease_token = gen_random_uuid(),
           lease_expires_at = clock_timestamp() + make_interval(secs => p_lease_seconds)
     where id = v_row.id
     returning * into v_row;
    return next jsonb_build_object(
      'id', v_row.id,
      'dispatch_id', v_row.dispatch_id,
      'stage', v_row.stage,
      'idempotency_key', v_row.idempotency_key,
      'attempts', v_row.attempts,
      'lease_token', v_row.lease_token
    );
  end loop;
end;
$$;

create or replace function public.complete_ingestion_dispatch_outbox(
  p_outbox_id uuid, p_lease_token uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update private.ingestion_dispatch_outbox
     set status = 'delivered', lease_token = null, lease_expires_at = null,
         delivered_at = clock_timestamp(), last_error = null
   where id = p_outbox_id and status = 'leased' and lease_token = p_lease_token
     and lease_expires_at > clock_timestamp();
  if not found then
    raise exception 'outbox lease is no longer current' using errcode = '40001';
  end if;
  return jsonb_build_object('kind', 'accepted');
end;
$$;

create or replace function public.fail_ingestion_dispatch_outbox(
  p_outbox_id uuid, p_lease_token uuid, p_error text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_row private.ingestion_dispatch_outbox;
  v_job public.ingestion_jobs;
  v_message text;
begin
  select * into v_row from private.ingestion_dispatch_outbox
   where id = p_outbox_id for update;
  if v_row.id is null or v_row.status <> 'leased'
     or v_row.lease_token is distinct from p_lease_token
     or v_row.lease_expires_at <= clock_timestamp() then
    raise exception 'outbox lease is no longer current' using errcode = '40001';
  end if;

  if v_row.attempts < v_row.max_attempts then
    update private.ingestion_dispatch_outbox
       set status = 'pending', lease_token = null, lease_expires_at = null,
           available_at = clock_timestamp() + make_interval(
             secs => least(3600, 30 * (2 ^ greatest(v_row.attempts - 1, 0))::integer)),
           last_error = left(coalesce(p_error, 'queue delivery failed'), 256)
     where id = v_row.id;
    return jsonb_build_object('kind', 'retrying');
  end if;

  update private.ingestion_dispatch_outbox
     set status = 'failed', lease_token = null, lease_expires_at = null,
         last_error = left(coalesce(p_error, 'queue delivery failed'), 256)
   where id = v_row.id;
  select safe_message into v_message from private.ingestion_failure_categories
   where category = 'dispatch-unavailable';
  update public.ingestion_jobs
     set status = 'failed', lease_token = null, lease_expires_at = null,
         failure_category = 'dispatch-unavailable', failure_message = v_message,
         last_error = v_message, next_retry_at = null, finished_at = clock_timestamp()
   where id = v_row.job_id and status in ('queued', 'processing');
  update public.source_documents d
     set status = 'failed'
    from public.ingestion_jobs j
   where j.id = v_row.job_id and d.id = j.source_document_id and d.status <> 'removed';
  return jsonb_build_object('kind', 'failed');
end;
$$;

create or replace function public.retry_ingestion_job(p_job_id uuid)
returns public.ingestion_jobs
language plpgsql security definer set search_path = '' as $$
declare
  v_job public.ingestion_jobs;
begin
  perform 1 from public.source_documents d join public.ingestion_jobs j
    on j.source_document_id = d.id
   where j.id = p_job_id and j.owner_id = (select auth.uid())
   for update of d;
  select * into v_job from public.ingestion_jobs
   where id = p_job_id and owner_id = (select auth.uid()) for update;
  if not found then
    raise exception 'ingestion job not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'queued' then return v_job; end if;
  if v_job.status <> 'failed' or v_job.attempt_count >= v_job.max_attempts then
    raise exception 'ingestion job cannot be retried' using errcode = '23514';
  end if;
  if v_job.next_retry_at is not null and v_job.next_retry_at > now() then
    raise exception 'ingestion retry is not due yet' using errcode = '23514';
  end if;

  update public.ingestion_jobs
     set status = 'queued', next_retry_at = null, last_error = null,
         failure_category = null, failure_message = null,
         lease_token = null, lease_expires_at = null, finished_at = null
   where id = p_job_id returning * into v_job;
  update public.source_documents set status = 'queued'
   where id = v_job.source_document_id and owner_id = v_job.owner_id;
  update private.ingestion_dispatch_outbox
     set status = 'pending', available_at = clock_timestamp(),
         lease_token = null, lease_expires_at = null, last_error = null,
         delivered_at = null
   where job_id = p_job_id and status in ('failed', 'leased');
  return v_job;
end;
$$;

create or replace function public.report_extraction_outcome(
  p_dispatch_id uuid, p_execution_id uuid, p_lease_token uuid,
  p_snapshot_id uuid default null, p_result_hash text default null,
  p_failure_category text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_dispatch private.ingestion_dispatches;
  v_exec private.ingestion_executions;
  v_job public.ingestion_jobs;
  v_doc public.source_documents;
  v_snapshot public.extraction_snapshots;
  v_category text;
  v_indexing_dispatch uuid;
begin
  select * into v_dispatch from private.ingestion_dispatches where id = p_dispatch_id;
  if not found then raise exception 'execution unavailable' using errcode = '40001'; end if;
  select * into v_doc from public.source_documents where id = v_dispatch.source_document_id for update;
  select * into v_job from public.ingestion_jobs where id = v_dispatch.job_id for update;
  select * into v_exec from private.ingestion_executions
   where id = p_execution_id and dispatch_id = p_dispatch_id for update;
  if v_exec.id is null or v_exec.lease_token is distinct from p_lease_token
     or v_doc.status = 'removed' or v_job.status = 'removed'
     or v_doc.content_version <> v_dispatch.document_version
     or v_doc.content_hash <> v_dispatch.source_hash then
    raise exception 'execution unavailable' using errcode = '40001';
  end if;
  if v_exec.status <> 'processing' then
    if (v_exec.status = 'succeeded' and p_failure_category is null
        and v_exec.snapshot_id = p_snapshot_id and v_exec.result_hash = p_result_hash)
       or (v_exec.status = 'failed' and p_snapshot_id is null
        and p_result_hash is null and v_exec.failure_category = p_failure_category) then
      return jsonb_build_object('kind', 'accepted', 'duplicate', true);
    end if;
    raise exception 'conflicting outcome' using errcode = '40001';
  end if;
  if v_exec.lease_expires_at <= clock_timestamp()
     or v_job.lease_token is distinct from p_lease_token
     or v_job.lease_expires_at <= clock_timestamp()
     or v_job.status <> 'processing' then
    raise exception 'execution lease is no longer current' using errcode = '40001';
  end if;

  if p_failure_category is not null then
    if p_snapshot_id is not null or p_result_hash is not null or p_failure_category not in (
      'resource-limit', 'source-hash-mismatch', 'invalid-pdf', 'invalid-page-range',
      'password-protected', 'no-extractable-text', 'timeout', 'source-unavailable',
      'persistence-failed', 'invalid-extraction', 'work-unavailable', 'embedding-failed') then
      raise exception 'invalid outcome' using errcode = '22023';
    end if;
    v_category := case when p_failure_category = 'timeout'
      then 'dependency-timeout' else 'extraction-failed' end;
    perform public.fail_ingestion_job(v_job.id, p_lease_token, v_category);
    update private.ingestion_executions
       set status = 'failed', failure_category = p_failure_category, finished_at = clock_timestamp()
     where id = v_exec.id;
  else
    select * into v_snapshot from public.extraction_snapshots where id = p_snapshot_id;
    if v_snapshot.id is null or v_snapshot.source_document_id <> v_doc.id
       or v_snapshot.document_version <> v_dispatch.document_version
       or v_snapshot.source_hash <> v_dispatch.source_hash
       or v_snapshot.schema_version <> v_dispatch.schema_version
       or v_snapshot.extractor_release <> v_dispatch.extractor_release
       or v_snapshot.result_hash is distinct from p_result_hash
       or to_jsonb(v_snapshot)->>'options_hash' is distinct from v_dispatch.options_hash
       or not exists(select 1 from private.extraction_receipts r
          where r.execution_id = p_execution_id and r.dispatch_id = p_dispatch_id
            and r.lease_token = p_lease_token and r.snapshot_id = p_snapshot_id
            and r.result_hash = p_result_hash)
       or (to_jsonb(v_snapshot)->'coverage'->>'kind') is distinct from
          (v_dispatch.page_selection->>'kind')
       or (v_dispatch.page_selection->>'kind' = 'full' and (
          to_jsonb(v_snapshot)->'coverage'->>'page_start' <> '1'
          or to_jsonb(v_snapshot)->'coverage'->>'page_end' is distinct from v_snapshot.page_count::text)) then
      raise exception 'persisted extraction does not match execution' using errcode = '23514';
    end if;
    update private.ingestion_executions set status = 'succeeded', snapshot_id = p_snapshot_id,
      result_hash = p_result_hash, finished_at = clock_timestamp() where id = v_exec.id;
    if v_dispatch.page_selection->>'kind' = 'full' then
      update public.source_documents set active_snapshot_id = p_snapshot_id where id = v_doc.id;
      update public.ingestion_jobs set stage = 'indexing', attempt_count = 0,
        extraction_snapshot_id = p_snapshot_id, lease_token = null, lease_expires_at = null
       where id = v_job.id;
      insert into private.ingestion_dispatches(
        job_id, stage, source_document_id, document_version, source_hash,
        schema_version, extractor_release, options_hash, page_selection
      ) values (
        v_job.id, 'indexing', v_doc.id, v_doc.content_version, v_doc.content_hash,
        '3', v_dispatch.extractor_release, v_dispatch.options_hash, '{"kind":"full"}'::jsonb
      ) on conflict (job_id, stage, document_version, source_hash, page_selection)
        do nothing returning id into v_indexing_dispatch;
      if v_indexing_dispatch is null then
        select id into v_indexing_dispatch from private.ingestion_dispatches
         where job_id = v_job.id and stage = 'indexing'
           and document_version = v_doc.content_version and source_hash = v_doc.content_hash
           and page_selection = '{"kind":"full"}'::jsonb;
      end if;
      insert into private.ingestion_dispatch_outbox(
        dispatch_id, job_id, stage, idempotency_key
      ) values (
        v_indexing_dispatch, v_job.id, 'indexing', 'baselar:indexing:' || v_indexing_dispatch::text
      ) on conflict (dispatch_id) do nothing;
    else
      update public.ingestion_jobs set lease_token = null, lease_expires_at = null
       where id = v_job.id;
    end if;
  end if;
  return jsonb_build_object('kind', 'accepted', 'duplicate', false);
end;
$$;

create or replace function public.claim_indexing_job(
  p_job_id uuid, p_lease_seconds integer default 300
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_job public.ingestion_jobs;
  v_doc public.source_documents;
  v_snapshot public.extraction_snapshots;
  v_dispatch private.ingestion_dispatches;
  v_exec private.ingestion_executions;
begin
  if p_lease_seconds is null or p_lease_seconds not between 1 and 3600 then
    raise exception 'invalid lease duration' using errcode = '22023';
  end if;
  select d.* into v_doc from public.source_documents d
    join public.ingestion_jobs j on j.source_document_id = d.id
   where j.id = p_job_id for update of d;
  select * into v_job from public.ingestion_jobs where id = p_job_id for update;
  if v_job.id is null or v_doc.status = 'removed' or v_job.stage <> 'indexing'
     or v_job.status not in ('processing', 'queued') or v_job.attempt_count >= v_job.max_attempts
     or v_job.next_retry_at > clock_timestamp()
     or (v_job.lease_token is not null and v_job.lease_expires_at > clock_timestamp()) then
    return jsonb_build_object('kind', 'skip', 'reason', 'ineligible');
  end if;
  select * into v_snapshot from public.extraction_snapshots
   where id = v_job.extraction_snapshot_id and source_document_id = v_doc.id
     and document_version = v_doc.content_version and source_hash = v_doc.content_hash
     and schema_version = '3' and coverage->>'kind' = 'full';
  if not found then raise exception 'verified full extraction is unavailable' using errcode = '23514'; end if;
  select * into v_dispatch from private.ingestion_dispatches
   where job_id = v_job.id and stage = 'indexing'
     and document_version = v_doc.content_version and source_hash = v_doc.content_hash
   order by created_at desc limit 1;
  if not found then raise exception 'indexing dispatch is unavailable' using errcode = '40001'; end if;
  if exists(select 1 from private.ingestion_executions where dispatch_id = v_dispatch.id and status = 'succeeded') then
    return jsonb_build_object('kind', 'skip', 'reason', 'completed');
  end if;
  insert into private.ingestion_executions(dispatch_id, lease_expires_at)
    values(v_dispatch.id, clock_timestamp() + make_interval(secs => p_lease_seconds))
    returning * into v_exec;
  update public.ingestion_jobs set status = 'processing', attempt_count = attempt_count + 1,
    lease_token = v_exec.lease_token, lease_expires_at = v_exec.lease_expires_at
   where id = v_job.id;
  update public.source_documents set status = 'processing' where id = v_doc.id;
  return jsonb_build_object('kind', 'work', 'dispatch_id', v_dispatch.id,
    'execution_id', v_exec.id, 'lease_token', v_exec.lease_token,
    'lease_expires_at', v_exec.lease_expires_at, 'snapshot_id', v_snapshot.id);
end;
$$;

create or replace function public.reconcile_extraction_outcome(
  p_dispatch_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_receipt private.extraction_receipts;
  v_execution private.ingestion_executions;
  v_job public.ingestion_jobs;
begin
  select r.* into v_receipt
    from private.extraction_receipts r
    join private.ingestion_executions e on e.id = r.execution_id
   where r.dispatch_id = p_dispatch_id and e.status = 'processing'
   order by e.created_at desc limit 1;
  select * into v_execution from private.ingestion_executions
   where id = v_receipt.execution_id;
  if v_receipt.execution_id is null then
    return jsonb_build_object('kind', 'skip', 'reason', 'no-persisted-outcome');
  end if;
  select * into v_job from public.ingestion_jobs where id = (
    select job_id from private.ingestion_dispatches where id = p_dispatch_id
  );
  if v_job.status = 'removed' or v_job.stage <> 'extraction' then
    return jsonb_build_object('kind', 'skip', 'reason', 'ineligible');
  end if;
  if v_execution.lease_expires_at <= clock_timestamp()
     or v_job.lease_token is distinct from v_execution.lease_token
     or v_job.lease_expires_at <= clock_timestamp() then
    update private.ingestion_dispatch_outbox
       set status = 'pending', available_at = clock_timestamp(),
           lease_token = null, lease_expires_at = null, delivered_at = null
     where dispatch_id = p_dispatch_id and status <> 'failed';
    return jsonb_build_object('kind', 'requeued', 'reason', 'execution-lease-expired');
  end if;
  return public.report_extraction_outcome(
    p_dispatch_id, v_receipt.execution_id, v_receipt.lease_token,
    v_receipt.snapshot_id, v_receipt.result_hash, null
  );
end;
$$;

revoke all on private.ingestion_dispatch_outbox from public, anon, authenticated, service_role;
revoke all on function public.claim_ingestion_dispatch_outbox(integer, integer),
  public.complete_ingestion_dispatch_outbox(uuid, uuid),
  public.fail_ingestion_dispatch_outbox(uuid, uuid, text),
  public.reconcile_extraction_outcome(uuid)
  from public, anon, authenticated;
grant execute on function public.claim_ingestion_dispatch_outbox(integer, integer),
  public.complete_ingestion_dispatch_outbox(uuid, uuid),
  public.fail_ingestion_dispatch_outbox(uuid, uuid, text),
  public.reconcile_extraction_outcome(uuid)
  to service_role;

-- All lifecycle mutations lock source before job, matching extraction/indexing.
create or replace function public.retry_ingestion_job(p_job_id uuid)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
begin
  perform 1 from public.source_documents d join public.ingestion_jobs j
    on j.source_document_id=d.id
    where j.id=p_job_id and j.owner_id=(select auth.uid())
    for update of d;
  select * into v_job
    from public.ingestion_jobs
   where id = p_job_id and owner_id = (select auth.uid())
   for update;

  if not found then
    raise exception 'ingestion job not found' using errcode = 'P0002';
  end if;

  -- A repeated request after the first successful retry is a no-op.
  if v_job.status = 'queued' then
    return v_job;
  end if;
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
  return v_job;
end;
$$;

create or replace function public.remove_ingestion_job(p_job_id uuid)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
begin
  perform 1 from public.source_documents d join public.ingestion_jobs j
    on j.source_document_id=d.id
    where j.id=p_job_id and j.owner_id=(select auth.uid())
    for update of d;
  update public.ingestion_jobs
     set status = 'removed', lease_token = null, lease_expires_at = null,
         next_retry_at = null, finished_at = now()
   where id = p_job_id and owner_id = (select auth.uid()) and status <> 'removed'
   returning * into v_job;
  if not found then
    select * into v_job from public.ingestion_jobs
     where id = p_job_id and owner_id = (select auth.uid()) and status = 'removed';
    if not found then
      raise exception 'ingestion job not found' using errcode = 'P0002';
    end if;
    return v_job;
  end if;
  update public.source_documents set status = 'removed'
   where id = v_job.source_document_id and owner_id = v_job.owner_id;
  return v_job;
end;
$$;


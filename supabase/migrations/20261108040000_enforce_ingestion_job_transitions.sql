create table private.ingestion_failure_categories (
  category text primary key check (length(trim(category)) > 0),
  safe_message text not null check (length(trim(safe_message)) > 0)
);

insert into private.ingestion_failure_categories (category, safe_message) values
  ('unsupported-format', 'This file format is not supported. Upload a PDF, text, or Markdown file.'),
  ('extraction-failed', 'Text could not be extracted. Check that the document is readable and retry.'),
  ('embedding-failed', 'Search indexing could not be completed. Retry the document.'),
  ('dependency-timeout', 'A processing service timed out. The document can be retried.'),
  ('dependency-rate-limit', 'A processing service is temporarily busy. Retry the document shortly.'),
  ('unknown', 'Processing failed unexpectedly. Retry the document or upload it again.');
revoke all on private.ingestion_failure_categories from public, anon, authenticated;

alter table public.ingestion_jobs
  add column lease_token uuid,
  add column lease_expires_at timestamptz,
  add column failure_category text,
  add column failure_message text,
  add constraint ingestion_jobs_failure_category_fk
    foreign key (failure_category) references private.ingestion_failure_categories (category),
  add constraint ingestion_jobs_lease_check
    check ((lease_token is null) = (lease_expires_at is null));

-- Existing failures may contain raw provider errors. Replace them with the
-- safe fallback before enforcing the new failure metadata contract.
update public.ingestion_jobs
   set failure_category = 'unknown',
       failure_message = category.safe_message,
       last_error = category.safe_message
  from private.ingestion_failure_categories category
 where status = 'failed' and category.category = 'unknown';

alter table public.ingestion_jobs
  add constraint ingestion_jobs_failure_metadata_check
    check (status <> 'failed' or (
      failure_category is not null and length(trim(coalesce(failure_message, ''))) > 0
    ));

create index ingestion_jobs_lease_expiry_idx
  on public.ingestion_jobs (status, lease_expires_at)
  where status = 'processing';

create or replace function private.validate_ingestion_status_transition()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = old.status then
    return new;
  end if;

  if (old.status = 'queued' and new.status = 'processing')
     or (old.status = 'processing' and new.status in ('ready', 'failed'))
     or (old.status = 'failed' and new.status = 'queued')
     or (old.status <> 'removed' and new.status = 'removed') then
    return new;
  end if;

  raise exception 'invalid ingestion status transition: % -> %', old.status, new.status
    using errcode = '23514';
end;
$$;

create trigger ingestion_jobs_validate_status_transition
before update of status on public.ingestion_jobs
for each row execute function private.validate_ingestion_status_transition();

create trigger source_documents_validate_ingestion_status_transition
before update of status on public.source_documents
for each row execute function private.validate_ingestion_status_transition();

-- Clients may create an upload and its initial job, but only lifecycle
-- operations may update either status record.
revoke update on public.source_documents, public.ingestion_jobs from authenticated;

create or replace function public.retry_ingestion_job(p_job_id uuid)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
begin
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

create or replace function public.claim_ingestion_job(
  p_job_id uuid,
  p_lease_token uuid,
  p_lease_seconds integer default 300
)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
  v_message text;
begin
  if p_lease_seconds < 1 or p_lease_seconds > 3600 then
    raise exception 'invalid lease duration' using errcode = '22023';
  end if;
  select * into v_job from public.ingestion_jobs where id = p_job_id for update;
  if not found then
    raise exception 'ingestion job not found' using errcode = 'P0002';
  end if;
  if v_job.status = 'processing' and v_job.lease_expires_at <= now() then
    if v_job.attempt_count >= v_job.max_attempts then
      select safe_message into v_message
        from private.ingestion_failure_categories where category = 'unknown';
      update public.ingestion_jobs
         set status = 'failed', lease_token = null, lease_expires_at = null,
             failure_category = 'unknown',
             failure_message = v_message, last_error = v_message,
             next_retry_at = null, finished_at = now()
       where id = p_job_id returning * into v_job;
      update public.source_documents set status = 'failed'
       where id = v_job.source_document_id and owner_id = v_job.owner_id;
      return v_job;
    end if;
    -- Expired claims recover in place and count as a new attempt.
  elsif v_job.status <> 'queued' or v_job.attempt_count >= v_job.max_attempts
        or (v_job.next_retry_at is not null and v_job.next_retry_at > now()) then
    raise exception 'ingestion job is not claimable' using errcode = '23514';
  end if;

  update public.ingestion_jobs
     set status = 'processing', attempt_count = attempt_count + 1,
         lease_token = p_lease_token,
         lease_expires_at = now() + make_interval(secs => p_lease_seconds),
         started_at = now(), finished_at = null
   where id = p_job_id returning * into v_job;
  update public.source_documents set status = 'processing'
   where id = v_job.source_document_id and owner_id = v_job.owner_id;
  return v_job;
end;
$$;

create or replace function public.complete_ingestion_job(p_job_id uuid, p_lease_token uuid)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
begin
  update public.ingestion_jobs
     set status = 'ready', lease_token = null, lease_expires_at = null,
         next_retry_at = null, finished_at = now(), last_error = null,
         failure_category = null, failure_message = null
   where id = p_job_id and status = 'processing' and lease_token = p_lease_token
     and lease_expires_at > now()
   returning * into v_job;
  if not found then
    raise exception 'ingestion lease is no longer current' using errcode = '40001';
  end if;
  update public.source_documents set status = 'ready'
   where id = v_job.source_document_id and owner_id = v_job.owner_id;
  return v_job;
end;
$$;

create or replace function public.fail_ingestion_job(
  p_job_id uuid,
  p_lease_token uuid,
  p_failure_category text
)
returns public.ingestion_jobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.ingestion_jobs;
  v_message text;
begin
  select safe_message into v_message
    from private.ingestion_failure_categories
   where category = p_failure_category;
  if not found then
    raise exception 'invalid failure category' using errcode = '22023';
  end if;

  update public.ingestion_jobs
     set status = 'failed', lease_token = null, lease_expires_at = null,
         failure_category = p_failure_category, failure_message = v_message,
         last_error = v_message,
         next_retry_at = case when attempt_count < max_attempts
           then now() + make_interval(secs => least(3600, 30 * (2 ^ greatest(attempt_count - 1, 0))::integer))
           else null end,
         finished_at = now()
   where id = p_job_id and status = 'processing' and lease_token = p_lease_token
     and lease_expires_at > now()
   returning * into v_job;
  if not found then
    raise exception 'ingestion lease is no longer current' using errcode = '40001';
  end if;
  update public.source_documents set status = 'failed'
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

revoke all on function public.retry_ingestion_job(uuid) from public, anon;
revoke all on function public.claim_ingestion_job(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.complete_ingestion_job(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fail_ingestion_job(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.remove_ingestion_job(uuid) from public, anon;
grant execute on function public.retry_ingestion_job(uuid), public.remove_ingestion_job(uuid) to authenticated;
grant execute on function public.claim_ingestion_job(uuid, uuid, integer),
  public.complete_ingestion_job(uuid, uuid), public.fail_ingestion_job(uuid, uuid, text)
  to service_role;

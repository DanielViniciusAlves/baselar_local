-- User source documents, ingestion state, searchable chunks, vectors, and
-- authorized playback text. Provider payloads stay outside this contract.
--
-- The first embedding contract is 768 dimensions (see the pgvector migration).
-- A document version is immutable once it has produced chunks: retries replace
-- rows for the same (document, version) inside one transaction.

alter table public.user_exam_contexts
  add constraint user_exam_contexts_id_owner_unique unique (id, owner_id);

alter table public.user_exam_contexts
  add constraint user_exam_contexts_id_owner_exam_unique unique (id, owner_id, exam_id);

alter table public.baseline_sources
  add constraint baseline_sources_id_exam_unique unique (id, exam_id);

create table public.source_documents (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_context_id uuid not null,
  exam_id uuid not null references public.exams (id) on delete cascade,
  content_version integer not null default 1 check (content_version > 0),
  title text not null check (length(trim(title)) > 0),
  format text not null check (format in ('pdf', 'text', 'markdown')),
  status text not null default 'queued'
    check (status in ('queued', 'processing', 'ready', 'failed', 'removed')),
  content_hash text not null check (length(trim(content_hash)) > 0),
  storage_bucket text not null default 'documents'
    check (storage_bucket = 'documents'),
  storage_path text not null check (
    private.is_safe_storage_path(storage_path)
    and storage_path like owner_id::text || '/%'
  ),
  origin text not null default 'user_upload'
    check (origin in ('user_upload', 'user_pasted', 'public', 'licensed')),
  publisher text,
  source_url text,
  license_name text,
  license_url text,
  attribution text,
  extraction_version text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id, exam_context_id, exam_id),
  unique (id, content_version),
  unique (owner_id, content_hash),
  foreign key (exam_context_id, owner_id, exam_id)
    references public.user_exam_contexts (id, owner_id, exam_id) on delete cascade,
  check (
    origin in ('user_upload', 'user_pasted')
    or length(trim(coalesce(license_name, ''))) > 0
  )
);

create or replace function private.prevent_source_document_identity_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.owner_id <> old.owner_id
     or new.exam_context_id <> old.exam_context_id
     or new.exam_id <> old.exam_id
     or new.content_version <> old.content_version
     or new.content_hash <> old.content_hash
     or new.storage_bucket <> old.storage_bucket
     or new.storage_path <> old.storage_path then
    raise exception 'source document identity is immutable';
  end if;
  return new;
end;
$$;

create trigger source_documents_identity_immutable
before update on public.source_documents
for each row
execute function private.prevent_source_document_identity_change();

create trigger source_documents_set_updated_at
before update on public.source_documents
for each row
execute function private.set_updated_at();

create index source_documents_owner_context_status_idx
  on public.source_documents (owner_id, exam_context_id, status, updated_at desc);

create table public.ingestion_jobs (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_context_id uuid not null,
  exam_id uuid not null references public.exams (id) on delete cascade,
  source_document_id uuid not null,
  document_version integer not null check (document_version > 0),
  status text not null default 'queued'
    check (status in ('queued', 'processing', 'ready', 'failed', 'removed')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  max_attempts integer not null default 3 check (max_attempts > 0),
  next_retry_at timestamptz,
  last_error text,
  extraction_version text,
  embedding_model text,
  embedding_model_version text,
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_document_id, document_version),
  foreign key (source_document_id, owner_id, exam_context_id, exam_id)
    references public.source_documents (id, owner_id, exam_context_id, exam_id) on delete cascade,
  foreign key (source_document_id, document_version)
    references public.source_documents (id, content_version) on delete cascade,
  foreign key (exam_context_id, owner_id, exam_id)
    references public.user_exam_contexts (id, owner_id, exam_id) on delete cascade,
  check (status <> 'failed' or length(trim(coalesce(last_error, ''))) > 0),
  check (status <> 'processing' or started_at is not null),
  check (status <> 'ready' or finished_at is not null)
);

create trigger ingestion_jobs_set_updated_at
before update on public.ingestion_jobs
for each row
execute function private.set_updated_at();

create index ingestion_jobs_owner_status_retry_idx
  on public.ingestion_jobs (owner_id, status, next_retry_at);

create table public.document_chunks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_id uuid not null references public.exams (id) on delete cascade,
  exam_context_id uuid not null,
  source_document_id uuid not null,
  document_version integer not null check (document_version > 0),
  chunk_index integer not null check (chunk_index >= 0),
  text_content text not null check (length(trim(text_content)) > 0),
  content_hash text not null check (length(trim(content_hash)) > 0),
  start_offset integer check (start_offset is null or start_offset >= 0),
  end_offset integer check (end_offset is null or end_offset >= coalesce(start_offset, 0)),
  source_location jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (source_document_id, document_version, chunk_index),
  foreign key (source_document_id, owner_id, exam_context_id, exam_id)
    references public.source_documents (id, owner_id, exam_context_id, exam_id) on delete cascade,
  foreign key (exam_context_id, owner_id, exam_id)
    references public.user_exam_contexts (id, owner_id, exam_id) on delete cascade,
  check (exam_id is not null)
);

alter table public.document_chunks
  add constraint document_chunks_id_owner_exam_context_unique
  unique (id, owner_id, exam_id, exam_context_id);

create index document_chunks_owner_context_idx
  on public.document_chunks (owner_id, exam_context_id, created_at);

create index document_chunks_exam_idx
  on public.document_chunks (exam_id, source_document_id);

create table public.chunk_embeddings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_id uuid not null references public.exams (id) on delete cascade,
  exam_context_id uuid not null,
  chunk_id uuid not null,
  embedding extensions.vector(768) not null,
  model text not null check (length(trim(model)) > 0),
  model_version text not null check (length(trim(model_version)) > 0),
  dimension integer not null default 768 check (dimension = 768),
  embedding_input_version text not null default 'native-context-v1'
    check (length(trim(embedding_input_version)) > 0),
  embedding_input_hash text not null default ''
    check (embedding_input_hash = '' or embedding_input_hash ~ '^sha256:[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  unique (chunk_id, model, model_version),
  foreign key (chunk_id, owner_id, exam_id, exam_context_id)
    references public.document_chunks (id, owner_id, exam_id, exam_context_id) on delete cascade,
  foreign key (exam_context_id, owner_id, exam_id)
    references public.user_exam_contexts (id, owner_id, exam_id) on delete cascade,
  check (dimension = 768)
);

create index chunk_embeddings_scope_idx
  on public.chunk_embeddings (exam_id, owner_id, exam_context_id);

create index chunk_embeddings_embedding_hnsw_idx
  on public.chunk_embeddings using hnsw (embedding extensions.vector_cosine_ops);

-- Baseline material is platform-owned. It uses separate tables so baseline
-- rows never acquire a user owner or become visible through user policies.
create table public.baseline_chunks (
  id uuid primary key default gen_random_uuid(),
  exam_id uuid not null references public.exams (id) on delete cascade,
  baseline_source_id uuid not null,
  document_version integer not null check (document_version > 0),
  chunk_index integer not null check (chunk_index >= 0),
  text_content text not null check (length(trim(text_content)) > 0),
  content_hash text not null check (length(trim(content_hash)) > 0),
  source_location jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (baseline_source_id, document_version, chunk_index),
  unique (id, exam_id),
  foreign key (baseline_source_id, exam_id)
    references public.baseline_sources (id, exam_id) on delete cascade
);

create index baseline_chunks_exam_idx
  on public.baseline_chunks (exam_id, baseline_source_id);

create table public.baseline_chunk_embeddings (
  id uuid primary key default gen_random_uuid(),
  exam_id uuid not null references public.exams (id) on delete cascade,
  chunk_id uuid not null,
  embedding extensions.vector(768) not null,
  model text not null check (length(trim(model)) > 0),
  model_version text not null check (length(trim(model_version)) > 0),
  dimension integer not null default 768 check (dimension = 768),
  created_at timestamptz not null default now(),
  unique (chunk_id, model, model_version),
  foreign key (chunk_id, exam_id)
    references public.baseline_chunks (id, exam_id) on delete cascade
);

create index baseline_chunk_embeddings_exam_idx
  on public.baseline_chunk_embeddings (exam_id);

create index baseline_chunk_embeddings_embedding_hnsw_idx
  on public.baseline_chunk_embeddings using hnsw (embedding extensions.vector_cosine_ops);

-- The retrieval boundary scopes owner and exam before ordering by vector
-- distance. Callers cannot supply a different owner than their auth.uid().
create or replace function public.search_user_chunk_embeddings(
  query_embedding extensions.vector(768),
  target_exam_id uuid,
  target_exam_context_id uuid,
  result_limit integer default 20
)
returns table (
  chunk_id uuid,
  text_content text,
  source_location jsonb,
  distance double precision
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  select c.id, c.text_content, c.source_location,
         e.embedding <=> query_embedding as distance
    from public.chunk_embeddings e
    join public.document_chunks c on c.id = e.chunk_id
    join public.source_documents d
      on d.id = c.source_document_id
     and d.owner_id = c.owner_id
     and d.exam_context_id = c.exam_context_id
     and d.exam_id = c.exam_id
   where e.owner_id = (select auth.uid())
     and e.exam_id = target_exam_id
     and e.exam_context_id = target_exam_context_id
     and e.embedding_input_version = 'native-context-v1'
     and d.status = 'ready'
   order by e.embedding <=> query_embedding
   limit greatest(1, least(result_limit, 100));
$$;

create table public.playback_sources (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_context_id uuid not null,
  exam_id uuid not null,
  source_document_id uuid,
  title text not null check (length(trim(title)) > 0),
  text_content text not null check (length(trim(text_content)) > 0),
  content_hash text not null check (length(trim(content_hash)) > 0),
  extraction_version text,
  status text not null default 'ready'
    check (status in ('queued', 'ready', 'failed', 'removed')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id, exam_context_id, exam_id),
  foreign key (exam_context_id, owner_id, exam_id)
    references public.user_exam_contexts (id, owner_id, exam_id) on delete cascade,
  foreign key (source_document_id, owner_id, exam_context_id, exam_id)
    references public.source_documents (id, owner_id, exam_context_id, exam_id) on delete cascade
);

create trigger playback_sources_set_updated_at
before update on public.playback_sources
for each row
execute function private.set_updated_at();

create unique index playback_sources_owner_hash_idx
  on public.playback_sources (owner_id, content_hash);

create table public.playback_segments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_context_id uuid not null,
  exam_id uuid not null,
  playback_source_id uuid not null,
  segment_index integer not null check (segment_index >= 0),
  text_content text not null check (length(trim(text_content)) > 0),
  start_offset integer not null check (start_offset >= 0),
  end_offset integer not null check (end_offset >= start_offset),
  start_seconds numeric(12, 3),
  end_seconds numeric(12, 3),
  created_at timestamptz not null default now(),
  unique (playback_source_id, segment_index),
  foreign key (playback_source_id, owner_id, exam_context_id, exam_id)
    references public.playback_sources (id, owner_id, exam_context_id, exam_id) on delete cascade,
  check (start_seconds is null or start_seconds >= 0),
  check (end_seconds is null or end_seconds >= coalesce(start_seconds, 0))
);

create index playback_segments_source_idx
  on public.playback_segments (playback_source_id, segment_index);

-- User-owned tables are browser-readable only through their owner policies.
-- Chunks and embeddings also expose authenticated policies so deterministic
-- local fixtures can exercise the full contract; server repositories remain
-- the intended write boundary for indexing.
alter table public.source_documents enable row level security;
alter table public.ingestion_jobs enable row level security;
alter table public.document_chunks enable row level security;
alter table public.chunk_embeddings enable row level security;
alter table public.baseline_chunks enable row level security;
alter table public.baseline_chunk_embeddings enable row level security;
alter table public.playback_sources enable row level security;
alter table public.playback_segments enable row level security;

revoke all on public.source_documents, public.ingestion_jobs, public.document_chunks,
  public.chunk_embeddings, public.baseline_chunks, public.baseline_chunk_embeddings,
  public.playback_sources, public.playback_segments
  from public, anon;
grant select, insert, update, delete on public.source_documents, public.ingestion_jobs,
  public.playback_sources, public.playback_segments to authenticated;
grant select, insert on public.document_chunks, public.chunk_embeddings to authenticated;
revoke update, delete, references, trigger, truncate on public.document_chunks, public.chunk_embeddings from authenticated;
grant select on public.baseline_chunks, public.baseline_chunk_embeddings to authenticated;
revoke insert, update, delete on public.baseline_chunks, public.baseline_chunk_embeddings from authenticated;
grant all on public.source_documents, public.ingestion_jobs, public.document_chunks,
  public.chunk_embeddings, public.baseline_chunks, public.baseline_chunk_embeddings,
  public.playback_sources, public.playback_segments to service_role;
grant execute on function public.search_user_chunk_embeddings(extensions.vector(768), uuid, uuid, integer) to authenticated;
revoke execute on function public.search_user_chunk_embeddings(extensions.vector(768), uuid, uuid, integer) from anon;

create policy "baseline_chunks_select_authenticated" on public.baseline_chunks
  for select to authenticated using (true);
create policy "baseline_chunk_embeddings_select_authenticated" on public.baseline_chunk_embeddings
  for select to authenticated using (true);

create policy "source_documents_select_own" on public.source_documents for select to authenticated using (owner_id = (select auth.uid()));
create policy "source_documents_insert_own" on public.source_documents for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "source_documents_update_own" on public.source_documents for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "source_documents_delete_own" on public.source_documents for delete to authenticated using (owner_id = (select auth.uid()));

create policy "ingestion_jobs_select_own" on public.ingestion_jobs for select to authenticated using (owner_id = (select auth.uid()));
create policy "ingestion_jobs_insert_own" on public.ingestion_jobs for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "ingestion_jobs_update_own" on public.ingestion_jobs for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "ingestion_jobs_delete_own" on public.ingestion_jobs for delete to authenticated using (owner_id = (select auth.uid()));

create policy "document_chunks_select_own" on public.document_chunks for select to authenticated using (owner_id = (select auth.uid()));
create policy "document_chunks_insert_own" on public.document_chunks for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "document_chunks_update_own" on public.document_chunks for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "document_chunks_delete_own" on public.document_chunks for delete to authenticated using (owner_id = (select auth.uid()));

create policy "chunk_embeddings_select_own" on public.chunk_embeddings for select to authenticated using (owner_id = (select auth.uid()));
create policy "chunk_embeddings_insert_own" on public.chunk_embeddings for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "chunk_embeddings_update_own" on public.chunk_embeddings for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "chunk_embeddings_delete_own" on public.chunk_embeddings for delete to authenticated using (owner_id = (select auth.uid()));

create policy "playback_sources_select_own" on public.playback_sources for select to authenticated using (owner_id = (select auth.uid()));
create policy "playback_sources_insert_own" on public.playback_sources for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "playback_sources_update_own" on public.playback_sources for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "playback_sources_delete_own" on public.playback_sources for delete to authenticated using (owner_id = (select auth.uid()));

create policy "playback_segments_select_own" on public.playback_segments for select to authenticated using (owner_id = (select auth.uid()));
create policy "playback_segments_insert_own" on public.playback_segments for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "playback_segments_update_own" on public.playback_segments for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "playback_segments_delete_own" on public.playback_segments for delete to authenticated using (owner_id = (select auth.uid()));

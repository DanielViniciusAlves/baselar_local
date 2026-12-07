-- Development-only contract replacement: discard legacy extraction artifacts, never sources/users.
update public.source_documents set active_snapshot_id = null;
alter table public.source_documents drop constraint source_documents_active_snapshot_fk;
drop function public.write_extraction_snapshot(uuid, integer, text, text, text, text, jsonb, jsonb);
drop table public.study_blocks;
drop table public.extraction_pages;
drop table public.extraction_snapshots;

create table public.extraction_snapshots (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  source_document_id uuid not null,
  document_version integer not null,
  schema_version text not null check (schema_version = '3'),
  extractor_release text not null check (length(extractor_release) between 1 and 128),
  source_hash text not null check (source_hash ~ '^sha256:[0-9a-f]{64}$'),
  options_hash text not null check (options_hash ~ '^sha256:[0-9a-f]{64}$'),
  result_hash text not null check (result_hash ~ '^sha256:[0-9a-f]{64}$'),
  coverage jsonb not null,
  page_count integer not null check (page_count between 1 and 5000),
  diagnostics jsonb not null,
  canonical_result text not null,
  dispatch_id uuid not null,
  execution_id uuid not null,
  lease_token uuid not null,
  created_at timestamptz not null default now(),
  foreign key (source_document_id, document_version) references public.source_documents(id, content_version) on delete cascade,
  unique (id, owner_id),
  unique (id, source_document_id, document_version),
  unique (source_document_id, document_version, schema_version, extractor_release, options_hash, coverage)
);
alter table public.source_documents add constraint source_documents_active_snapshot_fk
  foreign key (active_snapshot_id, id, content_version)
  references public.extraction_snapshots(id, source_document_id, document_version);

create table public.extraction_elements (
  snapshot_id uuid not null,
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null check (length(id) between 1 and 128),
  ordinal integer not null check (ordinal >= 0),
  page_number integer not null,
  native jsonb not null,
  primary key(snapshot_id, id),
  unique(snapshot_id, ordinal),
  foreign key(snapshot_id, owner_id) references public.extraction_snapshots(id, owner_id) on delete cascade
);
create index extraction_elements_window_idx on public.extraction_elements(snapshot_id, page_number, ordinal);
create table public.extraction_chunks (
  snapshot_id uuid not null,
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null check (length(id) between 1 and 128),
  ordinal integer not null check (ordinal >= 0),
  page_start integer not null,
  page_end integer not null,
  native jsonb not null,
  primary key(snapshot_id, id),
  unique(snapshot_id, ordinal),
  foreign key(snapshot_id, owner_id) references public.extraction_snapshots(id, owner_id) on delete cascade
);
create index extraction_chunks_window_idx on public.extraction_chunks(snapshot_id, page_start, page_end, ordinal);

-- No browser grants; owner policies are defense in depth and satisfy ownership coverage.
do $$ declare t text; begin
  foreach t in array array['extraction_snapshots','extraction_elements','extraction_chunks'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated, service_role, baselar_extractor_writer', t);
    execute format('grant select on public.%I to service_role', t);
    execute format('create policy %I on public.%I for select to authenticated using (owner_id = (select auth.uid()))', t || '_select_own', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (owner_id = (select auth.uid()))', t || '_insert_own', t);
    execute format('create policy %I on public.%I for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()))', t || '_update_own', t);
    execute format('create policy %I on public.%I for delete to authenticated using (owner_id = (select auth.uid()))', t || '_delete_own', t);
    execute format('create trigger %I before update on public.%I for each row execute function private.prevent_extraction_snapshot_update()', t || '_immutable', t);
  end loop;
end $$;

-- Attempt receipts let recovery verify a committed write even after outcome delivery fails.
create table private.extraction_receipts (
  execution_id uuid primary key references private.ingestion_executions(id),
  dispatch_id uuid not null,
  lease_token uuid not null,
  snapshot_id uuid not null references public.extraction_snapshots(id) on delete cascade,
  result_hash text not null
);
revoke all on private.extraction_receipts from public, anon, authenticated, service_role, baselar_extractor_writer;

-- Canonical bytes are supplied by the existing Python encoder. jsonb equality
-- proves those bytes describe exactly the received immutable result, while
-- digest checks the worker hash without incompatible JSON float re-encoding.
create function public.write_extraction_snapshot(p_snapshot jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  d public.source_documents%rowtype;
  j public.ingestion_jobs%rowtype;
  x private.ingestion_dispatches%rowtype;
  e private.ingestion_executions%rowtype;
  c jsonb := p_snapshot->'content';
  v_coverage jsonb := c->'coverage';
  first_page integer := (v_coverage->>'page_start')::integer;
  last_page integer := (v_coverage->>'page_end')::integer;
  total_pages integer := (c->>'page_count')::integer;
  immutable jsonb := p_snapshot - array['dispatch_id','execution_id','lease_token','result_hash','canonical_result'];
  result_id uuid;
  item jsonb;
  ref text;
  box jsonb;
  n integer;
begin
  if p_snapshot->>'schema_version' is distinct from '3'
    or p_snapshot->>'result_hash' !~ '^sha256:[0-9a-f]{64}$'
    or p_snapshot->>'source_hash' !~ '^sha256:[0-9a-f]{64}$'
    or p_snapshot->>'option_hash' !~ '^sha256:[0-9a-f]{64}$'
    or p_snapshot->>'canonical_result' is null
    or octet_length(p_snapshot::text) > 134217728
    or (p_snapshot->>'canonical_result')::jsonb is distinct from immutable
    or 'sha256:' || encode(extensions.digest(convert_to(p_snapshot->>'canonical_result', 'UTF8'), 'sha256'), 'hex') is distinct from p_snapshot->>'result_hash'
    then raise exception 'invalid immutable extraction result' using errcode='22023'; end if;
  if total_pages is null or total_pages not between 1 and 5000
    or first_page is null or last_page is null or first_page < 1 or last_page < first_page or last_page > total_pages
    or v_coverage->>'kind' is null or v_coverage->>'kind' not in ('full','window')
    or (v_coverage->>'kind' = 'full' and (first_page <> 1 or last_page <> total_pages))
    or (v_coverage->>'kind' = 'window' and last_page - first_page >= 10)
    or jsonb_typeof(c->'elements') is distinct from 'array' or jsonb_typeof(c->'chunks') is distinct from 'array'
    or jsonb_array_length(c->'elements') > 100000 or jsonb_array_length(c->'chunks') > 100000
    or jsonb_typeof(c->'diagnostics') is distinct from 'object'
    or (c->'diagnostics'->>'page_count')::integer is distinct from last_page-first_page+1
    or (c->'diagnostics'->>'element_count')::integer is distinct from jsonb_array_length(c->'elements')
    or (c->'diagnostics'->>'chunk_count')::integer is distinct from jsonb_array_length(c->'chunks')
    or (v_coverage->>'kind'='full' and not exists(select 1 from jsonb_array_elements(c->'elements') el where length(trim(el->>'text'))>0))
    then raise exception 'invalid extraction bounds' using errcode='22023'; end if;

  select * into d from public.source_documents where id=(p_snapshot->>'document_id')::uuid for update;
  select * into x from private.ingestion_dispatches where id=(p_snapshot->>'dispatch_id')::uuid;
  select * into j from public.ingestion_jobs where id=x.job_id for update;
  select * into e from private.ingestion_executions where id=(p_snapshot->>'execution_id')::uuid for update;
  if d.id is null or d.status='removed' or d.content_version is distinct from (p_snapshot->>'document_version')::integer
    or d.content_hash is distinct from p_snapshot->>'source_hash'
    or x.id is null or x.stage <> 'extraction' or x.source_document_id is distinct from d.id
    or x.document_version is distinct from d.content_version or x.source_hash is distinct from d.content_hash
    or x.schema_version is distinct from p_snapshot->>'schema_version'
    or x.extractor_release is distinct from p_snapshot->>'extractor_release'
    or x.options_hash is distinct from p_snapshot->>'option_hash'
    or x.page_selection->>'kind' is distinct from v_coverage->>'kind'
    or (v_coverage->>'kind'='window' and (x.page_selection->>'page_start' is distinct from v_coverage->>'page_start' or x.page_selection->>'page_end' is distinct from v_coverage->>'page_end'))
    or j.id is null or j.source_document_id is distinct from d.id or j.document_version is distinct from d.content_version or j.owner_id is distinct from d.owner_id or j.stage <> 'extraction' or j.lease_expires_at is null or j.status <> 'processing' or j.lease_token is distinct from (p_snapshot->>'lease_token')::uuid or j.lease_expires_at <= clock_timestamp()
    or e.id is null or e.dispatch_id is distinct from x.id or e.lease_token is distinct from j.lease_token
    or e.status <> 'processing' or e.lease_expires_at <= clock_timestamp()
    then raise exception 'extraction lease is no longer writable' using errcode='40001'; end if;

  insert into public.extraction_snapshots(owner_id,source_document_id,document_version,schema_version,extractor_release,source_hash,options_hash,result_hash,coverage,page_count,diagnostics,canonical_result,dispatch_id,execution_id,lease_token)
    values(d.owner_id,d.id,d.content_version,'3',x.extractor_release,d.content_hash,x.options_hash,p_snapshot->>'result_hash',v_coverage,total_pages,c->'diagnostics',p_snapshot->>'canonical_result',x.id,e.id,e.lease_token)
    on conflict(source_document_id,document_version,schema_version,extractor_release,options_hash,coverage) do nothing returning id into result_id;
  if result_id is null then
    select id into result_id from public.extraction_snapshots s where s.source_document_id=d.id and s.document_version=d.content_version and s.schema_version='3' and s.extractor_release=x.extractor_release and s.options_hash=x.options_hash and s.coverage=v_coverage and s.result_hash=p_snapshot->>'result_hash' and s.canonical_result::jsonb=immutable;
    if result_id is null then raise exception 'conflicting extraction result' using errcode='23505'; end if;
    insert into private.extraction_receipts values(e.id,x.id,e.lease_token,result_id,p_snapshot->>'result_hash')
      on conflict(execution_id) do nothing;
    if not exists(select 1 from private.extraction_receipts r where r.execution_id=e.id and r.snapshot_id=result_id and r.result_hash=p_snapshot->>'result_hash') then
      raise exception 'conflicting execution receipt' using errcode='23505'; end if;
    return result_id;
  end if;

  n := 0;
  for item in select value from jsonb_array_elements(c->'elements') loop
    if jsonb_typeof(item->'text') is distinct from 'string' or jsonb_typeof(item->'is_header_footer') is distinct from 'boolean' or jsonb_typeof(item->'page') is distinct from 'number' or jsonb_typeof(item->'box') is distinct from 'number' or (item->>'box')::integer < 0 or jsonb_typeof(item->'boxclass') is distinct from 'string' or (item->>'page')::integer not between first_page and last_page or length(item->>'text') > 100000
      or jsonb_typeof(item->'bbox') is distinct from 'array' or jsonb_array_length(item->'bbox') <> 4
      or (item->'bbox'->>2)::numeric < (item->'bbox'->>0)::numeric or (item->'bbox'->>3)::numeric < (item->'bbox'->>1)::numeric
      then raise exception 'invalid native element' using errcode='22023'; end if;
    insert into public.extraction_elements values(result_id,d.owner_id,item->>'id',n,(item->>'page')::integer,item);
    n := n+1;
  end loop;
  n := 0;
  for item in select value from jsonb_array_elements(c->'chunks') loop
    if jsonb_typeof(item->'text') is distinct from 'string' or jsonb_typeof(item->'content_hash') is distinct from 'string' or jsonb_typeof(item->'metadata') is distinct from 'object' or jsonb_typeof(item->'metadata'->'page_start') is distinct from 'number' or jsonb_typeof(item->'metadata'->'page_end') is distinct from 'number' or jsonb_typeof(item->'metadata'->'bboxes') is distinct from 'array' or (item->'metadata'->>'page_start')::integer < first_page or (item->'metadata'->>'page_end')::integer > last_page
      or (item->'metadata'->>'page_start')::integer > (item->'metadata'->>'page_end')::integer
      or item->>'content_hash' !~ '^[0-9a-f]{64}$'
      or jsonb_typeof(item->'metadata'->'element_ids') is distinct from 'array' or jsonb_array_length(item->'metadata'->'element_ids') < 1
      or item->'metadata'->'ocr' is distinct from 'false'::jsonb
      then raise exception 'invalid native chunk' using errcode='22023'; end if;
    for ref in select jsonb_array_elements_text(item->'metadata'->'element_ids') loop
      if not exists(select 1 from public.extraction_elements el where el.snapshot_id=result_id and el.id=ref and el.page_number between (item->'metadata'->>'page_start')::integer and (item->'metadata'->>'page_end')::integer and not (el.native->>'is_header_footer')::boolean)
        then raise exception 'invalid chunk provenance' using errcode='22023'; end if;
    end loop;
    for box in select value from jsonb_array_elements(item->'metadata'->'bboxes') loop
      if jsonb_array_length(box) <> 5 or (box->>0)::integer not between (item->'metadata'->>'page_start')::integer and (item->'metadata'->>'page_end')::integer or (box->>3)::numeric < (box->>1)::numeric or (box->>4)::numeric < (box->>2)::numeric
        then raise exception 'invalid chunk geometry' using errcode='22023'; end if;
    end loop;
    insert into public.extraction_chunks values(result_id,d.owner_id,item->>'id',n,(item->'metadata'->>'page_start')::integer,(item->'metadata'->>'page_end')::integer,item);
    n := n+1;
  end loop;
  insert into private.extraction_receipts values(e.id,x.id,e.lease_token,result_id,p_snapshot->>'result_hash');
  return result_id;
end $$;
revoke all on function public.write_extraction_snapshot(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.write_extraction_snapshot(jsonb) to baselar_extractor_writer;

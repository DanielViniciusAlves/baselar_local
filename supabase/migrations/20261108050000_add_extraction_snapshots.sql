-- Immutable, private extraction results shared by chunking and reader windows.
create table public.extraction_snapshots (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  source_document_id uuid not null,
  document_version integer not null check (document_version > 0),
  schema_version text not null check (length(trim(schema_version)) between 1 and 64),
  extractor_release text not null check (length(trim(extractor_release)) between 1 and 128),
  source_hash text not null check (length(trim(source_hash)) between 1 and 128),
  result_hash text not null check (length(trim(result_hash)) between 1 and 128),
  page_count integer not null check (page_count between 1 and 10000),
  created_at timestamptz not null default now(),
  unique (source_document_id, document_version, schema_version, extractor_release),
  unique (id, owner_id),
  unique (id, source_document_id, document_version),
  foreign key (source_document_id, document_version)
    references public.source_documents (id, content_version) on delete cascade
);

alter table public.source_documents add column active_snapshot_id uuid;
alter table public.source_documents
  add constraint source_documents_active_snapshot_fk
  foreign key (active_snapshot_id, id, content_version)
  references public.extraction_snapshots (id, source_document_id, document_version);

create table public.extraction_pages (
  snapshot_id uuid not null references public.extraction_snapshots (id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  page_number integer not null check (page_number between 1 and 10000),
  width double precision not null check (width > 0 and width <= 100000),
  height double precision not null check (height > 0 and height <= 100000),
  rotation smallint not null default 0 check (rotation in (0, 90, 180, 270)),
  crop_box jsonb not null,
  primary key (snapshot_id, page_number),
  foreign key (snapshot_id, owner_id) references public.extraction_snapshots (id, owner_id) on delete cascade,
  check (jsonb_typeof(crop_box) = 'array' and jsonb_array_length(crop_box) = 4)
);

create table public.study_blocks (
  id text not null check (length(trim(id)) between 1 and 128),
  snapshot_id uuid not null references public.extraction_snapshots (id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  page_number integer not null check (page_number between 1 and 10000),
  ordinal integer not null check (ordinal >= 0),
  text_content text not null check (length(trim(text_content)) > 0 and length(text_content) <= 100000),
  role text not null check (role in ('heading', 'paragraph', 'list_item', 'table', 'caption', 'other')),
  running_matter text not null check (running_matter in ('none', 'candidate', 'repeated')),
  confidence real not null check (confidence between 0 and 1),
  geometry jsonb not null check (jsonb_typeof(geometry) = 'array' and jsonb_array_length(geometry) >= 1),
  primary key (snapshot_id, page_number, ordinal),
  unique (id, snapshot_id),
  foreign key (snapshot_id, owner_id) references public.extraction_snapshots (id, owner_id) on delete cascade,
  foreign key (snapshot_id, page_number) references public.extraction_pages (snapshot_id, page_number) on delete cascade
);

create index study_blocks_window_idx on public.study_blocks (snapshot_id, page_number, ordinal);
alter table public.extraction_snapshots enable row level security;
alter table public.extraction_pages enable row level security;
alter table public.study_blocks enable row level security;
revoke all on public.extraction_snapshots, public.extraction_pages, public.study_blocks from public, anon, authenticated;
-- No authenticated table grants: snapshot access is mediated by the Nuxt API.
grant select on public.extraction_snapshots, public.extraction_pages, public.study_blocks to service_role;
create policy extraction_snapshots_select_own on public.extraction_snapshots for select to authenticated using (owner_id = (select auth.uid()));
create policy extraction_pages_select_own on public.extraction_pages for select to authenticated using (owner_id = (select auth.uid()));
create policy study_blocks_select_own on public.study_blocks for select to authenticated using (owner_id = (select auth.uid()));
-- The owner-table coverage guard requires scoped policies for every verb.
-- Authenticated has SELECT privilege only, so these policies never grant writes.
create policy extraction_snapshots_insert_own on public.extraction_snapshots for insert to authenticated with check (owner_id = (select auth.uid()));
create policy extraction_snapshots_update_own on public.extraction_snapshots for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy extraction_snapshots_delete_own on public.extraction_snapshots for delete to authenticated using (owner_id = (select auth.uid()));
create policy extraction_pages_insert_own on public.extraction_pages for insert to authenticated with check (owner_id = (select auth.uid()));
create policy extraction_pages_update_own on public.extraction_pages for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy extraction_pages_delete_own on public.extraction_pages for delete to authenticated using (owner_id = (select auth.uid()));
create policy study_blocks_insert_own on public.study_blocks for insert to authenticated with check (owner_id = (select auth.uid()));
create policy study_blocks_update_own on public.study_blocks for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy study_blocks_delete_own on public.study_blocks for delete to authenticated using (owner_id = (select auth.uid()));

-- Extractor identity receives only EXECUTE on this function. The transaction
-- locks and fences the source version before writing any snapshot rows.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'baselar_extractor_writer') then
    execute 'create role baselar_extractor_writer login';
  end if;
end $$;

create or replace function private.prevent_extraction_snapshot_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'extraction snapshots are immutable' using errcode = '23514';
end;
$$;

create trigger extraction_snapshots_immutable
before update on public.extraction_snapshots
for each row execute function private.prevent_extraction_snapshot_update();
create trigger extraction_pages_immutable
before update on public.extraction_pages
for each row execute function private.prevent_extraction_snapshot_update();
create trigger study_blocks_immutable
before update on public.study_blocks
for each row execute function private.prevent_extraction_snapshot_update();

create or replace function private.clear_removed_document_snapshot_pointer()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = 'removed' and old.status <> 'removed' then
    new.active_snapshot_id := null;
  end if;
  return new;
end;
$$;

create trigger source_documents_clear_removed_snapshot_pointer
before update of status on public.source_documents
for each row execute function private.clear_removed_document_snapshot_pointer();

create or replace function private.delete_removed_document_snapshot()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = 'removed' and old.status <> 'removed' then
    delete from public.extraction_snapshots where source_document_id = new.id;
  end if;
  return null;
end;
$$;

create trigger source_documents_delete_removed_snapshot
after update of status on public.source_documents
for each row execute function private.delete_removed_document_snapshot();

create or replace function public.write_extraction_snapshot(
  p_source_document_id uuid,
  p_document_version integer,
  p_schema_version text,
  p_extractor_release text,
  p_source_hash text,
  p_result_hash text,
  p_pages jsonb,
  p_blocks jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_source_hash text;
  v_page_count integer;
  v_snapshot_id uuid;
  v_page jsonb;
  v_block jsonb;
begin
  if jsonb_typeof(p_pages) <> 'array' or jsonb_typeof(p_blocks) <> 'array'
     or jsonb_array_length(p_pages) < 1 or jsonb_array_length(p_pages) > 10000
     or jsonb_array_length(p_blocks) < 1 or jsonb_array_length(p_blocks) > 100000 then
    raise exception 'invalid snapshot bounds' using errcode = '22023';
  end if;
  v_page_count := jsonb_array_length(p_pages);
  select d.owner_id, d.content_hash into v_owner_id, v_source_hash
    from public.source_documents d
   where d.id = p_source_document_id
     and d.content_version = p_document_version
     and d.status <> 'removed'
   for update;
  if not found then
    raise exception 'source version is no longer writable' using errcode = '40001';
  end if;
  if p_source_hash <> v_source_hash then
    raise exception 'source hash does not match the persisted document' using errcode = '22023';
  end if;

  insert into public.extraction_snapshots (
    owner_id, source_document_id, document_version, schema_version,
    extractor_release, source_hash, result_hash, page_count
  ) values (
    v_owner_id, p_source_document_id, p_document_version, p_schema_version,
    p_extractor_release, p_source_hash, p_result_hash, v_page_count
  ) on conflict (source_document_id, document_version, schema_version, extractor_release)
    do nothing returning id into v_snapshot_id;
  if v_snapshot_id is null then
    select id into v_snapshot_id from public.extraction_snapshots
     where source_document_id = p_source_document_id and document_version = p_document_version
       and schema_version = p_schema_version and extractor_release = p_extractor_release;
    if not exists (select 1 from public.extraction_snapshots
      where id = v_snapshot_id and source_hash = p_source_hash and result_hash = p_result_hash
        and page_count = v_page_count) then
      raise exception 'snapshot identity conflicts with persisted result' using errcode = '23505';
    end if;
    update public.source_documents set active_snapshot_id = v_snapshot_id
     where id = p_source_document_id and content_version = p_document_version and status <> 'removed';
    return v_snapshot_id;
  end if;

  for v_page in select value from jsonb_array_elements(p_pages) loop
    insert into public.extraction_pages (snapshot_id, owner_id, page_number, width, height, rotation, crop_box)
    values (v_snapshot_id, v_owner_id, (v_page->>'pageNumber')::integer,
      (v_page->>'width')::double precision, (v_page->>'height')::double precision,
      coalesce((v_page->>'rotation')::smallint, 0), v_page->'cropBox');
  end loop;
  for v_block in select value from jsonb_array_elements(p_blocks) loop
    insert into public.study_blocks (id, snapshot_id, owner_id, page_number, ordinal, text_content, role, running_matter, confidence, geometry)
    values (v_block->>'id', v_snapshot_id, v_owner_id, (v_block->>'pageNumber')::integer,
      (v_block->>'ordinal')::integer, v_block->>'text', v_block->>'role',
      v_block->>'runningMatter', (v_block->>'confidence')::real, coalesce(v_block->'geometry', '[]'::jsonb));
  end loop;
  update public.source_documents set active_snapshot_id = v_snapshot_id
   where id = p_source_document_id and content_version = p_document_version and status <> 'removed';
  return v_snapshot_id;
end;
$$;

revoke all on function public.write_extraction_snapshot(uuid, integer, text, text, text, text, jsonb, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.write_extraction_snapshot(uuid, integer, text, text, text, text, jsonb, jsonb) to baselar_extractor_writer;

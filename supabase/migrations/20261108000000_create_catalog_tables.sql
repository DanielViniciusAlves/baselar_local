-- Platform catalog and user exam-context persistence.
--
-- Catalog rows are platform-owned and read-only to authenticated clients.
-- User exam contexts are private and scoped to auth.uid(). Baseline source
-- revisions use (exam, source_key, content_version) as their stable logical
-- identity so a corrected source can be reindexed without changing the exam
-- context that selected the exam.

create table public.exams (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug = lower(slug) and length(slug) between 2 and 120),
  name text not null check (length(trim(name)) > 0),
  description text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger exams_set_updated_at
before update on public.exams
for each row
execute function private.set_updated_at();

create table public.baseline_sources (
  id uuid primary key default gen_random_uuid(),
  exam_id uuid not null references public.exams (id) on delete cascade,
  source_key text not null check (length(trim(source_key)) > 0),
  content_version integer not null default 1 check (content_version > 0),
  content_hash text not null check (length(trim(content_hash)) > 0),
  title text not null check (length(trim(title)) > 0),
  format text not null check (format in ('pdf', 'text', 'markdown')),
  source_kind text not null default 'baseline' check (source_kind = 'baseline'),
  visibility text not null default 'baseline' check (visibility = 'baseline'),
  indexing_status text not null default 'queued'
    check (indexing_status in ('queued', 'processing', 'ready', 'failed', 'removed')),
  origin text not null check (origin in ('platform', 'public')),
  publisher text,
  source_url text,
  license_name text not null check (length(trim(license_name)) > 0),
  license_url text,
  attribution text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (exam_id, source_key, content_version),
  unique (exam_id, content_hash),
  check (
    origin <> 'public'
    or (
      length(trim(coalesce(publisher, ''))) > 0
      and length(trim(coalesce(source_url, ''))) > 0
    )
  )
);

create trigger baseline_sources_set_updated_at
before update on public.baseline_sources
for each row
execute function private.set_updated_at();

create index baseline_sources_exam_status_idx
  on public.baseline_sources (exam_id, indexing_status)
  where indexing_status <> 'removed';

create index baseline_sources_content_hash_idx
  on public.baseline_sources (content_hash);

create table public.user_exam_contexts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  exam_id uuid not null references public.exams (id) on delete cascade,
  selected_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, exam_id)
);

create trigger user_exam_contexts_set_updated_at
before update on public.user_exam_contexts
for each row
execute function private.set_updated_at();

create index user_exam_contexts_owner_idx
  on public.user_exam_contexts (owner_id, updated_at desc);

create index user_exam_contexts_exam_idx
  on public.user_exam_contexts (exam_id);

-- Catalog tables are readable by signed-in users and writable only by the
-- server's service role. RLS is still enabled so direct client access remains
-- fail-closed if grants or policies are changed later.
alter table public.exams enable row level security;
alter table public.baseline_sources enable row level security;

revoke all on public.exams from public, anon, authenticated;
revoke all on public.baseline_sources from public, anon, authenticated;
grant select on public.exams, public.baseline_sources to authenticated;
grant all on public.exams, public.baseline_sources to service_role;

create policy "exams_select_authenticated" on public.exams
  for select to authenticated
  using (true);

create policy "baseline_sources_select_authenticated" on public.baseline_sources
  for select to authenticated
  using (indexing_status <> 'removed');

-- A context is a user-owned selection, not a catalog record.
alter table public.user_exam_contexts enable row level security;

revoke all on public.user_exam_contexts from public, anon, authenticated;
grant select, insert, update, delete on public.user_exam_contexts to authenticated;
grant select, insert, update, delete on public.user_exam_contexts to service_role;

create policy "user_exam_contexts_select_own" on public.user_exam_contexts
  for select to authenticated
  using (owner_id = (select auth.uid()));

create policy "user_exam_contexts_insert_own" on public.user_exam_contexts
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

create policy "user_exam_contexts_update_own" on public.user_exam_contexts
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy "user_exam_contexts_delete_own" on public.user_exam_contexts
  for delete to authenticated
  using (owner_id = (select auth.uid()));

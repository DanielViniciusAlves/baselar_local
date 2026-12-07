-- Ownership and Row Level Security foundation.
--
-- User-owned records always carry `owner_id` referencing `auth.users`. The
-- canonical policies below are the only browser-facing access path; server
-- repositories still apply their own owner filters as defence in depth.

create schema if not exists private;

create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- Storage object names must be plain, relative paths. Reject absolute paths,
-- dot segments, duplicated separators, backslashes, and encoded traversal.
create or replace function private.is_safe_storage_path(name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select $1 is not null
    and $1 <> ''
    and left($1, 1) <> '/'
    and right($1, 1) <> '/'
    and position(chr(92) in $1) = 0
    and position('//' in $1) = 0
    and position('%2e' in lower($1)) = 0
    and position('%2f' in lower($1)) = 0
    and position('%5c' in lower($1)) = 0
    and not exists (
      select 1
      from unnest(string_to_array($1, '/')) as segments(segment)
      where segment in ('', '.', '..')
    );
$$;

-- Minimal user-owned table used to prove the ownership contract before feature
-- tables land. A user has exactly one workspace in the MVP.
create table public.workspaces (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users (id) on delete cascade,
  name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger workspaces_set_updated_at
before update on public.workspaces
for each row
execute function private.set_updated_at();

alter table public.workspaces enable row level security;

revoke all on public.workspaces from public, anon, authenticated;

grant select, insert, update, delete on public.workspaces to authenticated;
grant select, insert, update, delete on public.workspaces to service_role;

create policy "workspaces_select_own" on public.workspaces
  for select to authenticated
  using (owner_id = (select auth.uid()));

create policy "workspaces_insert_own" on public.workspaces
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

create policy "workspaces_update_own" on public.workspaces
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy "workspaces_delete_own" on public.workspaces
  for delete to authenticated
  using (owner_id = (select auth.uid()));

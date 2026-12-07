begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(10);

-- Every public table with an ownership column must enable RLS.
select is(
  (
    select count(*)::int
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
      and exists (
        select 1
        from pg_attribute a
        where a.attrelid = c.oid
          and a.attname in ('owner_id', 'user_id')
          and a.attnum > 0
          and not a.attisdropped
      )
      and not c.relrowsecurity
  ),
  0,
  'every public owner table has row level security enabled'
);

-- Every owner table needs a policy for each verb, scoped to the owner column
-- and granted to authenticated users.
create function pg_temp.owner_policy_violations()
returns integer
language sql
as $$
  with owner_tables as (
    select distinct c.oid, c.relname, a.attname as owner_column
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a
      on a.attrelid = c.oid
     and a.attname in ('owner_id', 'user_id')
     and a.attnum > 0
     and not a.attisdropped
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
  ),
  commands (cmd) as (
    values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE')
  ),
  missing as (
    select ot.relname, commands.cmd
    from owner_tables ot
    cross join commands
    where not exists (
      select 1
      from pg_policies p
      where p.schemaname = 'public'
        and p.tablename = ot.relname
        and p.cmd = commands.cmd
        and p.permissive = 'PERMISSIVE'
        and 'authenticated' = any (p.roles)
        and case commands.cmd
              when 'INSERT' then regexp_replace(
                lower(coalesce(p.with_check, '')),
                '\s+',
                '',
                'g'
              ) ~ (lower(ot.owner_column) || '=\(?(select)?auth\.uid\(\)')
              when 'UPDATE' then
                regexp_replace(lower(coalesce(p.qual, '')), '\s+', '', 'g')
                  ~ (lower(ot.owner_column) || '=\(?(select)?auth\.uid\(\)')
                and regexp_replace(lower(coalesce(p.with_check, '')), '\s+', '', 'g')
                  ~ (lower(ot.owner_column) || '=\(?(select)?auth\.uid\(\)')
              else regexp_replace(
                lower(coalesce(p.qual, '')),
                '\s+',
                '',
                'g'
              ) ~ (lower(ot.owner_column) || '=\(?(select)?auth\.uid\(\)')
            end
    )
  )
  select count(*)::int from missing;
$$;

-- The guard itself must catch an UPDATE policy that scopes USING to the owner
-- but allows ownership transfer through a permissive WITH CHECK.
create table public.coverage_guard_bad_update (
  owner_id uuid not null references auth.users (id) on delete cascade,
  name text
);

alter table public.coverage_guard_bad_update enable row level security;

create policy coverage_guard_bad_update_select on public.coverage_guard_bad_update
  for select to authenticated
  using (owner_id = (select auth.uid()));

create policy coverage_guard_bad_update_insert on public.coverage_guard_bad_update
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

create policy coverage_guard_bad_update_update on public.coverage_guard_bad_update
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (true);

create policy coverage_guard_bad_update_delete on public.coverage_guard_bad_update
  for delete to authenticated
  using (owner_id = (select auth.uid()));

select is(
  pg_temp.owner_policy_violations(),
  1,
  'coverage guard detects permissive update checks'
);

drop table public.coverage_guard_bad_update;

select is(
  pg_temp.owner_policy_violations(),
  0,
  'every public owner table has authenticated owner-scoped select/insert/update/delete policies'
);

-- Anonymous users must never receive owner-table policies or privileges.
with owner_tables as (
  select distinct c.oid, c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a
    on a.attrelid = c.oid
   and a.attname in ('owner_id', 'user_id')
   and a.attnum > 0
   and not a.attisdropped
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
)
select is(
  (
    select count(*)::int
    from pg_policies p
    join owner_tables ot
      on p.schemaname = 'public'
     and p.tablename = ot.relname
    where 'anon' = any (p.roles)
  ),
  0,
  'owner tables have no anon policies'
);

with owner_tables as (
  select distinct c.oid, c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a
    on a.attrelid = c.oid
   and a.attname in ('owner_id', 'user_id')
   and a.attnum > 0
   and not a.attisdropped
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
),
verbs (privilege) as (
  values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE')
),
violations as (
  select ot.relname, verbs.privilege
  from owner_tables ot
  cross join verbs
  where has_table_privilege('anon', ot.oid, verbs.privilege)
)
select is(
  (select count(*)::int from violations),
  0,
  'anon has no privileges on owner tables'
);

-- Ownership must be a non-null cascade reference to the authenticated user.
with owner_tables as (
  select distinct c.oid, c.relname, a.attname as owner_column, a.attnum as owner_attnum
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a
    on a.attrelid = c.oid
   and a.attname in ('owner_id', 'user_id')
   and a.attnum > 0
   and not a.attisdropped
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
),
violations as (
  select ot.relname
  from owner_tables ot
  join pg_attribute a
    on a.attrelid = ot.oid
   and a.attnum = ot.owner_attnum
  where not a.attnotnull
     or not exists (
       select 1
       from pg_constraint con
       where con.contype = 'f'
         and con.conrelid = ot.oid
         and con.confrelid = 'auth.users'::regclass
         and con.confdeltype = 'c'
         and ot.owner_attnum = any (con.conkey)
     )
)
select is(
  (select count(*)::int from violations),
  0,
  'owner columns are not null and cascade from auth.users'
);

-- Platform catalog tables carry no owner column. They are select-only for
-- authenticated users and writable only by the service role.
with catalog_tables as (
  select c.oid, c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
    and not exists (
      select 1
      from pg_attribute a
      where a.attrelid = c.oid
        and a.attname in ('owner_id', 'user_id')
        and a.attnum > 0
        and not a.attisdropped
    )
),
write_verbs (privilege) as (
  values ('INSERT'), ('UPDATE'), ('DELETE')
),
violations as (
  select ct.relname, write_verbs.privilege
  from catalog_tables ct
  cross join write_verbs
  where has_table_privilege('authenticated', ct.oid, write_verbs.privilege)
)
select is(
  (select count(*)::int from violations),
  0,
  'authenticated users cannot write platform catalog tables'
);

with catalog_tables as (
  select c.oid, c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
    and not exists (
      select 1
      from pg_attribute a
      where a.attrelid = c.oid
        and a.attname in ('owner_id', 'user_id')
        and a.attnum > 0
        and not a.attisdropped
    )
)
select is(
  (
    select count(*)::int
    from catalog_tables ct
    where not has_table_privilege('authenticated', ct.oid, 'SELECT')
  ),
  0,
  'authenticated users can select platform catalog tables'
);

with catalog_tables as (
  select c.oid, c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind in ('r', 'p')
    and not exists (
      select 1
      from pg_attribute a
      where a.attrelid = c.oid
        and a.attname in ('owner_id', 'user_id')
        and a.attnum > 0
        and not a.attisdropped
    )
),
write_verbs (privilege) as (
  values ('INSERT'), ('UPDATE'), ('DELETE')
),
violations as (
  select ct.relname, write_verbs.privilege
  from catalog_tables ct
  cross join write_verbs
  where not has_table_privilege('service_role', ct.oid, write_verbs.privilege)
)
select is(
  (select count(*)::int from violations),
  0,
  'service role can write platform catalog tables'
);

select is(
  (
    select count(*)::int
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'private'
      and c.relname = 'vector_smoke_test'
      and c.relkind in ('r', 'p')
      and not c.relrowsecurity
  ),
  1,
  'private.vector_smoke_test remains infrastructure-only and unprotected by RLS'
);

select * from finish();

rollback;

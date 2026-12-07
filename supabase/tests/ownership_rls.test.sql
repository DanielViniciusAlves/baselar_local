begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(20);

insert into auth.users (id, email, aud, role)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'owner-a@example.com', 'authenticated', 'authenticated'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'owner-b@example.com', 'authenticated', 'authenticated');

insert into public.workspaces (id, owner_id, name)
values
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'B workspace');

create function pg_temp.affected_rows(statement text)
returns integer
language plpgsql
as $$
declare
  affected integer;
begin
  execute statement;
  get diagnostics affected = row_count;
  return affected;
end;
$$;

-- User A starts without a workspace.
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';

select is(
  (select count(*)::int from public.workspaces),
  0,
  'user A cannot see user B workspace'
);

select lives_ok(
  $$ insert into public.workspaces (owner_id, name)
     values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'A workspace') $$,
  'user A can insert their own workspace'
);

select is(
  (select name from public.workspaces),
  'A workspace',
  'user A sees only their own workspace'
);

select is(
  pg_temp.affected_rows($$ update public.workspaces set name = 'A renamed'
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$),
  1,
  'user A can update their own workspace'
);

select throws_ok(
  $$ insert into public.workspaces (owner_id, name)
     values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Not mine') $$,
  '42501',
  null,
  'user A cannot insert a workspace owned by user B'
);

-- User B can only reach their own workspace.
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","role":"authenticated"}';

select is(
  (select count(*)::int from public.workspaces),
  1,
  'user B sees only their own workspace'
);

select is(
  (select count(*)::int from public.workspaces
   where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  0,
  'user B cannot select user A workspace by owner'
);

select is(
  pg_temp.affected_rows($$ update public.workspaces set name = 'Hijacked'
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$),
  0,
  'user B cannot update user A workspace'
);

select is(
  pg_temp.affected_rows($$ delete from public.workspaces
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$),
  0,
  'user B cannot delete user A workspace'
);

-- The owner can delete their own workspace.
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';

select is(
  pg_temp.affected_rows($$ delete from public.workspaces
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$),
  1,
  'user A can delete their own workspace'
);

select is(
  (select count(*)::int from public.workspaces),
  0,
  'user A sees no workspaces after deletion'
);

-- Anonymous requests have no workspace access.
reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

select throws_ok(
  $$ select count(*) from public.workspaces $$,
  '42501',
  null,
  'anon cannot select workspaces'
);

select throws_ok(
  $$ insert into public.workspaces (owner_id, name)
     values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Anon') $$,
  '42501',
  null,
  'anon cannot insert workspaces'
);

select throws_ok(
  $$ update public.workspaces set name = 'Anon' $$,
  '42501',
  null,
  'anon cannot update workspaces'
);

select throws_ok(
  $$ delete from public.workspaces $$,
  '42501',
  null,
  'anon cannot delete workspaces'
);

-- The service role is a server-only capability that bypasses RLS.
reset role;
set local role service_role;

select is(
  (select count(*)::int from public.workspaces),
  1,
  'service role can read all workspaces'
);

select lives_ok(
  $$ insert into public.workspaces (owner_id, name)
     values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'A service workspace') $$,
  'service role can insert any workspace'
);

select lives_ok(
  $$ update public.workspaces set name = 'Service renamed'
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$,
  'service role can update any workspace'
);

select lives_ok(
  $$ delete from public.workspaces
     where owner_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' $$,
  'service role can delete any workspace'
);

-- Deleting the auth user cascades to owned workspaces.
reset role;

delete from auth.users where id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

select is(
  (select count(*)::int from public.workspaces
   where owner_id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
  0,
  'deleting a user cascades to their workspace'
);

select * from finish();

rollback;

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

-- storage.objects refuses direct deletes unless this test-only switch is set.
set local storage.allow_delete_query = 'true';

-- Isolate fixtures from local smoke uploads; rollback restores existing objects.
delete from storage.objects where bucket_id in ('documents', 'audio', 'baseline');

select plan(32);

insert into auth.users (id, email, aud, role)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'owner-a@example.com', 'authenticated', 'authenticated'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'owner-b@example.com', 'authenticated', 'authenticated');

insert into storage.objects (bucket_id, name)
values
  ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-a/file.pdf'),
  ('documents', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/hash-b/file.pdf'),
  ('audio', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/fp-a/audio.mp3'),
  ('audio', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/fp-b/audio.mp3'),
  ('baseline', 'sources/exam-1/lesson.pdf');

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

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';

select is(
  (select count(*)::int from storage.objects where bucket_id = 'documents'),
  1,
  'user A sees only their own document objects'
);

select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-new/new.pdf') $$,
  'user A can upload under their own document path'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/hash-x/stolen.pdf') $$,
  '42501',
  null,
  'user A cannot upload under another user document path'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', '/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-x/leading.pdf') $$,
  '42501',
  null,
  'leading slash storage paths are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa//hash-x/empty.pdf') $$,
  '42501',
  null,
  'empty storage path segments are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-x/trailing/') $$,
  '42501',
  null,
  'trailing storage path separators are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/../hash-x/dotdot.pdf') $$,
  '42501',
  null,
  'dot segments in storage paths are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/%2e%2e/hash-x/encoded.pdf') $$,
  '42501',
  null,
  'encoded dot segments in storage paths are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash%2Fx/encoded.pdf') $$,
  '42501',
  null,
  'encoded slashes in storage paths are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash%5cx/encoded.pdf') $$,
  '42501',
  null,
  'encoded backslashes in storage paths are rejected'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-x/back\slash.pdf') $$,
  '42501',
  null,
  'backslashes in storage paths are rejected'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"ok":true}'::jsonb
     where bucket_id = 'documents'
       and name = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-a/file.pdf' $$),
  1,
  'user A can update their own document object'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"ok":false}'::jsonb
     where bucket_id = 'documents'
       and name = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/hash-b/file.pdf' $$),
  0,
  'user A cannot update another user document object'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects
     where bucket_id = 'documents'
       and name = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/hash-b/file.pdf' $$),
  0,
  'user A cannot delete another user document object'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects
     where bucket_id = 'documents'
       and name = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-new/new.pdf' $$),
  1,
  'user A can delete their own document object'
);

select is(
  (select count(*)::int from storage.objects where bucket_id = 'audio'),
  1,
  'user A sees only their own audio objects'
);

select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('audio', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/fp-new/audio.mp3') $$,
  'user A can upload under their own audio path'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('audio', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/fp-x/audio.mp3') $$,
  '42501',
  null,
  'user A cannot upload under another user audio path'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"ok":true}'::jsonb
     where bucket_id = 'audio'
       and name = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/fp-a/audio.mp3' $$),
  1,
  'user A can update their own audio object'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"ok":false}'::jsonb
     where bucket_id = 'audio'
       and name = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/fp-b/audio.mp3' $$),
  0,
  'user A cannot update another user audio object'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects
     where bucket_id = 'audio'
       and name = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/fp-b/audio.mp3' $$),
  0,
  'user A cannot delete another user audio object'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects
     where bucket_id = 'audio'
       and name = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/fp-new/audio.mp3' $$),
  1,
  'user A can delete their own audio object'
);

select is(
  (select count(*)::int from storage.objects where bucket_id = 'baseline'),
  1,
  'authenticated users can read baseline objects'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('baseline', 'sources/exam-1/forged.pdf') $$,
  '42501',
  null,
  'authenticated users cannot insert baseline objects'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"forged":true}'::jsonb
     where bucket_id = 'baseline' $$),
  0,
  'authenticated users cannot update baseline objects'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects where bucket_id = 'baseline' $$),
  0,
  'authenticated users cannot delete baseline objects'
);

reset role;
set local role anon;

select is(
  (select count(*)::int from storage.objects where bucket_id = 'documents'),
  0,
  'anon cannot see document objects'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('documents', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/hash-a/anon.pdf') $$,
  '42501',
  null,
  'anon cannot upload document objects'
);

reset role;
set local role service_role;

select is(
  (select count(*)::int from storage.objects where bucket_id = 'documents'),
  2,
  'service role can read every document object'
);

select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('baseline', 'sources/exam-2/added.pdf') $$,
  'service role can insert baseline objects'
);

select is(
  pg_temp.affected_rows($$ update storage.objects set metadata = '{"service":true}'::jsonb
     where bucket_id = 'documents' $$),
  2,
  'service role can update document objects'
);

select is(
  pg_temp.affected_rows($$ delete from storage.objects where bucket_id = 'baseline' $$),
  2,
  'service role can delete baseline objects'
);

select * from finish();

rollback;

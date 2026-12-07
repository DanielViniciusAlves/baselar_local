begin;

-- Seed fixtures are covered by seed.test.sql. Keep this contract test isolated
-- so its intentionally minimal catalog counts remain meaningful.
delete from public.baseline_sources;
delete from public.exams;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(26);

insert into auth.users (id, email, aud, role)
values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'catalog-a@example.com', 'authenticated', 'authenticated');

insert into public.exams (id, slug, name, description)
values (
  '11111111-1111-4111-8111-111111111111',
  'pf-administrative-agent',
  'Federal Administrative Agent',
  'A fixture exam for catalog and context coverage.'
);

insert into public.baseline_sources (
  exam_id,
  source_key,
  content_version,
  content_hash,
  title,
  format,
  indexing_status,
  origin,
  publisher,
  source_url,
  license_name,
  attribution
)
values (
  '11111111-1111-4111-8111-111111111111',
  'constitutional-law',
  1,
  'sha256:constitutional-law-v1',
  'Constitutional Law Notes',
  'markdown',
  'ready',
  'public',
  'Baselar Open Materials',
  'https://example.com/constitutional-law',
  'CC BY 4.0',
  'Baselar Open Materials'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated"}';

select is((select count(*)::int from public.exams), 1, 'authenticated users can browse exams');
select is((select count(*)::int from public.baseline_sources), 1, 'authenticated users can browse baseline sources');

select lives_ok(
  $$ insert into public.user_exam_contexts (owner_id, exam_id)
     values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111') $$,
  'a user can select an exam context'
);

select is((select count(*)::int from public.user_exam_contexts), 1, 'a user can read their exam context');

select throws_ok(
  $$ insert into public.exams (slug, name) values ('forged-exam', 'Forged Exam') $$,
  '42501', null,
  'authenticated users cannot create catalog exams'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'forged', 1, 'sha256:forged',
       'Forged', 'text', 'ready', 'platform', 'Unknown'
     ) $$,
  '42501', null,
  'authenticated users cannot create baseline sources'
);

select throws_ok(
  $$ insert into public.user_exam_contexts (owner_id, exam_id)
     values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '11111111-1111-4111-8111-111111111111') $$,
  '42501', null,
  'users cannot create an exam context for another owner'
);

select throws_ok(
  $$ insert into public.user_exam_contexts (owner_id, exam_id)
     values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '22222222-2222-4222-8222-222222222222') $$,
  '23503', null,
  'exam contexts cannot reference an unknown exam'
);

select throws_ok(
  $$ insert into public.user_exam_contexts (owner_id, exam_id)
     values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111') $$,
  '23505', null,
  'a user cannot select the same exam twice'
);

reset role;
set local role service_role;

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, publisher, source_url, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'constitutional-law', 1,
       'sha256:duplicate', 'Duplicate', 'markdown', 'ready', 'public',
       'Baselar Open Materials', 'https://example.com/duplicate', 'CC BY 4.0'
     ) $$,
  '23505', null,
  'a source key and version identify one baseline revision'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'bad-format', 1,
       'sha256:bad-format', 'Bad Format', 'docx', 'ready', 'public', 'CC BY 4.0'
     ) $$,
  '23514', null,
  'baseline sources reject unsupported formats'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin
     ) values (
       '11111111-1111-4111-8111-111111111111', 'missing-license', 1,
       'sha256:missing-license', 'Missing License', 'text', 'ready', 'public'
     ) $$,
  '23502', null,
  'public baseline sources require license metadata'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'bad-status', 1,
       'sha256:bad-status', 'Bad Status', 'text', 'indexed', 'platform', 'CC BY 4.0'
     ) $$,
  '23514', null,
  'baseline sources reject unknown indexing statuses'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'bad-version', 0,
       'sha256:bad-version', 'Bad Version', 'text', 'ready', 'platform', 'CC BY 4.0'
     ) $$,
  '23514', null,
  'baseline sources require a positive content version'
);

select throws_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'missing-provenance', 1,
       'sha256:missing-provenance', 'Missing Provenance', 'text',
       'ready', 'public', 'CC BY 4.0'
     ) $$,
  '23514', null,
  'public baseline sources require publisher and source URL metadata'
);

reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

select throws_ok($$ select count(*) from public.exams $$, '42501', null, 'anon cannot browse exams');
select throws_ok($$ select count(*) from public.baseline_sources $$, '42501', null, 'anon cannot browse baseline sources');
select throws_ok($$ select count(*) from public.user_exam_contexts $$, '42501', null, 'anon cannot browse exam contexts');

reset role;
set local role service_role;

select is((select count(*)::int from public.exams), 1, 'service role can read the catalog');

select lives_ok(
  $$ insert into public.exams (slug, name) values ('service-exam', 'Service Exam') $$,
  'service role can manage catalog exams'
);

select lives_ok(
  $$ insert into public.baseline_sources (
       exam_id, source_key, content_version, content_hash, title, format,
       indexing_status, origin, license_name
     ) values (
       '11111111-1111-4111-8111-111111111111', 'constitutional-law', 2,
       'sha256:constitutional-law-v2', 'Constitutional Law Notes v2',
       'markdown', 'queued', 'platform', 'CC BY 4.0'
     ) $$,
  'service role can add a corrected baseline revision'
);

select is(
  (select count(*)::int from pg_indexes
   where schemaname = 'public' and indexname = 'baseline_sources_exam_status_idx'),
  1,
  'baseline sources have an exam and status index'
);

select is(
  (select count(*)::int from pg_indexes
   where schemaname = 'public' and indexname = 'user_exam_contexts_owner_idx'),
  1,
  'exam contexts have an owner index'
);

select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and tablename = 'user_exam_contexts' and cmd = 'SELECT'
     and 'authenticated' = any (roles)),
  1,
  'exam contexts have an authenticated select policy'
);

select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and tablename = 'exams' and cmd = 'SELECT'
     and 'authenticated' = any (roles)),
  1,
  'exams have an authenticated select policy'
);

select is(
  (select count(*)::int from pg_policies
   where schemaname = 'public' and tablename = 'baseline_sources' and cmd = 'SELECT'
     and 'authenticated' = any (roles)),
  1,
  'baseline sources have an authenticated select policy'
);

select * from finish();

rollback;

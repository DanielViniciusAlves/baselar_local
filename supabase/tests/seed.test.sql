begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(16);

select is((select count(*)::int from public.exams), 3, 'seed provides three distinguishable fixture exams');
select is((select count(*)::int from public.baseline_sources), 2, 'seed provides two baseline source fixtures');
select is((select count(*)::int from public.exams where slug = 'pf-administrative-agent'), 1, 'administrative exam has a stable lookup slug');
select is((select count(*)::int from public.exams where slug = 'federal-revenue-auditor'), 1, 'revenue exam has a stable lookup slug');
select is((select count(*)::int from public.exams where slug = 'public-prosecutor'), 1, 'empty exam has a stable lookup slug');
select is((select count(*)::int from public.baseline_sources where source_key = 'administrative-law-basics' and content_version = 1), 1, 'administrative source has a stable key and version');
select is((select count(*)::int from public.baseline_sources where source_key = 'tax-law-basics' and content_version = 1), 1, 'revenue source has a stable key and version');
select is((select count(*)::int from public.baseline_sources where indexing_status = 'ready'), 2, 'fixture sources are ready for the local retrieval path');
select is((select count(*)::int from public.baseline_sources where origin = 'public' and license_name = 'CC BY 4.0'), 2, 'fixture sources retain public licensing metadata');
select is((select count(*)::int from public.baseline_sources where publisher is not null and source_url is not null and attribution is not null), 2, 'fixture sources retain provenance metadata');
select is((select count(*)::int from public.baseline_sources where metadata @> '{"fixture": true, "environment": "non-production"}'), 2, 'source fixtures are marked non-production');
select is((select count(*)::int from public.exams where metadata @> '{"fixture": true, "environment": "non-production"}'), 3, 'exam fixtures are marked non-production');
select is((select count(*)::int from public.baseline_sources where jsonb_typeof(metadata->'content') = 'string'), 2, 'source fixtures include representative local content');
select is((select count(*)::int from public.baseline_sources where metadata ? 'content_sha256' and content_hash like 'sha256:%'), 2, 'source fixtures retain content hashes');
select is((select count(*)::int from public.exams e left join public.baseline_sources s on s.exam_id = e.id where e.slug = 'public-prosecutor' and s.id is null), 1, 'empty exam has no baseline sources');
select is((select count(*)::int from public.baseline_sources s join public.exams e on e.id = s.exam_id where e.slug in ('pf-administrative-agent', 'federal-revenue-auditor')), 2, 'source fixtures are attached to the expected exams');

select * from finish();

rollback;

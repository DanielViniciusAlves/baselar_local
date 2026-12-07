-- Deterministic, non-production catalog fixtures for local development.
-- Stable IDs, slugs, source keys, and content hashes make repeated runs safe.
-- Embedded text is fictional local fixture content, not production material.
begin;

insert into public.exams (id, slug, name, description, metadata)
values
  ('11111111-1111-4111-8111-111111111111', 'pf-administrative-agent', 'Federal Administrative Agent', 'A non-production fixture exam for catalog and retrieval development.', jsonb_build_object('fixture', true, 'environment', 'non-production', 'fixture_key', 'exam-pf-administrative-agent-v1')),
  ('22222222-2222-4222-8222-222222222222', 'federal-revenue-auditor', 'Federal Revenue Auditor', 'A second non-production fixture exam for catalog scoping and empty-state coverage.', jsonb_build_object('fixture', true, 'environment', 'non-production', 'fixture_key', 'exam-federal-revenue-auditor-v1')),
  ('33333333-3333-4333-8333-333333333333', 'public-prosecutor', 'Public Prosecutor', 'A non-production fixture exam intentionally without baseline sources.', jsonb_build_object('fixture', true, 'environment', 'non-production', 'fixture_key', 'exam-public-prosecutor-empty-v1'))
on conflict (slug) do update
set name = excluded.name, description = excluded.description, metadata = excluded.metadata, updated_at = now();

insert into public.baseline_sources (
  exam_id, source_key, content_version, content_hash, title, format,
  indexing_status, origin, publisher, source_url, license_name, license_url,
  attribution, metadata
)
values
  (
    '11111111-1111-4111-8111-111111111111', 'administrative-law-basics', 1,
    'sha256:13977673ef5ef00e92fc583bffe563b9cdeb6dce0af70571de143bf02e08f2aa',
    'Administrative Law Basics (Fixture)', 'markdown', 'ready', 'public',
    'Baselar Fixture Materials', 'https://example.com/baselar/fixtures/administrative-law-basics',
    'CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/', 'Baselar Fixture Materials',
    jsonb_build_object('fixture', true, 'environment', 'non-production', 'fixture_key', 'source-pf-administrative-agent-administrative-law-basics-v1', 'content_sha256', '13977673ef5ef00e92fc583bffe563b9cdeb6dce0af70571de143bf02e08f2aa', 'content', 'Fixture-only constitutional law notes for the Federal Administrative Agent exam. The public administration acts within the limits of legality, impersonality, morality, publicity, and efficiency.')
  ),
  (
    '22222222-2222-4222-8222-222222222222', 'tax-law-basics', 1,
    'sha256:500e322159ca90c344401cec5708c544f97ca42a835c98c408357e6c391c851b',
    'Tax Law Basics (Fixture)', 'text', 'ready', 'public',
    'Baselar Fixture Materials', 'https://example.com/baselar/fixtures/tax-law-basics',
    'CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/', 'Baselar Fixture Materials',
    jsonb_build_object('fixture', true, 'environment', 'non-production', 'fixture_key', 'source-federal-revenue-auditor-tax-law-basics-v1', 'content_sha256', '500e322159ca90c344401cec5708c544f97ca42a835c98c408357e6c391c851b', 'content', 'Fixture-only tax law notes for the Federal Revenue Auditor exam. Tax assessments must identify the taxable event, the responsible party, and the legal basis used by the administration.')
  )
on conflict (exam_id, source_key, content_version) do update
set content_hash = excluded.content_hash, title = excluded.title, format = excluded.format,
    source_kind = excluded.source_kind, visibility = excluded.visibility,
    indexing_status = excluded.indexing_status, origin = excluded.origin,
    publisher = excluded.publisher, source_url = excluded.source_url,
    license_name = excluded.license_name, license_url = excluded.license_url,
    attribution = excluded.attribution, metadata = excluded.metadata, updated_at = now();

commit;

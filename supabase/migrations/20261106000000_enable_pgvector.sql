-- Baselar's first embedding contract is 768 dimensions. The provider/model stays
-- behind an application adapter, but persisted vectors must share one dimension.
create schema if not exists extensions;

create extension if not exists vector with schema extensions;

-- Infrastructure-only fixture used by `pnpm check:supabase`. Product tables are
-- introduced by later migrations when their owning feature is implemented.
create schema if not exists private;

create table if not exists private.vector_smoke_test (
  id bigint generated always as identity primary key,
  embedding extensions.vector(768) not null
);

create index if not exists vector_smoke_test_embedding_hnsw_idx
  on private.vector_smoke_test using hnsw (embedding extensions.vector_cosine_ops);

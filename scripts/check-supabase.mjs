import 'dotenv/config'
import postgres from 'postgres'

const databaseUrl = process.env.NUXT_SUPABASE_DB_URL
const migrationVersion = '20261106000000'

if (!databaseUrl) {
  console.error('Missing NUXT_SUPABASE_DB_URL in .env. Copy .env.example and start Supabase first.')
  process.exit(1)
}

const sql = postgres(databaseUrl, { max: 1, connect_timeout: 5 })

try {
  const [extension] = await sql`
    select n.nspname as schema_name
    from pg_extension e
    join pg_namespace n on n.oid = e.extnamespace
    where e.extname = 'vector'
  `

  if (extension?.schema_name !== 'extensions') {
    throw new Error('The vector extension is not installed in the extensions schema.')
  }

  const [index] = await sql`
    select 1
    from pg_indexes
    where schemaname = 'private'
      and tablename = 'vector_smoke_test'
      and indexname = 'vector_smoke_test_embedding_hnsw_idx'
  `

  if (!index) {
    throw new Error('The vector smoke-test HNSW index is missing. Run pnpm supabase:reset.')
  }

  const [migration] = await sql`
    select 1
    from supabase_migrations.schema_migrations
    where version = ${migrationVersion}
  `

  if (!migration) {
    throw new Error(`Migration ${migrationVersion} is not recorded. Run pnpm supabase:reset.`)
  }

  await sql.begin(async (transaction) => {
    await transaction`create temporary table vector_query_check (embedding extensions.vector(768)) on commit drop`
    await transaction`
      insert into vector_query_check (embedding)
      values
        (array_fill(1.0::real, array[768])::extensions.vector),
        (array_fill(-1.0::real, array[768])::extensions.vector)
    `

    const [nearest] = await transaction`
      select embedding <=> array_fill(1.0::real, array[768])::extensions.vector as distance
      from vector_query_check
      order by embedding <=> array_fill(1.0::real, array[768])::extensions.vector
      limit 1
    `

    if (Number(nearest?.distance) !== 0) {
      throw new Error('The vector cosine-distance query returned an unexpected result.')
    }
  })

  console.log(
    'Supabase health check passed: Postgres, extensions.vector, cosine HNSW index, and vector query are ready.',
  )
} catch (error) {
  console.error(
    `Supabase health check failed: ${error instanceof Error ? error.message : 'unknown error'}`,
  )
  process.exitCode = 1
} finally {
  await sql.end()
}

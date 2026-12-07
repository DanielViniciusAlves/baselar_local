import 'dotenv/config'
import postgres from 'postgres'

// Explicit local fixture adapter; never a production embedding provider.
const jobId = process.argv[2]
const databaseUrl = process.env.NUXT_SUPABASE_DB_URL
if (!jobId || !databaseUrl)
  throw new Error('Usage: NUXT_SUPABASE_DB_URL=... node scripts/run-local-indexing.mjs <job-id>')
const host = new URL(databaseUrl).hostname
if (!['localhost', '127.0.0.1', '[::1]'].includes(host))
  throw new Error('Local indexing requires a loopback database')
const sql = postgres(databaseUrl, { max: 1 })
try {
  const [row] = await sql`select public.claim_indexing_job(${jobId}::uuid) as claim`
  const claim = row.claim
  if (claim.kind !== 'work') {
    console.log(JSON.stringify(claim))
  } else {
    // Filled from the immutable extraction result, never reconstructed text.
    const chunks =
      await sql`select id from public.extraction_chunks where snapshot_id=${claim.snapshot_id}::uuid order by ordinal`
    const vectors = chunks.map((chunk) => ({
      native_chunk_id: chunk.id,
      embedding: Array.from({ length: 768 }, (_, index) => (index === 0 ? 1 : 0)),
    }))
    const result =
      await sql`select public.complete_indexing_job(${claim.dispatch_id}::uuid,${claim.execution_id}::uuid,${claim.lease_token}::uuid,'local-deterministic','1',${sql.json(vectors)}::jsonb) as result`
    console.log(JSON.stringify(result[0].result))
  }
} finally {
  await sql.end()
}

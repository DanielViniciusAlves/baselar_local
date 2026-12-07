import 'dotenv/config'
import postgres from 'postgres'

const databaseUrl = process.env.NUXT_SUPABASE_DB_URL
if (!databaseUrl)
  throw new Error('Usage: NUXT_SUPABASE_DB_URL=... node scripts/run-local-dispatcher.mjs')
const host = new URL(databaseUrl).hostname
if (!['localhost', '127.0.0.1', '[::1]'].includes(host))
  throw new Error('Local dispatch requires a loopback database')

const sql = postgres(databaseUrl, { max: 1 })
try {
  const rows = await sql`select * from public.claim_ingestion_dispatch_outbox(20, 60)`
  for (const row of rows) {
    console.log(
      JSON.stringify({
        dispatch_id: row.claim_ingestion_dispatch_outbox.dispatch_id,
        stage: row.claim_ingestion_dispatch_outbox.stage,
        idempotency_key: row.claim_ingestion_dispatch_outbox.idempotency_key,
      }),
    )
    await sql`select public.complete_ingestion_dispatch_outbox(
      ${row.claim_ingestion_dispatch_outbox.id}::uuid,
      ${row.claim_ingestion_dispatch_outbox.lease_token}::uuid
    )`
  }
} finally {
  await sql.end()
}

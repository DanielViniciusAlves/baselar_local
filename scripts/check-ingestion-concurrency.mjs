import 'dotenv/config'
import { randomUUID } from 'node:crypto'
import postgres from 'postgres'

const databaseUrl = process.env.NUXT_SUPABASE_DB_URL
if (!databaseUrl) {
  console.error('Missing NUXT_SUPABASE_DB_URL in .env. Start local Supabase first.')
  process.exit(1)
}

const sql = postgres(databaseUrl, { max: 4, connect_timeout: 5 })
const ownerId = randomUUID()
const contextId = randomUUID()
const retryDocumentId = randomUUID()
const retryJobId = randomUUID()
const removalDocumentId = randomUUID()
const removalJobId = randomUUID()
const examId = '11111111-1111-4111-8111-111111111111'
const ownerClaims = JSON.stringify({ sub: ownerId, role: 'authenticated' })

async function withRole(transaction, role, claims) {
  await transaction`set local role ${transaction(role)}`
  if (claims) await transaction`select set_config('request.jwt.claims', ${claims}, true)`
}

async function retry(jobId, applicationName) {
  return sql.begin(async (transaction) => {
    await transaction`select set_config('application_name', ${applicationName}, true)`
    await withRole(transaction, 'authenticated', ownerClaims)
    const [job] = await transaction`select * from public.retry_ingestion_job(${jobId})`
    return job
  })
}

async function claim(dispatchId, applicationName) {
  return sql.begin(async (transaction) => {
    await transaction`select set_config('application_name', ${applicationName}, true)`
    await withRole(transaction, 'service_role')
    const [{ result }] =
      await transaction`select public.claim_extraction_dispatch(${dispatchId}, 300) as result`
    return result
  })
}

function gate() {
  let open
  let locked
  const held = new Promise((resolve) => {
    locked = resolve
  })
  const waiting = new Promise((resolve) => {
    open = resolve
  })
  return { held, waiting, lock: locked, release: open }
}

const sleep = (milliseconds) =>
  new Promise((resolve) => {
    setTimeout(resolve, milliseconds)
  })

async function waitForLockWait(applicationName) {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const [waiting] = await sql`
      select pid from pg_stat_activity
       where application_name = ${applicationName} and wait_event_type = 'Lock'
    `
    if (waiting) return
    await sleep(10)
  }
  throw new Error(`Transaction ${applicationName} did not reach the expected lock wait.`)
}

try {
  await sql`
    insert into auth.users (id, email, aud, role)
    values (${ownerId}, ${`${ownerId}@example.test`}, 'authenticated', 'authenticated')
  `
  await sql`
    insert into public.user_exam_contexts (id, owner_id, exam_id)
    values (${contextId}, ${ownerId}, ${examId})
  `

  await sql`
    insert into public.source_documents (
      id, owner_id, exam_context_id, exam_id, title, format, content_hash, storage_path,
      status
    ) values (
      ${retryDocumentId}, ${ownerId}, ${contextId}, ${examId}, 'Retry race', 'pdf',
      ${`sha256:${retryDocumentId}`}, ${`${ownerId}/${retryDocumentId}/content.txt`}, 'failed'
    )
  `
  await sql`
    insert into public.ingestion_jobs (
      id, owner_id, exam_context_id, exam_id, source_document_id, document_version,
      status, attempt_count, failure_category, failure_message, last_error
    ) values (
      ${retryJobId}, ${ownerId}, ${contextId}, ${examId}, ${retryDocumentId}, 1,
      'failed', 1, 'extraction-failed', 'Safe fixture error.', 'Safe fixture error.'
    )
  `

  const retryGate = gate()
  const firstRetry = sql.begin(async (transaction) => {
    await withRole(transaction, 'authenticated', ownerClaims)
    const [job] = await transaction`select * from public.retry_ingestion_job(${retryJobId})`
    retryGate.lock()
    await retryGate.waiting
    return job
  })
  await retryGate.held
  const secondRetry = retry(retryJobId, 'baselar-retry-race')
  await waitForLockWait('baselar-retry-race')
  retryGate.release()
  const [firstRetriedJob, secondRetriedJob] = await Promise.all([firstRetry, secondRetry])
  if (
    firstRetriedJob.id !== secondRetriedJob.id ||
    firstRetriedJob.status !== 'queued' ||
    secondRetriedJob.status !== 'queued'
  ) {
    throw new Error('Concurrent retries did not resolve to the same queued job.')
  }

  await sql`
    insert into public.source_documents (
      id, owner_id, exam_context_id, exam_id, title, format, content_hash, storage_path
    ) values (
      ${removalDocumentId}, ${ownerId}, ${contextId}, ${examId}, 'Removal race', 'pdf',
      ${`sha256:${removalDocumentId}`}, ${`${ownerId}/${removalDocumentId}/content.txt`}
    )
  `
  await sql`
    insert into public.ingestion_jobs (
      id, owner_id, exam_context_id, exam_id, source_document_id, document_version
    ) values (${removalJobId}, ${ownerId}, ${contextId}, ${examId}, ${removalDocumentId}, 1)
  `

  const [{ dispatch_id: removalDispatchId }] = await sql`
    select public.create_ingestion_dispatch(${removalJobId}, 'fixture-native', ${`sha256:${'a'.repeat(64)}`}) as dispatch_id
  `

  const [{ dispatch_id: retryDispatchId }] = await sql`
    select public.create_ingestion_dispatch(${retryJobId}, 'fixture-native', ${`sha256:${'a'.repeat(64)}`}) as dispatch_id
  `
  const claimGate = gate()
  const firstClaim = sql.begin(async (transaction) => {
    await withRole(transaction, 'service_role')
    const [{ result }] =
      await transaction`select public.claim_extraction_dispatch(${retryDispatchId}, 300) as result`
    claimGate.lock()
    await claimGate.waiting
    return result
  })
  await claimGate.held
  const secondClaim = claim(retryDispatchId, 'baselar-duplicate-claim-race')
  await waitForLockWait('baselar-duplicate-claim-race')
  claimGate.release()
  const [firstClaimResult, secondClaimResult] = await Promise.all([firstClaim, secondClaim])
  if (firstClaimResult.kind !== 'work' || secondClaimResult.kind !== 'skip') {
    throw new Error('Concurrent duplicate claims acquired conflicting executions.')
  }

  const removeGate = gate()
  const removal = sql.begin(async (transaction) => {
    await withRole(transaction, 'authenticated', ownerClaims)
    const [job] = await transaction`select * from public.remove_ingestion_job(${removalJobId})`
    removeGate.lock()
    await removeGate.waiting
    return job
  })
  await removeGate.held
  const claimed = claim(removalDispatchId, 'baselar-remove-claim-race')
  await waitForLockWait('baselar-remove-claim-race')
  removeGate.release()
  const removedJob = await removal
  const removedClaim = await claimed
  if (removedJob.status !== 'removed' || removedClaim.kind !== 'skip') {
    throw new Error('A worker claim raced with removal and changed terminal state.')
  }

  console.log(
    'Ingestion concurrency checks passed: duplicate retries share one job; duplicate claims share one lease; removal wins over a waiting worker claim.',
  )
} catch (error) {
  console.error(
    `Ingestion concurrency checks failed: ${error instanceof Error ? error.message : 'unknown error'}`,
  )
  process.exitCode = 1
} finally {
  await sql`delete from auth.users where id = ${ownerId}`.catch(() => {})
  await sql.end()
}

import 'dotenv/config'
import { spawnSync } from 'node:child_process'
import { createBrowserClient } from '@supabase/ssr'
import { createClient } from '@supabase/supabase-js'
import postgres from 'postgres'

const appUrl = process.env.BASE_URL ?? 'http://localhost:3000'
const supabaseUrl = process.env.NUXT_PUBLIC_SUPABASE_URL
const supabaseAnonKey = process.env.NUXT_PUBLIC_SUPABASE_ANON_KEY
const serviceRoleKey = process.env.NUXT_SUPABASE_SERVICE_ROLE_KEY
const databaseUrl = process.env.NUXT_SUPABASE_DB_URL
if (!supabaseUrl || !supabaseAnonKey || !serviceRoleKey || !databaseUrl)
  throw new Error(
    'Missing local Supabase URL, anon key, service-role key, or database URL in .env.',
  )

function assert(condition, message) {
  if (!condition) throw new Error(message)
}

const cookieJar = new Map()
const supabase = createBrowserClient(supabaseUrl, supabaseAnonKey, {
  cookies: {
    getAll: () => [...cookieJar].map(([name, value]) => ({ name, value })),
    setAll: (cookies) =>
      cookies.forEach(({ name, value }) =>
        value ? cookieJar.set(name, value) : cookieJar.delete(name),
      ),
  },
})
const service = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } })
const database = postgres(databaseUrl, { max: 1 })
async function request(path, init = {}) {
  const cookie = [...cookieJar]
    .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
    .join('; ')
  return fetch(`${appUrl}${path}`, {
    ...init,
    headers: { ...(cookie ? { cookie } : {}), ...init.headers },
  })
}

assert(
  (await request('/api/documents/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa1001/reader?activePage=1'))
    .status === 401,
  'Anonymous reader request must return 401.',
)
const email = `reader-smoke-${crypto.randomUUID()}@example.test`
const { data: auth, error: authError } = await supabase.auth.signUp({
  email,
  password: 'Passw0rd!reader-smoke',
})
assert(
  !authError && auth.session,
  `Local sign-up failed: ${authError?.message ?? 'missing session'}`,
)

const catalogResponse = await request('/api/catalog/exams')
const catalog = await catalogResponse.json()
const contextResponse = await request('/api/catalog/context', {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ examId: catalog.data.exams[0].id }),
})
const context = await contextResponse.json()
function python(code, input = '') {
  const result = spawnSync('uv', ['run', '--project', 'pdf_service', 'python', '-c', code], {
    input,
    encoding: 'utf8',
    env: process.env,
  })
  assert(result.status === 0, 'Local Python native extraction fixture failed.')
  return result.stdout.trim()
}
const pdf = Buffer.from(
  python(`
import base64
import pymupdf
with pymupdf.open() as document:
    document.new_page().insert_text((72, 200), "Persisted native reader text.\\nSource geometry remains native.")
    print(base64.b64encode(document.tobytes(no_new_id=True)).decode())
`),
  'base64',
)
const form = new FormData()
form.set('examId', catalog.data.exams[0].id)
form.set('examContextId', context.data.context.id)
form.set('file', new Blob([pdf], { type: 'application/pdf' }), 'reader-fixture.pdf')
const uploadResponse = await request('/api/documents/upload', { method: 'POST', body: form })
const upload = await uploadResponse.json()
assert(
  uploadResponse.ok && upload.data?.document?.id,
  `Document upload failed: ${JSON.stringify(upload.error)}`,
)

const pendingResponse = await request(
  `/api/documents/${upload.data.document.id}/reader?activePage=1&runningMatterFilter=remove-more-repeated-text`,
)
const pending = await pendingResponse.json()
assert(
  pendingResponse.status === 202 && pending.data?.state === 'pending',
  `A queued document without a snapshot must return 202 pending (received ${pendingResponse.status}: ${JSON.stringify(pending)}).`,
)
assert(
  pending.data.sourceStatus === 'queued' && pending.data.jobStatus === 'queued',
  'Pending response must include source and job status.',
)
const invalidResponse = await request(
  `/api/documents/${upload.data.document.id}/reader?activePage=0`,
)
assert(invalidResponse.status === 400, 'Invalid active page must return 400.')

const source = await service
  .from('source_documents')
  .select('content_hash')
  .eq('id', upload.data.document.id)
  .eq('owner_id', auth.user.id)
  .single()
assert(
  !source.error && source.data?.content_hash,
  `Could not read uploaded source hash: ${source.error?.message ?? 'missing hash'}`,
)
await database`grant baselar_extractor_writer to postgres`
const [{ release, optionHash }] = [
  JSON.parse(
    python(`
import json
from importlib.metadata import version
from pdf_service.extractor import OPTION_HASH
print(json.dumps({"release":version("PyMuPDF"),"optionHash":OPTION_HASH}))
`),
  ),
]
const [job] =
  await database`select id from public.ingestion_jobs where source_document_id=${upload.data.document.id}::uuid`
const [dispatch] =
  await database`select public.create_ingestion_dispatch(${job.id}::uuid,${release},${optionHash}) as id`
const [claimed] =
  await database`select public.claim_extraction_dispatch(${dispatch.id}::uuid) as work`
const snapshot = JSON.parse(
  python(
    `
import base64,json,sys
from psycopg.conninfo import make_conninfo
from pdf_service.contracts import ExtractionSnapshot,ResourceLimits
from pdf_service.extractor import extract_pdf
from pdf_service.persistence import write_snapshot
payload=json.load(sys.stdin)
work=payload["work"]
snapshot=ExtractionSnapshot(dispatch_id=work["dispatch_id"],execution_id=work["execution_id"],lease_token=work["lease_token"],document_id=work["document_id"],document_version=work["document_version"],schema_version=work["schema_version"],extractor_release=work["extractor_release"],source_hash=work["source_hash"],option_hash=work["options_hash"],content=extract_pdf(base64.b64decode(payload["pdf"]),limits=ResourceLimits()))
result=write_snapshot(make_conninfo(payload["database"],options="-c role=baselar_extractor_writer"),snapshot,30)
print(json.dumps({"id":str(result),"hash":snapshot.result_hash}))
`,
    JSON.stringify({ database: databaseUrl, work: claimed.work, pdf: pdf.toString('base64') }),
  ),
)
assert(snapshot.id, 'Restricted RPC did not return a snapshot ID.')
// Publication requires verified outcome; persistence alone remains pending.
assert(
  (await request(`/api/documents/${upload.data.document.id}/reader?activePage=1`)).status === 202,
  'Unreported durable extraction must remain pending.',
)
await database`select public.report_extraction_outcome(${dispatch.id}::uuid,${claimed.work.execution_id}::uuid,${claimed.work.lease_token}::uuid,${snapshot.id}::uuid,${snapshot.hash})`
const availableResponse = await request(
  `/api/documents/${upload.data.document.id}/reader?activePage=1&runningMatterFilter=keep-more-text`,
)
const available = await availableResponse.json()
assert(
  availableResponse.status === 200 && available.data?.state === 'available',
  'A persisted snapshot must be available before ingestion reaches ready.',
)
assert(
  available.data.snapshot.pageCount === 1 &&
    available.data.elements[0]?.text.includes('Persisted native reader text.'),
  'Reader response must include snapshot metadata and persisted native elements.',
)
for (const filter of ['recommended', 'remove-more-repeated-text']) {
  const filterResponse = await request(
    `/api/documents/${upload.data.document.id}/reader?activePage=1&runningMatterFilter=${filter}`,
  )
  const filterBody = await filterResponse.json()
  assert(
    filterResponse.status === 200 &&
      filterBody.data.elements[0]?.text.includes('Persisted native reader text.'),
    `Reserved filter ${filter} must not omit native elements yet.`,
  )
}
const pastEndResponse = await request(
  `/api/documents/${upload.data.document.id}/reader?activePage=2`,
)
assert(pastEndResponse.status === 400, 'An active page beyond snapshot bounds must return 400.')

await supabase.auth.signOut({ scope: 'local' })
await database.end()
console.log(
  'Reader API smoke check passed: anonymous 401, queued 202 status, persisted 200 before ready, reserved filter acceptance, and invalid page 400.',
)

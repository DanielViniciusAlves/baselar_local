import 'dotenv/config'
import { generateKeyPairSync, randomBytes, randomUUID, sign } from 'node:crypto'
import { spawn } from 'node:child_process'
import { createWriteStream } from 'node:fs'
import { setTimeout as delay } from 'node:timers/promises'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createClient } from '@supabase/supabase-js'
import { createBrowserClient } from '@supabase/ssr'
import postgres from 'postgres'

// Local integration owns its Nuxt process and a trusted HTTPS proxy because the
// production downloader intentionally rejects HTTP and nonstandard TLS ports.
const dbUrl = process.env.NUXT_SUPABASE_DB_URL
const serviceKey = process.env.NUXT_SUPABASE_SERVICE_ROLE_KEY
const anonKey = process.env.NUXT_PUBLIC_SUPABASE_ANON_KEY
const storageUrl = process.env.NUXT_PUBLIC_SUPABASE_URL ?? 'http://127.0.0.1:54321'
const httpsRoot = join(process.cwd(), '.data', 'local-https', 'root.crt')
if (!dbUrl || !serviceKey || !anonKey)
  throw new Error('Configure local Supabase settings in .env first.')
if (
  ![dbUrl, storageUrl].every((value) =>
    ['localhost', '127.0.0.1', '[::1]'].includes(new URL(value).hostname),
  )
) {
  throw new Error(
    'This fixture provisions a temporary writer login and requires loopback-only local services.',
  )
}
const database = postgres(dbUrl, { max: 1 })
const service = createClient(storageUrl, serviceKey, { auth: { persistSession: false } })
const temporary = await mkdtemp(join(tmpdir(), 'baselar-http-'))
const commandTimeoutMs = 120_000
const requestTimeoutMs = 15_000
let owner = randomUUID()
let document
let job
let storagePath = ''
const audience = 'baselar-local-http-control'
const subject = 'local-worker-identity'
const writerPassword = randomBytes(24).toString('hex')
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
const jwks = {
  keys: [{ ...publicKey.export({ format: 'jwk' }), kid: 'integration', alg: 'RS256' }],
}
const header = Buffer.from(JSON.stringify({ kid: 'integration', alg: 'RS256' })).toString(
  'base64url',
)
function identity(overrides = {}) {
  const body = Buffer.from(
    JSON.stringify({
      iss: 'https://accounts.google.com',
      sub: subject,
      aud: audience,
      exp: Math.floor(Date.now() / 1000) + 600,
      ...overrides,
    }),
  ).toString('base64url')
  const message = `${header}.${body}`
  return `${message}.${sign('RSA-SHA256', Buffer.from(message), privateKey).toString('base64url')}`
}
function assert(condition, message) {
  if (!condition) throw new Error(message)
}
function redact(value) {
  let result = value
  for (const [key, secret] of Object.entries(process.env)) {
    if (secret && /key|token|password|secret|url/i.test(key))
      result = result.replaceAll(secret, '<REDACTED>')
  }
  return result.replace(/Bearer\s+[^\s"']+/gi, 'Bearer <REDACTED>')
}
async function execute(command, args, env = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, {
      env: { ...process.env, ...env },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let output = ''
    const timeout = setTimeout(() => {
      child.kill('SIGTERM')
      setTimeout(() => child.kill('SIGKILL'), 2_000).unref()
      reject(new Error(`${command} timed out after ${commandTimeoutMs}ms`))
    }, commandTimeoutMs)
    child.stdout.on('data', (data) => {
      output += data
    })
    child.stderr.on('data', (data) => {
      output += data
    })
    child.on('error', (error) => {
      clearTimeout(timeout)
      reject(error)
    })
    child.on('close', (code) => {
      clearTimeout(timeout)
      code === 0
        ? resolve(output.trim())
        : reject(new Error(`${command} failed (${code}): ${redact(output.slice(-4000))}`))
    })
  })
}
function request(url, init = {}) {
  return fetch(url, { ...init, signal: AbortSignal.timeout(requestTimeoutMs) })
}
async function stage(name, operation) {
  const started = Date.now()
  console.log(`[pdf-http] ${name}: started`)
  try {
    const result = await operation()
    console.log(`[pdf-http] ${name}: completed in ${Date.now() - started}ms`)
    return result
  } catch (error) {
    console.error(`[pdf-http] ${name}: failed after ${Date.now() - started}ms`)
    throw error
  }
}
let nuxt
try {
  await execute('pnpm', ['local:https:check'])
  console.log('[pdf-http] shared HTTPS gateway is ready')
  console.log('[pdf-http] reading pinned extractor release and option hash')
  const release = await execute('uv', [
    'run',
    '--project',
    'pdf_service',
    'python',
    '-c',
    'from importlib.metadata import version; print(version("PyMuPDF"))',
  ])
  const optionHash = await execute('uv', [
    'run',
    '--project',
    'pdf_service',
    'python',
    '-c',
    'from pdf_service.extractor import OPTION_HASH; print(OPTION_HASH)',
  ])
  const pdfPath = join(temporary, 'fixture.pdf')
  console.log('[pdf-http] generating minimal PDF fixture')
  await execute('uv', [
    'run',
    '--project',
    'pdf_service',
    'python',
    '-c',
    'import pymupdf,sys; d=pymupdf.open(); p=d.new_page(); text="\\n".join(["Constitutional law study passage for native extraction and reader verification." for _ in range(30)]); p.insert_textbox((72,72,500,700), text); d.save(sys.argv[1])',
    pdfPath,
  ])
  const pdf = await readFile(pdfPath)
  const nuxtLog = createWriteStream(join(temporary, 'nuxt.log'))
  nuxt = spawn('pnpm', ['dev', '--host', '0.0.0.0', '--port', '3102'], {
    env: {
      ...process.env,
      NUXT_IGNORE_LOCK: '1',
      BASELAR_NUXT_BUILD_DIR: join(temporary, 'nuxt-build'),
      NODE_EXTRA_CA_CERTS: httpsRoot,
      NUXT_PUBLIC_SUPABASE_URL: 'https://localhost',
      NUXT_PDF_WORKER_AUDIENCE: audience,
      NUXT_PDF_WORKER_SUBJECTS: JSON.stringify([subject]),
      NUXT_PDF_WORKER_JWKS: JSON.stringify(jwks),
      NUXT_PDF_WORKER_RELEASE: release,
      NUXT_PDF_WORKER_OPTION_HASH: optionHash,
    },
    stdio: ['ignore', 'pipe', 'pipe'],
    detached: true,
  })
  nuxt.stdout.pipe(nuxtLog)
  nuxt.stderr.pipe(nuxtLog)
  let nuxtExit
  nuxt.once('exit', (code, signal) => {
    nuxtExit = { code, signal }
  })
  console.log(`[pdf-http] Nuxt pid ${nuxt.pid}; logs: ${join(temporary, 'nuxt.log')}`)
  for (let attempt = 0; attempt < 90; attempt++) {
    try {
      const result = await request('http://127.0.0.1:3102/auth')
      if (result.ok) break
    } catch {
      /* starting */
    }
    if (nuxtExit) throw new Error(`Nuxt exited early (${JSON.stringify(nuxtExit)})`)
    if (attempt === 89) throw new Error('Nuxt startup timed out after 90 seconds')
    await delay(1000)
  }
  console.log('[pdf-http] Nuxt is ready')
  const endpoint = 'http://127.0.0.1:3102/internal/pdf-worker/claim'
  for (const token of [
    '',
    identity({ exp: 1 }),
    identity({ aud: 'wrong' }),
    identity({ sub: 'wrong' }),
    `${identity()}x`,
  ]) {
    const response = await request(endpoint, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
      body: JSON.stringify({ dispatch_id: randomUUID() }),
    })
    assert(response.status === 401, 'Untrusted identity must receive 401 before resource access')
    assert(
      (await response.json()).error?.code === 'unauthorized',
      'Internal auth errors must use the safe JSON envelope',
    )
  }
  const invalid = await request(endpoint, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${identity()}` },
    body: JSON.stringify({ dispatch_id: randomUUID(), page_start: 1 }),
  })
  assert(
    invalid.status === 400,
    `Queue payload cannot choose page bounds (received ${invalid.status}: ${await invalid.text()})`,
  )
  const invalidOutcome = await request('http://127.0.0.1:3102/internal/pdf-worker/outcome', {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${identity()}` },
    body: JSON.stringify({
      kind: 'failed',
      dispatch_id: randomUUID(),
      execution_id: randomUUID(),
      lease_token: randomUUID(),
      failure_category: 'provider-private-error',
    }),
  })
  assert(
    invalidOutcome.status === 400,
    'Outcome rejects unknown failure categories before persistence',
  )
  const cookieJar = new Map()
  const browser = createBrowserClient(storageUrl, anonKey, {
    cookieOptions: { name: 'sb-localhost-auth-token' },
    cookies: {
      getAll: () => [...cookieJar].map(([name, value]) => ({ name, value })),
      setAll: (cookies) =>
        cookies.forEach(({ name, value }) =>
          value ? cookieJar.set(name, value) : cookieJar.delete(name),
        ),
    },
  })
  const { data: auth, error: authError } = await browser.auth.signUp({
    email: `http-worker-${owner}@example.test`,
    password: 'Passw0rd!http-worker-smoke',
  })
  assert(!authError && auth.session, 'Local owner signup must create a session')
  console.log('[pdf-http] authenticated owner signup completed')
  owner = auth.user.id
  const browserRequest = (path, init = {}) =>
    request(`http://127.0.0.1:3102${path}`, {
      ...init,
      headers: {
        cookie: [...cookieJar]
          .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
          .join('; '),
        ...init.headers,
      },
    })
  const browserClaim = await browserRequest('/internal/pdf-worker/claim', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ dispatch_id: randomUUID() }),
  })
  assert(
    browserClaim.status === 401,
    'Authenticated browser session must not authorize a workload claim',
  )
  const catalogResponse = await browserRequest('/api/catalog/exams')
  const catalog = await catalogResponse.json()
  assert(
    catalogResponse.ok && catalog.data?.exams?.length,
    `Authenticated catalog must return seeded exams (HTTP ${catalogResponse.status}, error ${catalog.error?.code ?? 'none'}, exams ${catalog.data?.exams?.length ?? 0})`,
  )
  const contextResponse = await browserRequest('/api/catalog/context', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ examId: catalog.data.exams[0].id }),
  })
  const context = await contextResponse.json()
  assert(
    contextResponse.ok && context.data?.context?.id,
    'Authenticated owner must select an exam context',
  )
  const form = new FormData()
  form.set('examId', catalog.data.exams[0].id)
  form.set('examContextId', context.data.context.id)
  form.set('file', new Blob([pdf], { type: 'application/pdf' }), 'native-http-fixture.pdf')
  const uploadResponse = await browserRequest('/api/documents/upload', {
    method: 'POST',
    body: form,
  })
  const upload = await uploadResponse.json()
  assert(
    uploadResponse.ok && upload.data?.document?.id,
    'Authenticated PDF upload must create durable queued work',
  )
  console.log('[pdf-http] authenticated PDF upload completed')
  document = upload.data.document.id
  job = upload.data.document.jobId
  const [uploadedSource] =
    await database`select storage_path from public.source_documents where id=${document}`
  storagePath = uploadedSource.storage_path
  const [dispatch] =
    await database`select public.create_ingestion_dispatch(${job},${release},${optionHash}) as id`
  await database.unsafe(`alter role baselar_extractor_writer login password '${writerPassword}'`)
  const writerUrl = new URL(dbUrl)
  writerUrl.username = 'baselar_extractor_writer'
  writerUrl.password = writerPassword
  console.log('[pdf-http] invoking Python worker through HTTPS control proxy')
  const result = await stage('Python extraction worker', () =>
    execute(
      'uv',
      [
        'run',
        '--project',
        'pdf_service',
        'python',
        '-c',
        `import os,sys,uuid,httpx
import google.oauth2.id_token
google.oauth2.id_token.fetch_id_token=lambda request,audience: os.environ["LOCAL_IDENTITY_TOKEN"]
from pdf_service.control import HttpControlClient
from pdf_service.settings import Settings
from pdf_service.operation import run_operation
settings=Settings()
original_report=HttpControlClient.report
def report(self,outcome):
 if outcome.kind=="failed": print("worker-failure",outcome.failure_category)
 return original_report(self,outcome)
HttpControlClient.report=report
try:
 with HttpControlClient(settings.control_url,settings.control_audience) as control:
  success=run_operation(uuid.UUID(sys.argv[-1]),settings,control)
 sys.exit(0 if success else 1)
except httpx.HTTPStatusError as error:
 print("control-http-error", error.response.status_code, error.request.url.path)
 sys.exit(1)
`,
        'extract',
        '--dispatch-id',
        dispatch.id,
      ],
      {
        PDF_WORKER_CONTROL_URL: 'https://localhost',
        PDF_WORKER_CONTROL_AUDIENCE: audience,
        PDF_WORKER_DATABASE_URL: writerUrl.toString(),
        PDF_WORKER_ALLOWED_STORAGE_HOSTS: 'localhost',
        LOCAL_IDENTITY_TOKEN: identity(),
        SSL_CERT_FILE: httpsRoot,
        REQUESTS_CA_BUNDLE: httpsRoot,
      },
    ),
  )
  assert(!result.includes('operation-failed'), 'Native extraction operation must succeed')
  const [source] =
    await database`select active_snapshot_id from public.source_documents where id=${document}`
  assert(source.active_snapshot_id, 'Verified full snapshot must be published')
  const [beforeIndex] =
    await database`select count(*) as chunks from public.extraction_chunks where snapshot_id=${source.active_snapshot_id}`
  console.log(
    `[pdf-http] verified snapshot ${source.active_snapshot_id} has ${beforeIndex.chunks} native chunks`,
  )
  const duplicate = await request(endpoint, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${identity()}` },
    body: JSON.stringify({ dispatch_id: dispatch.id }),
  })
  assert(
    duplicate.ok && (await duplicate.json()).kind === 'skip',
    'Completed dispatch delivery must skip',
  )
  console.log('[pdf-http] extraction verified; starting deterministic indexing')
  await execute('node', ['scripts/run-local-indexing.mjs', job])
  const [ready] =
    await database`select j.status as job_status,j.stage,d.status as source_status from public.ingestion_jobs j join public.source_documents d on d.id=j.source_document_id where j.id=${job}`
  const [counts] =
    await database`select (select count(*) from public.extraction_chunks where snapshot_id=${source.active_snapshot_id}) as native_count,(select count(*) from public.document_chunks where source_document_id=${document}) as chunk_count,(select count(*) from public.chunk_embeddings e join public.document_chunks c on c.id=e.chunk_id where c.source_document_id=${document}) as vector_count`
  assert(
    ready.job_status === 'ready' && ready.source_status === 'ready' && ready.stage === 'complete',
    'Only verified complete indexing can publish ready',
  )
  assert(
    Number(counts.native_count) > 0 &&
      counts.native_count === counts.chunk_count &&
      counts.chunk_count === counts.vector_count,
    `Every persisted native chunk must have a durable chunk and vector (native ${counts.native_count}, chunks ${counts.chunk_count}, vectors ${counts.vector_count})`,
  )
  const readerResponse = await browserRequest(`/api/documents/${document}/reader?activePage=1`)
  const reader = await readerResponse.json()
  assert(
    readerResponse.ok && reader.data?.state === 'available' && reader.data.elements?.length > 0,
    'Owner reader must serve persisted native extraction',
  )
  console.log(
    'PDF worker HTTP smoke passed: authenticated upload, signed workload fencing, scoped HTTPS download, native extraction, restricted write, verified outcome, duplicate skip, deterministic indexing, durable ready, owner reader.',
  )
} catch (error) {
  console.error(`[pdf-http] ${redact(error instanceof Error ? error.message : String(error))}`)
  if (nuxt?.pid) {
    try {
      const logs = await readFile(join(temporary, 'nuxt.log'), 'utf8')
      console.error(`[pdf-http] Nuxt log tail:\n${redact(logs.slice(-6000))}`)
    } catch {
      /* no Nuxt log was created */
    }
  }
  process.exitCode = 1
} finally {
  if (nuxt?.pid) {
    try {
      process.kill(-nuxt.pid, 'SIGTERM')
    } catch {
      /* already exited */
    }
    await Promise.race([new Promise((resolve) => nuxt.once('exit', resolve)), delay(3_000)])
    if (nuxt.exitCode === null) {
      try {
        process.kill(-nuxt.pid, 'SIGKILL')
      } catch {
        /* already exited */
      }
    }
  }
  await database`alter role baselar_extractor_writer nologin password null`.catch(() => {})
  if (storagePath)
    await service.storage
      .from('documents')
      .remove([storagePath])
      .catch(() => {})
  await database`delete from auth.users where id=${owner}`.catch(() => {})
  await database.end()
  await rm(temporary, { recursive: true, force: true })
}

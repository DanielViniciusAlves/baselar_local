import 'dotenv/config'
import { readFile } from 'node:fs/promises'
import { createBrowserClient } from '@supabase/ssr'

const appUrl = process.env.BASE_URL ?? 'http://localhost:3000'
const supabaseUrl = process.env.NUXT_PUBLIC_SUPABASE_URL
const supabaseAnonKey = process.env.NUXT_PUBLIC_SUPABASE_ANON_KEY
if (!supabaseUrl || !supabaseAnonKey)
  throw new Error('Missing NUXT_PUBLIC_SUPABASE_URL or NUXT_PUBLIC_SUPABASE_ANON_KEY in .env.')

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

async function request(path, init = {}) {
  const cookie = [...cookieJar]
    .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
    .join('; ')
  return fetch(`${appUrl}${path}`, {
    ...init,
    headers: { ...(cookie ? { cookie } : {}), ...init.headers },
  })
}

const anonymous = await request('/api/documents/upload', { method: 'POST' })
assert(anonymous.status === 401, 'Anonymous document upload must return 401.')

const email = `document-upload-smoke-${crypto.randomUUID()}@example.test`
const { data: authData, error: authError } = await supabase.auth.signUp({
  email,
  password: 'Passw0rd!document-upload-smoke',
})
assert(
  !authError && authData.session,
  `Local sign-up did not create a session: ${authError?.message ?? 'missing session'}`,
)

const examsResponse = await request('/api/catalog/exams')
const examsBody = await examsResponse.json()
assert(
  examsResponse.ok && examsBody.data?.exams?.[0]?.id,
  'Authenticated catalog listing did not return an exam.',
)
const contextResponse = await request('/api/catalog/context', {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ examId: examsBody.data.exams[0].id }),
})
const contextBody = await contextResponse.json()
assert(contextResponse.ok && contextBody.data?.context?.id, 'Could not select an exam context.')

const pdf = await readFile(new URL('../tests/fixtures/lord_of_the_rings.pdf', import.meta.url))
const form = new FormData()
form.set('examId', examsBody.data.exams[0].id)
form.set('examContextId', contextBody.data.context.id)
form.set('file', new Blob([pdf], { type: 'application/pdf' }), 'lord_of_the_rings.pdf')
const uploadResponse = await request('/api/documents/upload', { method: 'POST', body: form })
const uploadBody = await uploadResponse.json()
assert(
  uploadResponse.ok && uploadBody.data?.document?.id,
  `Authenticated PDF upload failed: ${JSON.stringify(uploadBody.error)}`,
)
assert(
  uploadBody.data.document.warnings.includes('images-present'),
  'Upload response did not report image content.',
)

const { data: stored, error: metadataError } = await supabase
  .from('source_documents')
  .select('metadata')
  .eq('id', uploadBody.data.document.id)
  .single()
assert(
  !metadataError && stored?.metadata?.pdfAnalysis?.pageCount > 0,
  `PDF analysis metadata was not persisted: ${metadataError?.message ?? 'missing metadata'}`,
)
assert(
  stored.metadata.warnings.includes('images-present'),
  'Persisted metadata did not retain the image warning.',
)

await supabase.auth.signOut({ scope: 'local' })
console.log(
  'Document upload smoke check passed: signed-out 401, authenticated PDF upload, response warning, and private analysis metadata.',
)

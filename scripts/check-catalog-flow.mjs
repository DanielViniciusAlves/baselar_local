import 'dotenv/config'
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

function request(path, options = {}) {
  const cookie = [...cookieJar]
    .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
    .join('; ')
  return fetch(`${appUrl}${path}`, {
    ...options,
    headers: {
      ...(options.body ? { 'content-type': 'application/json' } : {}),
      ...(cookie ? { cookie } : {}),
      ...options.headers,
    },
  })
}

const anonymous = await request('/api/catalog/exams')
assert(anonymous.status === 401, 'Anonymous catalog listing must be rejected.')

const email = `catalog-smoke-${crypto.randomUUID()}@example.test`
const { data, error } = await supabase.auth.signUp({ email, password: 'Passw0rd!catalog-smoke' })
assert(
  !error && data.session,
  `Local sign-up did not create a session: ${error?.message ?? 'missing session'}`,
)

const listing = await request('/api/catalog/exams')
const listingBody = await listing.json()
assert(
  listing.status === 200 && Array.isArray(listingBody.data?.exams),
  'Authenticated listing must return exams.',
)
const exam = listingBody.data.exams[0]
assert(
  exam?.id && Array.isArray(exam.sources),
  'Catalog response must expose shaped source summaries.',
)

const select = () =>
  request('/api/catalog/context', { method: 'POST', body: JSON.stringify({ examId: exam.id }) })
const firstSelection = await select()
const firstBody = await firstSelection.json()
assert(
  firstSelection.status === 200 && firstBody.data?.context?.id,
  'Exam selection must return a context identifier.',
)
const secondSelection = await select()
const secondBody = await secondSelection.json()
assert(
  secondSelection.status === 200 && secondBody.data.context.id === firstBody.data.context.id,
  'Repeated selection must be idempotent.',
)

const invalid = await request('/api/catalog/context', {
  method: 'POST',
  body: JSON.stringify({ examId: 'ffffffff-ffff-4fff-8fff-ffffffffffff' }),
})
assert(invalid.status === 404, 'Unknown exam selection must return not found.')

await supabase.auth.signOut({ scope: 'local' })
console.log(
  'Catalog smoke check passed: anonymous rejection, listing, selection, idempotency, and invalid-exam handling are correct.',
)

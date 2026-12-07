import 'dotenv/config'
import { createBrowserClient } from '@supabase/ssr'

const appUrl = process.env.BASE_URL ?? 'http://localhost:3000'
const supabaseUrl = process.env.NUXT_PUBLIC_SUPABASE_URL
const supabaseAnonKey = process.env.NUXT_PUBLIC_SUPABASE_ANON_KEY

if (!supabaseUrl || !supabaseAnonKey) {
  throw new Error('Missing NUXT_PUBLIC_SUPABASE_URL or NUXT_PUBLIC_SUPABASE_ANON_KEY in .env.')
}

function assert(condition, message) {
  if (!condition) throw new Error(message)
}

const cookieJar = new Map()
const supabase = createBrowserClient(supabaseUrl, supabaseAnonKey, {
  cookies: {
    getAll: () => [...cookieJar].map(([name, value]) => ({ name, value })),
    setAll: (cookies) => {
      for (const { name, value } of cookies) {
        if (value) cookieJar.set(name, value)
        else cookieJar.delete(name)
      }
    },
  },
})

function request(path) {
  const cookie = [...cookieJar]
    .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
    .join('; ')
  return fetch(`${appUrl}${path}`, {
    redirect: 'manual',
    headers: cookie ? { cookie } : undefined,
  })
}

const signedOutAuthPage = await request('/auth?next=%2F')
const signedOutAuthHtml = await signedOutAuthPage.text()
assert(signedOutAuthPage.status === 200, 'Signed-out auth page must not redirect.')
assert(
  signedOutAuthHtml.includes('type="email"'),
  'Signed-out auth page must render the sign-in form.',
)
assert(
  !signedOutAuthHtml.includes('type="submit" disabled=""'),
  'Signed-out auth form must be enabled.',
)

const signedOutProtectedRoute = await request('/')
assert(signedOutProtectedRoute.status === 302, 'Signed-out product route must redirect.')
assert(
  signedOutProtectedRoute.headers.get('location') === '/auth?next=%2F',
  'Protected-route redirect must preserve the requested path.',
)

const email = `auth-smoke-${crypto.randomUUID()}@example.test`
const { data, error } = await supabase.auth.signUp({
  email,
  password: 'Passw0rd!auth-smoke',
})
assert(
  !error && data.session,
  `Local sign-up did not create a session: ${error?.message ?? 'missing session'}`,
)

const authenticatedSession = await request('/api/auth/session')
const authenticatedSessionBody = await authenticatedSession.json()
assert(
  authenticatedSession.status === 200 && authenticatedSessionBody.data?.id,
  'Server did not resolve the authenticated user.',
)

const authenticatedProtectedRoute = await request('/')
assert(authenticatedProtectedRoute.status === 200, 'Authenticated product route must not redirect.')

const { error: signOutError } = await supabase.auth.signOut({ scope: 'local' })
assert(!signOutError, `Local sign-out failed: ${signOutError?.message}`)

const signedOutSession = await request('/api/auth/session')
const signedOutSessionBody = await signedOutSession.json()
assert(signedOutSessionBody.data === null, 'Server still resolved a user after sign-out.')

const signedOutRouteAfterLogout = await request('/')
assert(signedOutRouteAfterLogout.status === 302, 'Product route must redirect after sign-out.')

console.log(
  'Auth smoke check passed: auth page, redirects, server identity, and sign-out cookie cleanup are correct.',
)

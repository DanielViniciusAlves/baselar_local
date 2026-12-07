import { createServerClient } from '@supabase/ssr'
import { createClient, type SupabaseClient } from '@supabase/supabase-js'
import { getRequestHeaders, setCookie } from 'h3'

export function createSupabaseServerClient(
  event: Parameters<typeof getRequestHeaders>[0],
): SupabaseClient {
  const config = useRuntimeConfig(event)
  return createServerClient(config.public.supabaseUrl, config.public.supabaseAnonKey, {
    cookies: {
      getAll() {
        const cookies = getRequestHeaders(event).cookie ?? ''
        return cookies
          .split(';')
          .filter(Boolean)
          .map((entry) => {
            const separator = entry.indexOf('=')
            return {
              name: entry.slice(0, separator).trim(),
              value: decodeURIComponent(entry.slice(separator + 1).trim()),
            }
          })
      },
      setAll(cookies) {
        for (const cookie of cookies) {
          setCookie(event, cookie.name, cookie.value, cookie.options)
        }
      },
    },
  })
}

export function createSupabaseServiceClient(
  event: Parameters<typeof getRequestHeaders>[0],
): SupabaseClient {
  const config = useRuntimeConfig(event)
  if (!config.public.supabaseUrl || !config.supabaseServiceRoleKey) {
    throw new Error(
      'Missing server Supabase settings. Configure NUXT_PUBLIC_SUPABASE_URL and NUXT_SUPABASE_SERVICE_ROLE_KEY in .env.example.',
    )
  }
  return createClient(config.public.supabaseUrl, config.supabaseServiceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  })
}

export async function getAuthenticatedUser(event: Parameters<typeof getRequestHeaders>[0]) {
  const supabase = createSupabaseServerClient(event)
  const { data, error } = await supabase.auth.getClaims()
  if (error || !data?.claims?.sub) return null
  return {
    id: data.claims.sub,
    email: typeof data.claims.email === 'string' ? data.claims.email : undefined,
  }
}

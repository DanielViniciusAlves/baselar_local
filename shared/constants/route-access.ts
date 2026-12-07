export const PUBLIC_PAGE_ROUTES = ['/auth', '/auth/callback'] as const
export const PUBLIC_API_ROUTES = ['/api/auth/session'] as const
export const PUBLIC_ASSET_PREFIXES = [
  '/_nuxt/',
  '/_ipx/',
  '/__nuxt_error',
  '/favicon.ico',
  '/robots.txt',
] as const

export function isApiRoute(pathname: string) {
  return pathname === '/api' || pathname.startsWith('/api/')
}

export function isPublicRoute(pathname: string) {
  return (
    (PUBLIC_PAGE_ROUTES as readonly string[]).includes(pathname) ||
    (PUBLIC_API_ROUTES as readonly string[]).includes(pathname) ||
    PUBLIC_ASSET_PREFIXES.some((prefix) => {
      if (prefix === '/favicon.ico' || prefix === '/robots.txt') return pathname === prefix
      return pathname.startsWith(prefix)
    })
  )
}

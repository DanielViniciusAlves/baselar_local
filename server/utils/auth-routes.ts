export function isPublicAuthPath(pathname: string) {
  return pathname === '/auth' || pathname === '/auth/callback' || pathname === '/api/auth/session'
}

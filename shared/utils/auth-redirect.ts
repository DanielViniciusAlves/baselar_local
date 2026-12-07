export function safeAuthRedirect(value: unknown, fallback = '/') {
  if (typeof value !== 'string') return fallback

  try {
    const base = 'https://baselar.invalid'
    const redirect = new URL(value, base)
    if (redirect.origin !== base || !redirect.pathname.startsWith('/')) return fallback
    return `${redirect.pathname}${redirect.search}${redirect.hash}`
  } catch {
    return fallback
  }
}

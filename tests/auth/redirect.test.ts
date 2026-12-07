import { describe, expect, it } from 'vitest'
import { safeAuthRedirect } from '../../shared/utils/auth-redirect'
import { isPublicAuthPath } from '../../server/utils/auth-routes'

describe('safeAuthRedirect', () => {
  it('keeps an internal product path', () => {
    expect(safeAuthRedirect('/search?query=law')).toBe('/search?query=law')
  })

  it('rejects external and protocol-relative redirects', () => {
    expect(safeAuthRedirect('https://example.com')).toBe('/')
    expect(safeAuthRedirect('//example.com')).toBe('/')
    expect(safeAuthRedirect('/\\evil.example')).toBe('/')
  })

  it('recognizes auth routes independently of their query string', () => {
    expect(isPublicAuthPath(new URL('http://localhost/auth?next=%2F').pathname)).toBe(true)
    expect(isPublicAuthPath('/dashboard')).toBe(false)
  })
})

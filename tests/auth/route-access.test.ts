import { describe, expect, it } from 'vitest'
import {
  isApiRoute,
  isPublicRoute,
  PUBLIC_API_ROUTES,
  PUBLIC_ASSET_PREFIXES,
  PUBLIC_PAGE_ROUTES,
} from '../../shared/constants/route-access'

describe('route access classification', () => {
  it('allows only the authentication entry flow and known public assets', () => {
    expect(PUBLIC_PAGE_ROUTES).toEqual(['/auth', '/auth/callback'])
    expect(PUBLIC_API_ROUTES).toEqual(['/api/auth/session'])
    expect(PUBLIC_ASSET_PREFIXES).toEqual([
      '/_nuxt/',
      '/_ipx/',
      '/__nuxt_error',
      '/favicon.ico',
      '/robots.txt',
    ])

    for (const path of [
      '/auth',
      '/auth/callback',
      '/api/auth/session',
      '/_nuxt/app.js',
      '/_ipx/image',
      '/__nuxt_error',
      '/favicon.ico',
      '/robots.txt',
    ]) {
      expect(isPublicRoute(path), path).toBe(true)
    }
    for (const path of ['/favicon.ico.evil', '/robots.txt.evil']) {
      expect(isPublicRoute(path), path).toBe(false)
    }
  })

  it('denies product-looking paths by default', () => {
    for (const path of [
      '/',
      '/search',
      '/upload',
      '/documents',
      '/playback',
      '/exams',
      '/api/search',
      '/api/documents',
      '/api/playback',
      '/api/audio',
      '/api/jobs',
      '/api/dev/worker',
    ]) {
      expect(isPublicRoute(path), path).toBe(false)
    }
  })

  it('identifies API routes without making them public', () => {
    expect(isApiRoute('/api/search')).toBe(true)
    expect(isApiRoute('/api/auth/session')).toBe(true)
    expect(isApiRoute('/search')).toBe(false)
  })
})

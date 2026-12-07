import { afterEach, describe, expect, it, vi } from 'vitest'
import { requestGemini } from '../../server/services/gemini/client'

vi.mock('node:fs/promises', () => ({
  readFile: vi.fn().mockResolvedValue('synthetic-test-key'),
}))

afterEach(() => vi.unstubAllGlobals())

describe('Gemini billing failures', () => {
  it.each(['embedding', 'speech'] as const)(
    'reports billing without automatic retries for %s',
    async (operation) => {
      const fetch = vi
        .fn()
        .mockResolvedValue(new Response('private billing details', { status: 402 }))
      vi.stubGlobal('fetch', fetch)

      const error = await requestGemini(operation, {}).catch((failure: unknown) => failure)
      expect(error).toMatchObject({
        code: 'gemini-billing-required',
        statusCode: 402,
        retryable: false,
        message: expect.stringContaining('billing and credits'),
      })
      expect(String(error)).not.toContain('private billing details')
      expect(fetch).toHaveBeenCalledTimes(1)
    },
  )
})

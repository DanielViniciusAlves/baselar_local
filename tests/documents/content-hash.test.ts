import { describe, expect, it } from 'vitest'
import { contentHash } from '../../server/utils/content-hash'

describe('document content hash', () => {
  it('returns a stable SHA-256 digest with the storage prefix', () => {
    expect(contentHash(new TextEncoder().encode('abc'))).toBe(
      'sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    )
  })
})

import { describe, expect, it } from 'vitest'
import { findNativeExtraction } from '../../server/repositories/native-extraction'
import type { SupabaseClient } from '@supabase/supabase-js'

function fixture(count: number, expected = count, text?: string) {
  const ranges: number[] = []
  const client = {
    from(table: string) {
      const query = {
        select() {
          return query
        },
        eq() {
          return query
        },
        neq() {
          return query
        },
        order() {
          return query
        },
        async maybeSingle() {
          return {
            data:
              table === 'source_documents'
                ? { content_version: 1, active_snapshot_id: 'snapshot' }
                : {
                    id: 'snapshot',
                    diagnostics: { element_count: expected, chunk_count: expected },
                  },
          }
        },
        async range(start: number, end: number) {
          ranges.push(start)
          return {
            data: Array.from({ length: Math.max(0, Math.min(count, end + 1) - start) }, (_, i) => ({
              native: { id: String(start + i), text: text ?? `Native passage ${start + i}` },
            })),
          }
        },
      }
      return query
    },
  } as unknown as SupabaseClient
  return { client, ranges }
}
const input = {
  ownerId: 'owner',
  sourceDocumentId: 'doc',
  documentVersion: 1,
  snapshotId: 'snapshot',
}
describe('complete native extraction', () => {
  it('loads ordered sequences beyond the API row limit', async () => {
    const { client, ranges } = fixture(1201)
    const result = await findNativeExtraction(client, input)
    expect(result?.chunks).toHaveLength(1201)
    expect(result?.elements).toHaveLength(1201)
    expect(result?.chunks[1200]?.id).toBe('1200')
    expect(ranges).toContain(1000)
  })
  it('rejects incomplete sequences', async () => {
    await expect(findNativeExtraction(fixture(2, 3).client, input)).rejects.toThrow(
      'complete native extraction',
    )
  })
  it('rejects empty chunk sets', async () => {
    await expect(findNativeExtraction(fixture(0).client, input)).rejects.toThrow(
      'complete native extraction',
    )
  })
  it('rejects blank native passages', async () => {
    await expect(findNativeExtraction(fixture(1, 1, ' \n\t').client, input)).rejects.toThrow(
      'complete native extraction',
    )
  })
  it('rejects a stale document version', async () => {
    expect(
      await findNativeExtraction(fixture(1).client, { ...input, documentVersion: 2 }),
    ).toBeNull()
  })
  it('rejects another snapshot identity', async () => {
    expect(
      await findNativeExtraction(fixture(1).client, { ...input, snapshotId: 'stale' }),
    ).toBeNull()
  })
})

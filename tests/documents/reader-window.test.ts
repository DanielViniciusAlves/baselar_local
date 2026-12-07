import { describe, expect, it } from 'vitest'
import type { SupabaseClient } from '@supabase/supabase-js'
import {
  findReaderWindow,
  ReaderExtractionFailedError,
} from '../../server/services/document-reader'

function database(rows: Record<string, unknown>) {
  return {
    from(table: string) {
      const query = {
        select: () => query,
        eq: () => query,
        neq: () => query,
        gte: () => query,
        lte: () => query,
        order: () => query,
        maybeSingle: async () => ({ data: rows[table], error: null }),
        then: (resolve: (value: unknown) => unknown) => resolve({ data: rows[table], error: null }),
      }
      return query
    },
  } as unknown as SupabaseClient
}
const input = {
  ownerId: 'owner',
  documentId: 'document',
  activePage: 1,
  runningMatterFilter: 'recommended' as const,
}

describe('persisted native reader service', () => {
  it('returns pending when no full result has been published', async () => {
    expect(
      await findReaderWindow(
        database({
          source_documents: {
            id: 'document',
            content_version: 1,
            status: 'processing',
            active_snapshot_id: null,
          },
          ingestion_jobs: { status: 'processing' },
        }),
        input,
      ),
    ).toEqual({ state: 'pending', sourceStatus: 'processing', jobStatus: 'processing' })
  })
  it('returns a stable failure when extraction failed without a published full result', async () => {
    await expect(
      findReaderWindow(
        database({
          source_documents: {
            id: 'document',
            content_version: 1,
            status: 'failed',
            active_snapshot_id: null,
          },
          ingestion_jobs: { status: 'failed' },
        }),
        input,
      ),
    ).rejects.toBeInstanceOf(ReaderExtractionFailedError)
  })
  it('returns no content for an unavailable authorized source lookup', async () => {
    expect(await findReaderWindow(database({ source_documents: null }), input)).toBeNull()
  })

  it.each(['processing', 'failed'])(
    'serves native geometry while source is %s, without invented transforms or classification',
    async (status) => {
      const element = {
        id: 'e1',
        page: 1,
        box: 0,
        boxclass: 'text',
        text: 'Header',
        bbox: [1, 2, 30, 40],
        is_header_footer: true,
      }
      const result = await findReaderWindow(
        database({
          source_documents: {
            id: 'document',
            content_version: 1,
            status,
            active_snapshot_id: 'result',
          },
          extraction_snapshots: {
            id: 'result',
            document_version: 1,
            schema_version: '3',
            extractor_release: 'native',
            page_count: 1,
            coverage: { kind: 'full', page_start: 1, page_end: 1 },
            diagnostics: { page_count: 1 },
          },
          extraction_elements: [{ native: element }],
          extraction_chunks: [],
        }),
        input,
      )
      expect(result).toMatchObject({
        state: 'available',
        elements: [element],
        chunks: [],
        pageRange: { start: 1, end: 1 },
      })
      expect(result).not.toHaveProperty('pages')
      expect(result).not.toHaveProperty('blocks')
    },
  )
})

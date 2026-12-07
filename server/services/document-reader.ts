import type { SupabaseClient } from '@supabase/supabase-js'
import { READER_WINDOW_RADIUS, type ReaderWindow, type RunningMatterFilter } from './reader-window'

export class ReaderPageOutOfRangeError extends Error {
  constructor() {
    super('active page is outside the extraction snapshot')
    this.name = 'ReaderPageOutOfRangeError'
  }
}

export class ReaderExtractionFailedError extends Error {
  constructor() {
    super('document extraction failed')
    this.name = 'ReaderExtractionFailedError'
  }
}

export async function findReaderWindow(
  supabase: SupabaseClient,
  input: {
    ownerId: string
    documentId: string
    activePage: number
    runningMatterFilter: RunningMatterFilter
  },
): Promise<ReaderWindow | null> {
  const { data: document, error: documentError } = await supabase
    .from('source_documents')
    .select('id, content_version, status, active_snapshot_id')
    .eq('id', input.documentId)
    .eq('owner_id', input.ownerId)
    .neq('status', 'removed')
    .maybeSingle()
  if (documentError) throw documentError
  if (!document) return null

  if (!document.active_snapshot_id) {
    const { data: job, error: jobError } = await supabase
      .from('ingestion_jobs')
      .select('status')
      .eq('source_document_id', document.id)
      .eq('document_version', document.content_version)
      .eq('owner_id', input.ownerId)
      .maybeSingle()
    if (jobError) throw jobError
    if (document.status === 'failed' || job?.status === 'failed')
      throw new ReaderExtractionFailedError()
    return { state: 'pending', sourceStatus: document.status, jobStatus: job?.status }
  }

  const { data: snapshot, error: snapshotError } = await supabase
    .from('extraction_snapshots')
    .select(
      'id, document_version, schema_version, extractor_release, page_count, coverage, diagnostics',
    )
    .eq('id', document.active_snapshot_id)
    .eq('owner_id', input.ownerId)
    .eq('source_document_id', document.id)
    .eq('document_version', document.content_version)
    .eq('coverage->>kind', 'full')
    .maybeSingle()
  if (snapshotError) throw snapshotError
  if (!snapshot) throw new Error('active extraction snapshot is missing')
  if (input.activePage > snapshot.page_count) throw new ReaderPageOutOfRangeError()

  const firstPage = Math.max(1, input.activePage - READER_WINDOW_RADIUS)
  const lastPage = Math.min(snapshot.page_count, input.activePage + READER_WINDOW_RADIUS)
  const { data: elements, error: elementsError } = await supabase
    .from('extraction_elements')
    .select('native')
    .eq('snapshot_id', snapshot.id)
    .eq('owner_id', input.ownerId)
    .gte('page_number', firstPage)
    .lte('page_number', lastPage)
    .order('ordinal')
  if (elementsError) throw elementsError

  const { data: chunks, error: chunksError } = await supabase
    .from('extraction_chunks')
    .select('native')
    .eq('snapshot_id', snapshot.id)
    .eq('owner_id', input.ownerId)
    .lte('page_start', lastPage)
    .gte('page_end', firstPage)
    .order('ordinal')
  if (chunksError) throw chunksError

  // Reserved filters retain every native element, including headers/footers.
  // Retrieval chunks already carry the extractor's fixed exclusion policy.
  return {
    state: 'available',
    activePage: input.activePage,
    snapshot: {
      id: snapshot.id,
      documentVersion: snapshot.document_version,
      schemaVersion: snapshot.schema_version,
      extractorRelease: snapshot.extractor_release,
      pageCount: snapshot.page_count,
      coverage: snapshot.coverage,
      diagnostics: snapshot.diagnostics,
    },
    pageRange: { start: firstPage, end: lastPage },
    elements: (elements ?? []).map((row) => row.native),
    chunks: (chunks ?? []).map((row) => row.native),
  }
}

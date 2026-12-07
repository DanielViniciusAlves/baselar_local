import type { SupabaseClient } from '@supabase/supabase-js'
import type { NativeElement, NativeChunk } from '../services/reader-window'

export type NativeExtraction = {
  snapshotId: string
  elements: NativeElement[]
  chunks: NativeChunk[]
}
export type NativeExtractionLookup = {
  snapshotId: string
  ownerId: string
  sourceDocumentId: string
  documentVersion: number
}

/** Native chunks are already constructed by extraction; consumers must not reconstruct them. */
export async function findNativeExtraction(
  supabase: SupabaseClient,
  input: NativeExtractionLookup,
): Promise<NativeExtraction | null> {
  const { data: document, error: documentError } = await supabase
    .from('source_documents')
    .select('content_version, active_snapshot_id')
    .eq('id', input.sourceDocumentId)
    .eq('owner_id', input.ownerId)
    .neq('status', 'removed')
    .maybeSingle()
  if (documentError) throw documentError
  if (
    !document ||
    document.content_version !== input.documentVersion ||
    document.active_snapshot_id !== input.snapshotId
  )
    return null
  const { data: snapshot, error: snapshotError } = await supabase
    .from('extraction_snapshots')
    .select('id, diagnostics')
    .eq('id', document.active_snapshot_id)
    .eq('owner_id', input.ownerId)
    .eq('source_document_id', input.sourceDocumentId)
    .eq('document_version', input.documentVersion)
    .eq('coverage->>kind', 'full')
    .maybeSingle()
  if (snapshotError) throw snapshotError
  if (!snapshot) return null
  async function readAll<T>(table: 'extraction_elements' | 'extraction_chunks') {
    const rows: Array<{ native: T }> = []
    const pageSize = 500
    for (let offset = 0; ; offset += pageSize) {
      const { data, error } = await supabase
        .from(table)
        .select('native')
        .eq('snapshot_id', input.snapshotId)
        .eq('owner_id', input.ownerId)
        .order('ordinal')
        .range(offset, offset + pageSize - 1)
      if (error) throw error
      rows.push(...(data ?? []))
      if (!data || data.length < pageSize) break
    }
    return rows
  }
  const [elements, chunks] = await Promise.all([
    readAll<NativeElement>('extraction_elements'),
    readAll<NativeChunk>('extraction_chunks'),
  ])
  if (
    elements.length !== snapshot.diagnostics.element_count ||
    chunks.length !== snapshot.diagnostics.chunk_count ||
    chunks.length === 0 ||
    chunks.some((row) => typeof row.native.text !== 'string' || !row.native.text.trim())
  )
    throw new Error('complete native extraction is unavailable')

  return {
    snapshotId: snapshot.id,
    elements: elements.map((row) => row.native),
    chunks: chunks.map((row) => row.native),
  }
}

export function createNativeExtractionRepository(supabase: SupabaseClient) {
  return { findAll: (input: NativeExtractionLookup) => findNativeExtraction(supabase, input) }
}

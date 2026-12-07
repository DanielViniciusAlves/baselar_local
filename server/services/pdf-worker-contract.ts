export function isUuid(value: unknown): value is string {
  return (
    typeof value === 'string' &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
  )
}
export const resourceLimits = {
  max_source_bytes: 10 * 1024 * 1024,
  max_pdf_pages: 5000,
  max_text_characters: 5_000_000,
  max_blocks: 100_000,
  max_chunks: 100_000,
  max_block_characters: 100_000,
  max_result_bytes: 64 * 1024 * 1024,
  timeout_seconds: 1200,
}
export const failureCategories = [
  'resource-limit',
  'source-hash-mismatch',
  'invalid-pdf',
  'invalid-page-range',
  'password-protected',
  'no-extractable-text',
  'timeout',
  'source-unavailable',
  'persistence-failed',
  'invalid-extraction',
  'work-unavailable',
  'embedding-failed',
] as const

export type WorkerFailureCategory = (typeof failureCategories)[number]
type ExecutionIdentity = {
  dispatch_id: string
  execution_id: string
  lease_token: string
}
export type WorkerOutcome = ExecutionIdentity &
  (
    | { kind: 'succeeded'; snapshot_id: string; result_hash: string }
    | { kind: 'failed'; failure_category: WorkerFailureCategory }
  )
export type ExtractionDispatchClaim =
  | { kind: 'skip'; reason: string }
  | (ExecutionIdentity & {
      kind: 'work'
      lease_expires_at: string
      document_id: string
      document_version: number
      source_hash: string
      storage_bucket: string
      storage_path: string
      schema_version: string
      extractor_release: string
      options_hash: string
      page_selection: { kind: 'full' } | { kind: 'window'; page_start: number; page_end: number }
    })
export type AcceptedOutcome = { kind: 'accepted'; duplicate: boolean }

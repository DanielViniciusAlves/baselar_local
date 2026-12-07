export const READER_WINDOW_RADIUS = 10
export const READER_WINDOW_MAX_PAGES = READER_WINDOW_RADIUS * 2 + 1

export type RunningMatterFilter = 'keep-more-text' | 'recommended' | 'remove-more-repeated-text'

export type NativeElement = {
  id: string
  page: number
  box: number
  boxclass: string
  text: string
  bbox: [number, number, number, number]
  is_header_footer: boolean
}
export type NativeChunk = {
  id: string
  text: string
  content_hash: string
  metadata: {
    page_start: number
    page_end: number
    bboxes: Array<[number, number, number, number, number]>
    element_ids: string[]
    [key: string]: unknown
  }
}
export type ReaderWindow =
  | {
      state: 'available'
      activePage: number
      snapshot: {
        id: string
        documentVersion: number
        schemaVersion: '3'
        extractorRelease: string
        pageCount: number
        coverage: { kind: 'full'; page_start: number; page_end: number }
        diagnostics: Record<string, unknown>
      }
      pageRange: { start: number; end: number }
      elements: NativeElement[]
      chunks: NativeChunk[]
    }
  | { state: 'pending'; sourceStatus: string; jobStatus?: string }

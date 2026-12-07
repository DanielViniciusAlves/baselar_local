import type { SourceDocumentFormat } from '#shared/types/domain'

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i

export type CatalogSourceRow = {
  id: string
  title: string
  format: SourceDocumentFormat
  indexing_status: 'queued' | 'processing' | 'ready' | 'failed' | 'removed'
}

export type CatalogExamRow = {
  id: string
  slug: string
  name: string
  description: string | null
  baseline_sources: CatalogSourceRow[]
}

export type ExamContextRow = {
  id: string
  exam_id: string
  selected_at: string
}

export function isUuid(value: unknown): value is string {
  return typeof value === 'string' && UUID_PATTERN.test(value)
}

export function toCatalogExam(row: CatalogExamRow) {
  return {
    id: row.id,
    slug: row.slug,
    name: row.name,
    description: row.description,
    sources: row.baseline_sources.map((source) => ({
      id: source.id,
      title: source.title,
      format: source.format,
      status: source.indexing_status,
    })),
  }
}

export function toExamContext(row: ExamContextRow) {
  return {
    id: row.id,
    examId: row.exam_id,
    selectedAt: row.selected_at,
  }
}

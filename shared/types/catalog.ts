import type { SourceDocumentFormat } from './domain'

export type CatalogSourceStatus = 'queued' | 'processing' | 'ready' | 'failed' | 'removed'

export type CatalogSourceSummary = {
  id: string
  title: string
  format: SourceDocumentFormat
  status: CatalogSourceStatus
}

export type CatalogExam = {
  id: string
  slug: string
  name: string
  description: string | null
  sources: CatalogSourceSummary[]
}

export type ActiveExamContext = {
  id: string
  examId: string
  selectedAt: string
}

export type CatalogResponse = {
  data: {
    exams: CatalogExam[]
    activeContext: ActiveExamContext | null
  }
}

export type ContextSelectionResponse = {
  data: {
    context: ActiveExamContext
  }
}

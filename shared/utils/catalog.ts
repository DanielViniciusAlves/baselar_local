import type { CatalogExam } from '../types/catalog'

const EXAM_CONTEXT_STORAGE_PREFIX = 'baselar.active-exam-id'

export function getExamContextStorageKey(userId: string): string {
  return `${EXAM_CONTEXT_STORAGE_PREFIX}:${userId}`
}

export function hasReadyBaseline(exam: CatalogExam): boolean {
  return exam.sources.some((source) => source.status === 'ready')
}

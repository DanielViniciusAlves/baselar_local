import { describe, expect, it } from 'vitest'
import { isUuid, toCatalogExam, toExamContext } from '../../server/utils/catalog'
import { getExamContextStorageKey, hasReadyBaseline } from '../../shared/utils/catalog'

describe('catalog API contract', () => {
  it('validates exam identifiers without accepting arbitrary database input', () => {
    expect(isUuid('11111111-1111-4111-8111-111111111111')).toBe(true)
    expect(isUuid('not-an-exam')).toBe(false)
    expect(isUuid('')).toBe(false)
  })

  it('shapes an exam and source readiness summary', () => {
    expect(
      toCatalogExam({
        id: 'exam-id',
        slug: 'federal-revenue-auditor',
        name: 'Federal Revenue Auditor',
        description: 'Fixture',
        baseline_sources: [
          {
            id: 'source-id',
            title: 'Tax Notes',
            format: 'markdown',
            indexing_status: 'ready',
          },
        ],
      }),
    ).toEqual({
      id: 'exam-id',
      slug: 'federal-revenue-auditor',
      name: 'Federal Revenue Auditor',
      description: 'Fixture',
      sources: [
        {
          id: 'source-id',
          title: 'Tax Notes',
          format: 'markdown',
          status: 'ready',
        },
      ],
    })
  })

  it('shapes a selected context with only stable public fields', () => {
    expect(
      toExamContext({
        id: 'context-id',
        exam_id: 'exam-id',
        selected_at: '2026-11-08T12:00:00.000Z',
      }),
    ).toEqual({
      id: 'context-id',
      examId: 'exam-id',
      selectedAt: '2026-11-08T12:00:00.000Z',
    })
  })

  it('reports whether an exam has searchable baseline material', () => {
    expect(
      hasReadyBaseline({
        id: 'exam-id',
        slug: 'exam',
        name: 'Exam',
        description: null,
        sources: [{ id: 'source-id', title: 'Notes', format: 'text', status: 'ready' }],
      }),
    ).toBe(true)

    expect(
      hasReadyBaseline({
        id: 'exam-id',
        slug: 'exam',
        name: 'Exam',
        description: null,
        sources: [{ id: 'source-id', title: 'Notes', format: 'text', status: 'processing' }],
      }),
    ).toBe(false)

    expect(
      hasReadyBaseline({
        id: 'exam-id',
        slug: 'exam',
        name: 'Exam',
        description: null,
        sources: [],
      }),
    ).toBe(false)
  })

  it('scopes the persisted exam context to the authenticated user', () => {
    expect(getExamContextStorageKey('user-a')).toBe('baselar.active-exam-id:user-a')
    expect(getExamContextStorageKey('user-b')).not.toBe(getExamContextStorageKey('user-a'))
  })
})

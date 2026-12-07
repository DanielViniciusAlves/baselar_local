export interface Envelope<T> {
  data: T
}

export interface StudyDocument {
  id: string
  filename: string
  status: 'queued' | 'processing' | 'ready' | 'failed'
  failureCode?: string
  retryable?: boolean
}

export interface ReaderPage {
  page: number
  text: string
}

export interface Passage extends ReaderPage {
  documentId: string
  filename: string
}

const geminiSetup = 'Check the Gemini key in .local/gemini-api-key and recreate the app container.'

export function studyError(error: unknown, fallback: string) {
  type Failure = { code?: string; message?: string }
  const failure = error as {
    status?: number
    data?: { error?: Failure; data?: { error?: Failure } }
  }
  const detail = failure?.data?.error ?? failure?.data?.data?.error
  if (detail?.code === 'gemini-key-missing' || detail?.code === 'gemini-key-rejected')
    return geminiSetup
  if (detail?.message && detail.code !== 'dependency-unavailable') return detail.message
  if (failure?.status === 429)
    return 'Gemini quota was reached. Check your quota before trying again.'

  return fallback
}

const permanentFailures: Record<string, string> = {
  'password-protected': 'This PDF is password-protected. Import an unlocked copy.',
  'no-extractable-text': 'No text was found. Import a text-based PDF.',
  'invalid-pdf': 'This PDF could not be read. Import a readable copy.',
  'resource-limit': 'This PDF exceeds the extraction limits. Import a smaller copy.',
}

function failureReason(code?: string) {
  const normalized = code?.toLowerCase().replaceAll('_', '-').replace(/^pdf-/, '')
  switch (normalized) {
    case 'encrypted':
      return 'password-protected'
    case 'no-text':
      return 'no-extractable-text'
    case 'unreadable':
      return 'invalid-pdf'
    case 'limits-exceeded':
      return 'resource-limit'
    default:
      return normalized
  }
}

export function importFailure(code?: string) {
  const reason = failureReason(code)
  if (reason && Object.hasOwn(permanentFailures, reason)) return permanentFailures[reason]
  if (reason === 'gemini-billing-required')
    return 'Check the Gemini project’s billing and credits in Google AI Studio, then retry.'
  if (reason?.includes('quota'))
    return 'Gemini quota was reached. Check your quota before retrying.'
  if (reason && /key|credential/.test(reason)) return geminiSetup
  return 'Processing failed. Check local service availability and retry the import.'
}

export function canRetry(document: StudyDocument) {
  return (
    document.retryable ??
    !Object.hasOwn(permanentFailures, failureReason(document.failureCode) ?? '')
  )
}

export function documentPath(id: string) {
  return `/api/documents/${encodeURIComponent(id)}`
}

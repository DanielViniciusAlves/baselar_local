import type { SourceDocumentFormat } from '#shared/types/domain'
import { getDocument, OPS, PasswordResponses } from 'pdfjs-dist/legacy/build/pdf.mjs'

export const DOCUMENT_UPLOAD_LIMITS = {
  maxFileBytes: 10 * 1024 * 1024,
  maxRequestBytes: 12 * 1024 * 1024,
  maxFilenameBytes: 255,
  maxPdfPages: 5_000,
} as const

const MIME_TYPES: Record<SourceDocumentFormat, readonly string[]> = {
  pdf: ['application/pdf'],
  text: ['text/plain'],
  markdown: ['text/markdown', 'text/x-markdown'],
}

const EXTENSIONS: Record<SourceDocumentFormat, readonly string[]> = {
  pdf: ['.pdf'],
  text: ['.txt'],
  markdown: ['.md', '.markdown'],
}

type UploadCandidate = {
  filename?: string | null
  type?: string | null
  data?: Uint8Array | null
}

export type ValidatedDocumentUpload = {
  filename: string
  format: SourceDocumentFormat
  mimeType: string
  byteLength: number
  data: Uint8Array
  pdfAnalysis?: PdfAnalysis
}

export type PdfWarningCode = 'images-present'
export type PdfAnalysis = {
  pageCount: number
  hasSelectableText: boolean
  imageDetected: boolean
  warnings: PdfWarningCode[]
}

const WHITESPACE_PATTERN = /\s/gu
const MIN_SELECTABLE_CHARACTERS = 20

export type DocumentUploadValidationErrorCode =
  | 'invalid-upload'
  | 'invalid-filename'
  | 'unsupported-format'
  | 'invalid-mime-type'
  | 'invalid-content'
  | 'empty-file'
  | 'file-too-large'
  | 'resource-limit'
  | 'password-protected'
  | 'invalid-pdf'
  | 'no-extractable-text'

export class DocumentUploadValidationError extends Error {
  constructor(public readonly code: DocumentUploadValidationErrorCode) {
    super(code)
    this.name = 'DocumentUploadValidationError'
  }
}

function fail(code: DocumentUploadValidationErrorCode): never {
  throw new DocumentUploadValidationError(code)
}

function decodeUtf8(data: Uint8Array) {
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(data)
  } catch {
    fail('invalid-content')
  }
}

function normalizedFilename(filename: string | null | undefined) {
  if (!filename) fail('invalid-filename')
  const normalized = filename.normalize('NFC').trim()
  const byteLength = new TextEncoder().encode(normalized).byteLength
  if (
    !normalized ||
    normalized === '.' ||
    normalized === '..' ||
    byteLength > DOCUMENT_UPLOAD_LIMITS.maxFilenameBytes
  )
    fail('invalid-filename')
  if (
    normalized.includes('/') ||
    normalized.includes('\\') ||
    [...normalized].some((character) => {
      const code = character.charCodeAt(0)
      return code < 0x20 || code === 0x7f
    })
  )
    fail('invalid-filename')
  return normalized
}

function getFormat(filename: string): SourceDocumentFormat {
  const extension = filename.slice(filename.lastIndexOf('.')).toLowerCase()
  const format = (Object.keys(EXTENSIONS) as SourceDocumentFormat[]).find((candidate) =>
    EXTENSIONS[candidate].includes(extension),
  )
  if (!format) fail('unsupported-format')
  return format
}

function hasPdfSignature(data: Uint8Array) {
  return new TextDecoder('ascii').decode(data.slice(0, 5)) === '%PDF-'
}

function countNonWhitespaceCharacters(items: readonly unknown[]) {
  return items.reduce<number>((count, item) => {
    if (!item || typeof item !== 'object' || !('str' in item) || typeof item.str !== 'string')
      return count
    return count + item.str.replace(WHITESPACE_PATTERN, '').length
  }, 0)
}

function isPasswordException(error: unknown) {
  if (!error || typeof error !== 'object') return false
  const { name, code } = error as { name?: unknown; code?: unknown }
  return (
    name === 'PasswordException' ||
    code === PasswordResponses.NEED_PASSWORD ||
    code === PasswordResponses.INCORRECT_PASSWORD
  )
}

function toPdfValidationError(error: unknown) {
  if (error instanceof DocumentUploadValidationError) return error
  return new DocumentUploadValidationError(
    isPasswordException(error) ? 'password-protected' : 'invalid-pdf',
  )
}

async function validatePdf(data: Uint8Array): Promise<PdfAnalysis> {
  // Reject obvious non-PDF data before starting the parser.
  if (!hasPdfSignature(data)) fail('invalid-pdf')
  const loadingTask = getDocument({ data: new Uint8Array(data), stopAtErrors: true })
  let pdf: Awaited<typeof loadingTask.promise> | undefined
  try {
    pdf = await loadingTask.promise
    // The parsed page tree gives the count without loading each page's content.
    const pageCount = pdf.numPages
    if (!pageCount) fail('invalid-pdf')
    if (pageCount > DOCUMENT_UPLOAD_LIMITS.maxPdfPages) fail('resource-limit')
    let extractedCharacterCount = 0
    let imageDetected = false
    const imageOps = new Set<number>([
      OPS.paintImageMaskXObject,
      OPS.paintImageMaskXObjectGroup,
      OPS.paintImageXObject,
      OPS.paintInlineImageXObject,
      OPS.paintInlineImageXObjectGroup,
      OPS.paintImageXObjectRepeat,
      OPS.paintImageMaskXObjectRepeat,
      OPS.paintSolidColorImageMask,
    ])
    for (let pageNumber = 1; pageNumber <= pageCount; pageNumber++) {
      const page = await pdf.getPage(pageNumber)
      try {
        // Read text and paint operators together so each visited page serves both checks.
        const [text, operators] = await Promise.all([page.getTextContent(), page.getOperatorList()])
        const pageCharacterCount = countNonWhitespaceCharacters(text.items)
        extractedCharacterCount = Math.min(
          MIN_SELECTABLE_CHARACTERS,
          extractedCharacterCount + pageCharacterCount,
        )
        if (operators.fnArray.some((fn) => imageOps.has(fn))) imageDetected = true
      } finally {
        page.cleanup()
      }
      // A text match is sufficient; image detection after this page is best-effort.
      if (extractedCharacterCount >= MIN_SELECTABLE_CHARACTERS) break
    }
    // If the scan reached the end with no text, the PDF cannot support retrieval or read-aloud.
    if (!extractedCharacterCount) fail('no-extractable-text')
    const warnings: PdfWarningCode[] = imageDetected ? ['images-present'] : []
    return { pageCount, hasSelectableText: true, imageDetected, warnings }
  } catch (error) {
    // Return stable upload errors without exposing PDF.js parser details.
    throw toPdfValidationError(error)
  } finally {
    // Destroy whichever parser resource was created, including load failures.
    if (pdf) await pdf.destroy()
    else await loadingTask.destroy()
  }
}

function validateText(data: Uint8Array) {
  if (data.includes(0)) fail('invalid-content')
  const text = decodeUtf8(data)
    .replace(/^\uFEFF/u, '')
    .replace(WHITESPACE_PATTERN, '')
  if (!text) fail('empty-file')
}

export async function validateDocumentUpload(
  candidate: UploadCandidate,
): Promise<ValidatedDocumentUpload> {
  const data = candidate.data
  if (!(data instanceof Uint8Array)) fail('invalid-upload')
  if (data.byteLength === 0) fail('empty-file')
  if (data.byteLength > DOCUMENT_UPLOAD_LIMITS.maxFileBytes) fail('file-too-large')

  const filename = normalizedFilename(candidate.filename)
  const format = getFormat(filename)
  const mimeType = candidate.type?.split(';', 1)[0]?.trim().toLowerCase()
  if (!mimeType || !MIME_TYPES[format].includes(mimeType)) fail('invalid-mime-type')

  let pdfAnalysis: PdfAnalysis | undefined
  if (format === 'pdf') pdfAnalysis = await validatePdf(data)
  else {
    if (hasPdfSignature(data)) fail('invalid-content')
    validateText(data)
  }

  return { filename, format, mimeType, byteLength: data.byteLength, data, pdfAnalysis }
}

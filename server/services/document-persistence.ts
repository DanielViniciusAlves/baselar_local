import type { IngestionStatus, SourceDocumentFormat } from '#shared/types/domain'
import type { PdfAnalysis } from '../validators/document-upload'

export type PersistedDocument = {
  id: string
  status: IngestionStatus
  jobId: string
  storagePath: string
}

export type DocumentPersistenceInput = {
  ownerId: string
  examId: string
  examContextId: string
  filename: string
  format: SourceDocumentFormat
  mimeType: string
  byteLength: number
  contentHash: string
  data: Uint8Array
  licenseName?: string
  licenseUrl?: string
  attribution?: string
  pdfAnalysis?: PdfAnalysis
  dispatch?: {
    extractorRelease: string
    optionsHash: string
  }
}

type UploadObjectInput = {
  path: string
  data: Uint8Array
  mimeType: string
}

type InsertJobInput = {
  ownerId: string
  examId: string
  examContextId: string
  sourceDocumentId: string
  dispatch?: DocumentPersistenceInput['dispatch']
}

type DeleteDocumentInput = {
  ownerId: string
  id: string
}

export type DocumentPersistenceRepository = {
  findByContentHash(
    input: Pick<DocumentPersistenceInput, 'ownerId' | 'examId' | 'examContextId' | 'contentHash'>,
  ): Promise<PersistedDocument | null>
  uploadObject(input: UploadObjectInput): Promise<{ created: boolean }>
  insertDocument(
    input: DocumentPersistenceInput & { storagePath: string },
  ): Promise<{ id: string; status: 'queued' }>
  insertJob(input: InsertJobInput): Promise<{ id: string; status: 'queued' }>
  deleteDocument(input: DeleteDocumentInput): Promise<void>
  deleteObject(input: { path: string }): Promise<void>
}

export class DocumentPersistenceError extends Error {
  constructor(message: string, options?: ErrorOptions) {
    super(message, options)
    this.name = 'DocumentPersistenceError'
  }
}

export function documentStoragePath(
  ownerId: string,
  examContextId: string,
  contentHash: string,
  format: SourceDocumentFormat,
) {
  const extension = format === 'markdown' ? 'md' : format === 'text' ? 'txt' : 'pdf'
  return `${ownerId}/${examContextId}/${contentHash.replace(/^sha256:/, '')}/content.${extension}`
}

export async function persistDocument(
  input: DocumentPersistenceInput,
  repository: DocumentPersistenceRepository,
) {
  const existing = await repository.findByContentHash(input)
  if (existing) return existing

  const storagePath = documentStoragePath(
    input.ownerId,
    input.examContextId,
    input.contentHash,
    input.format,
  )
  const document = await repository.insertDocument({ ...input, storagePath })

  try {
    await repository.uploadObject({ path: storagePath, data: input.data, mimeType: input.mimeType })
    const job = await repository.insertJob({
      ownerId: input.ownerId,
      examId: input.examId,
      examContextId: input.examContextId,
      sourceDocumentId: document.id,
      dispatch: input.dispatch,
    })
    return { id: document.id, status: job.status, jobId: job.id, storagePath }
  } catch (error) {
    try {
      await repository.deleteDocument({ ownerId: input.ownerId, id: document.id })
    } catch {
      // Preserve the original failure; cleanup is best effort and retried by reconciliation.
    }
    try {
      await repository.deleteObject({ path: storagePath })
    } catch {
      // Preserve the original failure; cleanup is best effort and retried by reconciliation.
    }
    throw error
  }
}

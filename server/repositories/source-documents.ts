import type { SupabaseClient } from '@supabase/supabase-js'
import {
  DocumentPersistenceError,
  type DocumentPersistenceRepository,
  type PersistedDocument,
} from '../services/document-persistence'

type SourceDocumentRow = {
  id: string
  status: 'queued'
}

type IngestionJobRow = {
  id: string
  status: 'queued'
}

function throwRepositoryError(error: unknown): never {
  throw new DocumentPersistenceError('document persistence failed', { cause: error })
}

export function createSourceDocumentRepository(
  supabase: SupabaseClient,
): DocumentPersistenceRepository {
  return {
    async findByContentHash(input): Promise<PersistedDocument | null> {
      const { data, error } = await supabase
        .from('source_documents')
        .select(
          'id, status, storage_path, ingestion_jobs!ingestion_jobs_source_document_id_owner_id_exam_context_id_fkey!inner(id, status)',
        )
        .eq('owner_id', input.ownerId)
        .eq('exam_id', input.examId)
        .eq('exam_context_id', input.examContextId)
        .eq('content_hash', input.contentHash)
        .maybeSingle()
      if (error) throwRepositoryError(error)
      if (!data) return null
      const job = Array.isArray(data.ingestion_jobs) ? data.ingestion_jobs[0] : data.ingestion_jobs
      if (!job) throw new Error('document is missing its ingestion job')
      return {
        id: data.id,
        status: job.status,
        jobId: job.id,
        storagePath: data.storage_path,
      } as PersistedDocument
    },

    async uploadObject(input) {
      const { error } = await supabase.storage.from('documents').upload(input.path, input.data, {
        contentType: input.mimeType,
        upsert: false,
      })
      if (error) {
        const folder = input.path.split('/').slice(0, -1).join('/')
        const filename = input.path.split('/').at(-1)
        const { data: existing, error: listError } = await supabase.storage
          .from('documents')
          .list(folder)
        if (existing?.some((file) => file.name === filename)) return { created: false }
        if (listError) throwRepositoryError(error)
        throwRepositoryError(error)
      }
      return { created: true }
    },

    async insertDocument(input) {
      const { data, error } = await supabase
        .from('source_documents')
        .insert({
          owner_id: input.ownerId,
          exam_context_id: input.examContextId,
          exam_id: input.examId,
          title: input.filename,
          filename: input.filename,
          format: input.format,
          mime_type: input.mimeType,
          file_size: input.byteLength,
          content_hash: input.contentHash,
          storage_path: input.storagePath,
          origin: 'user_upload',
          license_name: input.licenseName,
          license_url: input.licenseUrl,
          attribution: input.attribution,
          metadata: input.pdfAnalysis
            ? {
                pdfAnalysis: {
                  pageCount: input.pdfAnalysis.pageCount,
                  hasSelectableText: input.pdfAnalysis.hasSelectableText,
                  imageDetected: input.pdfAnalysis.imageDetected,
                },
                warnings: input.pdfAnalysis.warnings,
              }
            : {},
        })
        .select('id, status')
        .single()
      if (error || !data)
        throwRepositoryError(error ?? new Error('document insert returned no row'))
      return data as SourceDocumentRow
    },

    async insertJob(input) {
      const { data, error } = await supabase
        .from('ingestion_jobs')
        .insert({
          owner_id: input.ownerId,
          exam_context_id: input.examContextId,
          exam_id: input.examId,
          source_document_id: input.sourceDocumentId,
          document_version: 1,
          dispatch_extractor_release: input.dispatch?.extractorRelease ?? null,
          dispatch_options_hash: input.dispatch?.optionsHash ?? null,
        })
        .select('id, status')
        .single()
      if (error || !data) throwRepositoryError(error ?? new Error('job insert returned no row'))
      return data as IngestionJobRow
    },

    async deleteDocument(input) {
      const { error } = await supabase
        .from('source_documents')
        .delete()
        .eq('id', input.id)
        .eq('owner_id', input.ownerId)
      if (error) throwRepositoryError(error)
    },

    async deleteObject(input) {
      const { error } = await supabase.storage.from('documents').remove([input.path])
      if (error) throwRepositoryError(error)
    },
  }
}

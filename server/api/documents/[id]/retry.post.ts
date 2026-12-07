import { documentId } from '../../../repositories/local-documents'

export default defineEventHandler(async (event) => {
  const id = documentId(getRouterParam(event, 'id'))
  const sql = database()
  await sql`
    update ingestion_jobs set status = 'queued', attempts = 0, due_at = now(), failure_code = null, retryable = false
    where document_id = ${id} and status = 'failed' and retryable
  `
  const [job] = await sql`select status from ingestion_jobs where document_id = ${id}`
  if (!job) throw createError({ statusCode: 404, statusMessage: 'Document not found' })
  return { data: job }
})

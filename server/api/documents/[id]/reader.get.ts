import { documentId } from '../../../repositories/local-documents'

export default defineEventHandler(async (event) => {
  const id = documentId(getRouterParam(event, 'id'))
  const page = Number(getQuery(event).activePage ?? getQuery(event).page ?? 1)
  if (!Number.isSafeInteger(page) || page < 1 || page > 300) {
    throw createError({ statusCode: 400, statusMessage: 'Invalid page number' })
  }
  const sql = database()
  const [job] = await sql`
    select status, failure_code as "failureCode" from ingestion_jobs where document_id = ${id}
  `
  if (!job) throw createError({ statusCode: 404, statusMessage: 'Document not found' })
  const pages = await sql`
    select page, text from page_text
    where document_id = ${id} and page between ${page} and ${page + 9} order by page
  `
  return { data: { ...job, pages } }
})

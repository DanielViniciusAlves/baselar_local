import { GeminiError } from '../services/gemini/client'
import { embedQuery } from '../services/gemini/embeddings'
import { profile } from '../services/ingestion-runner'
import { documentId } from '../repositories/local-documents'

const MAX_COSINE_DISTANCE = 0.35

export default defineEventHandler(async (event) => {
  const length = Number(getRequestHeader(event, 'content-length'))
  if (!Number.isSafeInteger(length) || length < 1 || length > 24_000) {
    throw createError({ statusCode: 413, statusMessage: 'Search request is too large' })
  }
  const body = await readBody(event)
  if (typeof body?.query !== 'string' || !body.query.trim() || body.query.length > 1500) {
    throw createError({
      statusCode: 400,
      statusMessage: 'Enter a search query up to 1500 characters',
    })
  }
  const id = body.documentId === undefined ? null : documentId(body.documentId)
  const sql = database()
  const [available] = await sql`
    select 1 from ingestion_jobs where status = 'ready' and (${id}::uuid is null or document_id = ${id}::uuid) limit 1
  `
  if (!available) return { data: { passages: [] } }

  let vector: string
  try {
    vector = JSON.stringify(await embedQuery(body.query.trim()))
  } catch (error) {
    if (error instanceof GeminiError) {
      throw createError({
        statusCode: error.statusCode,
        statusMessage: error.message,
        data: { error: { code: error.code, message: error.message, retryable: error.retryable } },
      })
    }
    throw error
  }
  const passages = await sql`
    select d.id as "documentId", d.filename, p.page, p.text
    from passage_embeddings e
    join passages p using (document_id, ordinal)
    join documents d on d.id = e.document_id
    join ingestion_jobs j on j.document_id = d.id
    where e.profile = ${profile} and j.status = 'ready'
      and (${id}::uuid is null or d.id = ${id}::uuid)
      and e.embedding <=> ${vector}::vector <= ${MAX_COSINE_DISTANCE}
    order by e.embedding <=> ${vector}::vector, d.id, p.ordinal limit 5
  `
  return { data: { passages } }
})

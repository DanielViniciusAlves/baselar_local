export default defineEventHandler(async (event) => {
  const query = getQuery(event)
  const offset = Number(query.offset ?? 0)
  const limit = Number(query.limit ?? 20)
  if (
    !Number.isSafeInteger(offset) ||
    offset < 0 ||
    offset > 1_000_000 ||
    !Number.isSafeInteger(limit) ||
    limit < 1 ||
    limit > 100
  ) {
    throw createError({ statusCode: 400, statusMessage: 'Invalid library page' })
  }
  const rows = await database()`
    select d.id, d.filename, j.status, j.failure_code as "failureCode", j.retryable
    from documents d join ingestion_jobs j on d.id = j.document_id
    order by d.created_at desc, d.id limit ${limit + 1} offset ${offset}
  `
  return { data: { documents: rows.slice(0, limit), hasMore: rows.length > limit } }
})

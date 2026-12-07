export default defineEventHandler(async () => {
  try {
    await database()`select 1 from ingestion_jobs limit 1`
    const pdf = await fetch(`${process.env.PDF_URL ?? 'http://pdf:8000'}/health`, {
      signal: AbortSignal.timeout(2000),
    })
    if (!pdf.ok) throw new Error('Extractor unavailable')
    return { data: { ready: true } }
  } catch {
    throw createError({
      statusCode: 503,
      statusMessage: 'Local services are starting or unavailable',
    })
  }
})

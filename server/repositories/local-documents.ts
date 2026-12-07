import { createHash } from 'node:crypto'
import { database } from '../utils/database'

export const MAX_PDF_BYTES = 25 * 1024 * 1024

export function hashContent(value: Buffer | string) {
  return createHash('sha256').update(value).digest('hex')
}

export function documentId(value?: string) {
  if (typeof value !== 'string' || !/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(value)) {
    throw createError({ statusCode: 400, statusMessage: 'Invalid document ID' })
  }
  return value
}

export async function importPdf(filename: string, bytes: Buffer) {
  const sourceHash = hashContent(bytes)
  return await database().begin(async (sql) => {
    const [created] = await sql<{ id: string }[]>`
      insert into documents (filename, source_hash) values (${filename}, ${sourceHash})
      on conflict (source_hash) do nothing returning id
    `
    if (!created) {
      const [existing] = await sql`
        select d.id, d.filename, j.status from documents d
        join ingestion_jobs j on j.document_id = d.id where d.source_hash = ${sourceHash}
      `
      return { created: false, document: existing }
    }
    await sql`insert into document_files values (${created.id}, ${bytes})`
    await sql`insert into ingestion_jobs (document_id) values (${created.id})`
    return { created: true, document: { id: created.id, filename, status: 'queued' } }
  })
}

import { documentId } from '../../../repositories/local-documents'

export default defineEventHandler(async (event) => {
  const id = documentId(getRouterParam(event, 'id'))
  const [row] = await database()<{ filename: string; bytes: Buffer }[]>`
    select d.filename, f.bytes from documents d join document_files f on f.document_id = d.id
    where d.id = ${id}
  `
  if (!row) throw createError({ statusCode: 404, statusMessage: 'Document not found' })
  setResponseHeaders(event, {
    'Content-Type': 'application/pdf',
    'Content-Disposition': `attachment; filename*=UTF-8''${encodeURIComponent(row.filename).replace(/['()*]/g, (c) => '%' + c.charCodeAt(0).toString(16))}`,
    'X-Content-Type-Options': 'nosniff',
  })
  return row.bytes
})

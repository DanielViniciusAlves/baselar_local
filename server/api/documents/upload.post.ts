import { importPdf, MAX_PDF_BYTES } from '../../repositories/local-documents'

export default defineEventHandler(async (event) => {
  const length = Number(getRequestHeader(event, 'content-length'))
  if (!Number.isSafeInteger(length) || length <= 0 || length > MAX_PDF_BYTES + 8192) {
    throw createError({ statusCode: 413, statusMessage: 'Upload must be at most 25 MiB' })
  }
  const parts = await readMultipartFormData(event)
  const part = parts?.[0]
  if (parts?.length !== 1 || part?.name !== 'file' || !part.filename || !part.data.length) {
    throw createError({ statusCode: 400, statusMessage: 'Choose one PDF file' })
  }
  if (part.data.length > MAX_PDF_BYTES) {
    throw createError({ statusCode: 413, statusMessage: 'Upload must be at most 25 MiB' })
  }
  if (!part.data.subarray(0, 1024).includes(Buffer.from('%PDF-'))) {
    throw createError({ statusCode: 422, statusMessage: 'File does not contain a PDF header' })
  }
  const filename =
    part.filename
      .split(/[\\/]/)
      .pop()
      ?.split('')
      .filter((character) => character.charCodeAt(0) >= 32 && character.charCodeAt(0) !== 127)
      .join('')
      .trim()
      .slice(0, 240) || 'document.pdf'
  const result = await importPdf(filename, part.data)
  setResponseStatus(event, result.created ? 202 : 200)
  return { data: { document: result.document } }
})

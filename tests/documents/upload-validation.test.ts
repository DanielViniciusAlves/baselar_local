import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import {
  DOCUMENT_UPLOAD_LIMITS,
  validateDocumentUpload,
  type DocumentUploadValidationError,
} from '../../server/validators/document-upload'

const lordOfTheRingsPdf = new Uint8Array(
  readFileSync(new URL('../fixtures/lord_of_the_rings.pdf', import.meta.url)),
)
const passwordProtectedPdf = new Uint8Array(
  readFileSync(new URL('../fixtures/password-protected.pdf', import.meta.url)),
)

const upload = (overrides: Partial<Parameters<typeof validateDocumentUpload>[0]> = {}) =>
  validateDocumentUpload({
    filename: 'notes.md',
    type: 'text/markdown',
    data: new TextEncoder().encode('# Direito\n\nConteúdo'),
    ...overrides,
  })

function makePdf({
  text = 'Readable legal text',
  withImage = false,
  pages = 1,
  invalidLastPage = false,
}: { text?: string; withImage?: boolean; pages?: number; invalidLastPage?: boolean } = {}) {
  const content = withImage
    ? `BT /F1 12 Tf 20 200 Td (${text.replace(/[\\()]/gu, '\\$&')}) Tj ET\nq 50 0 0 50 10 10 cm /Im1 Do Q`
    : `BT /F1 12 Tf 20 200 Td (${text.replace(/[\\()]/gu, '\\$&')}) Tj ET`
  const contentLength = new TextEncoder().encode(content).byteLength
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    `<< /Type /Pages /Kids [${Array.from({ length: pages }, (_, index) => `${3 + index} 0 R`).join(' ')}] /Count ${pages} >>`,
    ...Array.from(
      { length: pages },
      (_, index) =>
        `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /Font << /F1 ${3 + pages} 0 R >>${withImage ? ` /XObject << /Im1 ${5 + pages} 0 R >>` : ''} >> /Contents ${invalidLastPage && index === pages - 1 ? '9999 0 R' : `${4 + pages} 0 R`} >>`,
    ),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    `<< /Length ${contentLength} >>\nstream\n${content}\nendstream`,
    ...(withImage
      ? [
          '<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /ASCIIHexDecode /Length 7 >>\nstream\nFF0000>\nendstream',
        ]
      : []),
  ]
  let pdf = '%PDF-1.7\n'
  let offset = new TextEncoder().encode(pdf).byteLength
  const offsets = [0]
  for (const [index, object] of objects.entries()) {
    offsets.push(offset)
    const chunk = `${index + 1} 0 obj\n${object}\nendobj\n`
    pdf += chunk
    offset += new TextEncoder().encode(chunk).byteLength
  }
  const xrefOffset = offset
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${offsets
    .slice(1)
    .map((offset) => `${String(offset).padStart(10, '0')} 00000 n \n`)
    .join(
      '',
    )}trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF`
  return new TextEncoder().encode(pdf)
}

const pdfUpload = (data: Uint8Array) =>
  upload({ filename: 'notes.pdf', type: 'application/pdf', data })

async function expectCode(
  run: () => Promise<unknown>,
  code: DocumentUploadValidationError['code'],
) {
  await expect(run()).rejects.toMatchObject({ code })
}

describe('document upload validation', () => {
  it('accepts normalized Markdown and plain text', async () => {
    expect((await upload()).format).toBe('markdown')
    expect((await upload({ filename: 'notes.txt', type: 'text/plain' })).format).toBe('text')
  }, 30_000)

  it('accepts the compressed object-stream PDF fixture', async () => {
    const result = await upload({
      filename: 'lord_of_the_rings.pdf',
      type: 'application/pdf',
      data: lordOfTheRingsPdf,
    })

    expect(result).toMatchObject({ format: 'pdf', mimeType: 'application/pdf' })
    expect(result.byteLength).toBe(lordOfTheRingsPdf.byteLength)
    expect(result.pdfAnalysis).toMatchObject({
      pageCount: 1210,
      hasSelectableText: true,
      imageDetected: true,
    })
    expect(result.pdfAnalysis?.warnings).toContain('images-present')
  }, 30_000)

  it('accepts text PDFs and reports sparse text and image warnings', async () => {
    const normal = await pdfUpload(makePdf({ text: 'Readable legal text with selectable words' }))
    expect(normal.pdfAnalysis).toMatchObject({
      pageCount: 1,
      hasSelectableText: true,
      imageDetected: false,
      warnings: [],
    })

    const sparse = await pdfUpload(makePdf({ text: 'Law' }))
    expect(sparse.pdfAnalysis).toMatchObject({
      pageCount: 1,
      hasSelectableText: true,
      imageDetected: false,
      warnings: [],
    })

    const mixed = await pdfUpload(makePdf({ withImage: true }))
    expect(mixed.pdfAnalysis?.imageDetected).toBe(true)
    expect(mixed.pdfAnalysis?.warnings).toContain('images-present')
  })

  it('stops inspecting after reaching the selectable-text threshold', async () => {
    const result = await pdfUpload(
      makePdf({
        text: 'This first page already exceeds twenty characters',
        pages: 2,
        invalidLastPage: true,
      }),
    )
    expect(result.pdfAnalysis).toMatchObject({ pageCount: 2, hasSelectableText: true })
  })

  it('rejects image-only PDFs and enforces the page limit from parsed page count', async () => {
    await expectCode(() => pdfUpload(makePdf({ text: '', withImage: true })), 'no-extractable-text')
    await expectCode(
      () => pdfUpload(makePdf({ pages: DOCUMENT_UPLOAD_LIMITS.maxPdfPages + 1 })),
      'resource-limit',
    )
  })

  it('rejects unsupported extensions, MIME spoofing, malformed, and password-protected PDFs', async () => {
    await expectCode(
      () =>
        upload({
          filename: 'notes.docx',
          type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        }),
      'unsupported-format',
    )
    await expectCode(
      () => upload({ filename: 'notes.md', type: 'application/pdf' }),
      'invalid-mime-type',
    )
    await expectCode(
      () =>
        upload({
          filename: 'notes.pdf',
          type: 'application/pdf',
          data: new TextEncoder().encode('plain text'),
        }),
      'invalid-pdf',
    )
    await expectCode(
      () =>
        upload({
          filename: 'notes.pdf',
          type: 'application/pdf',
          data: new TextEncoder().encode('%PDF-1.7\n%%EOF'),
        }),
      'invalid-pdf',
    )
    await expectCode(() => pdfUpload(passwordProtectedPdf), 'password-protected')
    await expectCode(
      () =>
        upload({
          filename: 'notes.md',
          type: 'text/markdown',
          data: new TextEncoder().encode('%PDF-1.7'),
        }),
      'invalid-content',
    )
  })

  it('rejects unsafe names, empty content, binary text, and oversized files', async () => {
    await expectCode(() => upload({ filename: '../notes.md' }), 'invalid-filename')
    await expectCode(() => upload({ data: new TextEncoder().encode(' \n\t\uFEFF') }), 'empty-file')
    await expectCode(() => upload({ data: new Uint8Array([35, 0, 32]) }), 'invalid-content')
    await expectCode(
      () => upload({ data: new Uint8Array(DOCUMENT_UPLOAD_LIMITS.maxFileBytes + 1) }),
      'file-too-large',
    )
  })

  it('enforces the PDF page resource limit before inspecting pages', async () => {
    await expectCode(
      () => pdfUpload(makePdf({ pages: DOCUMENT_UPLOAD_LIMITS.maxPdfPages + 1 })),
      'resource-limit',
    )
  })
})

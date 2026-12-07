# PDF upload validation

## Recommendation

Replace the current PDF byte-pattern heuristic in `server/validators/document-upload.ts` with server-side parsing through the official Mozilla PDF.js distribution (`pdfjs-dist`, using its Node/legacy entry point). The upload validator should return analysis metadata; it should not try to infer PDF validity from `%PDF-`, `%%EOF`, `/Catalog`, or `/Page` strings. Valid PDFs can compress those objects, and those strings do not establish that the document can be read aloud or indexed.

For Baselar's current MVP, accept a PDF when PDF.js opens it and extracts selectable text. Inspect pages in order until 20 non-whitespace characters are found, then accept without analyzing later pages. If the threshold is not reached, inspect the full document and reject only if no text is found. Image warnings and page-level error detection cover inspected pages only. OCR is not in the MVP.

NaturalReader and Speechify take the complementary product path: they use OCR to make scanned/image PDFs readable. NaturalReader also calls out mixed selectable/non-selectable content as an OCR case. Baselar should not claim comparable support until it actually adds an OCR adapter. [NaturalReader FAQ](https://www.naturalreaders.com/iosfaq.html) [NaturalReader OCR guidance](https://help.naturalreaders.com/en/articles/11511024-reading-and-listening-options-personal-version) [Speechify PDF reader](https://speechify.com/blog/pdf-audio-reader/)

## Reliable signals

| Signal | How to obtain it with PDF.js | Baselar decision |
| --- | --- | --- |
| Parseability | `getDocument({ data, stopAtErrors: true })`, then obtain pages until the text threshold or end of file. | Reject malformed PDFs during loading or inspected-page work; later pages may remain unchecked after early acceptance. |
| Page count | `PDFDocumentProxy.numPages` | Reject zero pages and enforce `DOCUMENT_UPLOAD_LIMITS.maxPdfPages` before iterating pages. |
| Extractable text | Call `page.getTextContent()` in order and stop counting at 20 non-whitespace characters. | Accept immediately at 20; if the full scan ends below 20, reject only when the count is zero. |
| Images used on inspected pages | Inspect operator lists for image paint operations while checking text. | Set `imageDetected` and warn if an image is found. Images on later pages may go undetected after early acceptance. |
| Encryption/password | Classify `PasswordException` from the loading task. PDF.js exposes `NEED_PASSWORD` and `INCORRECT_PASSWORD` response codes. | Reject as `password-protected`; do not collect or persist passwords in the upload flow. |
| Resource cleanup | Call `loadingTask.destroy()`/`pdf.destroy()` in `finally`. | Required so a rejected upload does not retain parser/worker resources. |

Mozilla documents `getDocument` as the entry point, `numPages` as the document page count, and `getTextContent` as page text extraction. Its API specifies that `stopAtErrors: true` makes parsing-dependent promises reject rather than recover, and its source defines the relevant image paint operators and parser exceptions. [PDF.js API](https://mozilla.github.io/pdf.js/api/draft/module-pdfjsLib.html) [PDF.js `api.js`](https://raw.githubusercontent.com/mozilla/pdf.js/master/src/display/api.js) [PDF.js `util.js`](https://raw.githubusercontent.com/mozilla/pdf.js/master/src/shared/util.js)

## Proposed validation result

```ts
type PdfUploadAnalysis = {
  pageCount: number
  hasSelectableText: boolean
  imageDetected: boolean
  warnings: Array<'images-present'>
}
```

Use a stable, user-facing error category rather than a parser message:

- `password-protected` — "This PDF is password protected. Upload an unlocked copy."
- `invalid-pdf` — "This PDF could not be read. Upload a complete, uncorrupted file."
- `resource-limit` — existing page/byte limit failure.
- `no-extractable-text` — "This PDF has no selectable text. Upload a text-based PDF; OCR is not available yet."
- `images-present` warning — "This PDF contains images. Text inside images is not available for search or read-aloud and some content may be missing."

## Suggested algorithm

```text
load PDF with its uploaded bytes, stopAtErrors: true
  PasswordException -> reject password-protected
  InvalidPDFException / FormatError / other parser failure -> reject invalid-pdf

if pdf.numPages is 0 or exceeds maxPdfPages -> reject

for each page until 20 non-whitespace characters found
  text = await page.getTextContent()
  accumulate non-whitespace characters, capped at 20
  operators = await page.getOperatorList()
  record whether an image-paint operator occurs
  if character threshold reached -> accept immediately

if full scan finds no characters -> reject no-extractable-text
if an inspected page paints an image -> include images-present warning
return analysis
```

Do not use a raw `/Image` token search: PDFs may compress objects, and resource declarations do not prove that an image is displayed. Conversely, the operator-list signal is about image paint operations on the parsed page. It is still intentionally a warning signal, not an OCR-quality verdict: it cannot tell whether an image contains meaningful text, whether a figure is decorative, or whether a PDF's visual reading order is suitable for speech.

## Scope and tests for a future implementation

Keep the syntactic MIME/filename/byte checks already in `document-upload.ts`, but replace `validatePdf` with an asynchronous analysis seam. Run it before persisting the private object so known-invalid files never enter storage.

Add fixtures/tests for:

1. A normal text PDF (accepted, positive page/character counts).
2. A text PDF containing a diagram/photo (accepted with `images-present`).
3. An image-only scanned PDF (rejected `no-extractable-text`).
4. A mixed PDF (accepted with `images-present`; searchable/readable text remains available).
5. Password-protected PDF (rejected `password-protected`).
6. Truncated/malformed PDF (rejected `invalid-pdf`).
7. A PDF with compressed/object-stream page objects (accepted when PDF.js parses it; this covers the current `lord_of_the_rings.pdf` concern).
8. A PDF above the page limit (rejected before all-page extraction).

No production code was changed by this research note.

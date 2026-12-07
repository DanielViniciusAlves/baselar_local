# Local Interface Contracts

## Browser to Nuxt

Serve at `http://127.0.0.1:3000` by default. Accept the configured loopback Host and enforce same Origin for POST requests. Success JSON uses a `data` envelope. Failure JSON includes a stable code, display message and retryability. Render filenames and document text as text. Avoid disclosing credentials or raw provider responses.

| Operation | Input and result |
| --- | --- |
| GET /api/health | Readiness of local database and extraction service. Gemini credential absence does not fail readiness. |
| GET /api/settings/status | Return Gemini configured status and setup guidance. |
| GET /api/documents | Paginated metadata and queued, processing, ready or failed state. |
| POST /api/documents/upload | Bounded multipart with one PDF. Return 202 with queued metadata or 200 with existing metadata for a duplicate. |
| GET /api/documents/:id/reader | Bounded page window. Return extracted text and provenance when available and a processing or failure state otherwise. |
| GET /api/documents/:id/file | Serve the stored PDF as a download using a safe filename and PDF content type. |
| POST /api/documents/:id/retry | Requeue a retryable failed import. Repeated requests return the current job. |
| POST /api/search | Nonblank bounded query and optional document ID. Return ordered matching passages with document ID, filename and page. Return an empty list for an empty library or no qualifying matches. |
| POST /api/speech/segment | Bounded plain text from one source segment. Return browser-playable WAV bytes. The browser owns source offsets and playback state. |

Use 400 for malformed input, 404 for missing documents, 413 for upload caps, 422 for unsupported or unreadable content when discovered synchronously, 429 for quota, and 503 for missing/rejected credentials or dependency outages. Deferred PDF failures appear in document status. Apply request timeouts and payload caps at each boundary.

## Nuxt to PDF extraction container

`POST /extract` accepts bounded PDF bytes, an expected SHA-256 and the configured extraction options. Return a versioned and validated extraction payload with page text, page-local passages, diagnostics and source hash. Failures return stable reasons for unreadable, encrypted, no text, limits exceeded or internal failure. Only the private Compose network can reach this endpoint. The extractor has no database credentials or external network route.

## Nuxt to Gemini

Construct fixed-origin HTTPS calls with the server-side key header, bounded payload and deadlines. Reject redirects. Send only passage text, query text, or the speech segment plus model instructions. Check vector count, shape and finite values, and validate audio type and length. Map failures to local codes and keep raw payloads out of logs.

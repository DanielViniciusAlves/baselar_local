# Use a private PyMuPDF extraction service for PDF study blocks

Status: accepted

Baselar will replace its non-live in-process PDF.js full-extraction path with a
private Python service using a pinned PyMuPDF 2.x release. Nuxt remains the
browser-facing authorization and ingestion-job boundary. Its worker authorizes
one immutable source-document version, grants the extractor short-lived object
access and a dedicated service token, and receives completion metadata. The
extractor writes the resulting immutable snapshot through a narrowly scoped
Supabase database RPC. This selects layout-aware Markdown/block extraction and
PDF-native geometry for both retrieval chunking and read-aloud while avoiding
browser sessions, public object URLs, and broad Supabase credentials.

## Considered options

- Keep full extraction in Nuxt with PDF.js. Rejected because parsing competes
  with the application process and does not provide the required service
  boundary or target layout model.
- Extract on demand over SSE during read-aloud. Rejected because durable
  extraction makes chunking deterministic and lets simple authenticated HTTP
  serve reader windows without a live parser or connection lifecycle.
- Persist a separate unfiltered transcript. Rejected because the original
  private PDF is the authoritative source; classified study blocks retain the
  evidence needed for future filtering without a second full transcript.

## Consequences

The extraction result, PyMuPDF release, and schema version are part of the
snapshot identity. The extractor holds a database credential for a role that
can execute only the snapshot-write RPC; it has no table grants, storage
credentials, service-role key, or authority to change ingestion jobs. The
service must enforce bounded resources and return stable failure categories.
OCR remains deferred. PyMuPDF/MuPDF use is subject to its AGPL or commercial
licensing terms; Baselar's open-source distribution must remain compliant before
deployment.

## Execution update

The Python implementation is a synchronous one-operation CLI intended for Cloud Run Jobs. Cloud Tasks launches the Job through OAuth with a durable dispatch ID. Nuxt owns lease and state policy and will expose claim/outcome endpoints; those endpoints and the schema 3 adaptation of the existing study-block RPC remain pending. Native `Document.to_chunks()` output and retained elements are both stored by the worker. Embedding remains separate planned work.


## Native-output contract update

Snapshot schema `3` keeps extraction evidence under `content`, separate from
execution fencing. Native `to_dicts(include_tagged=False)` chunk records retain
nested metadata without custom reconstruction. Elements retain native attribute
names and diagnostics retain named fields. The result hash is derived from
snapshot content and document/extractor identity, excluding attempt-specific
dispatch, execution and lease fields. Schema `1`/`2` claims are rejected; the pending
Nuxt endpoints and snapshot RPC must implement schema `3`. This changes the
representation and hash recipe, not the private extraction execution decision.


### Bounded result coverage

Schema `3` accepts a claim-owned `page_selection` (default `{"kind":"full"}`),
or `{"kind":"window","page_start":100,"page_end":102}`. Bounds are strict,
one-based inclusive physical positions, ordered and at most ten pages.
Out-of-document ranges fail with `invalid-page-range`. Job arguments remain
identifiers only. `content.coverage` records resolved kind/start/end and is
included in the result hash; `content.page_count` stays the original total,
while native diagnostics count selected pages. Empty windows succeed with
native diagnostics; full-document empty-text failure remains unchanged.
Source download/hash verification and total-document limits still apply.

Full ingestion snapshots and bounded extraction results have separate meaning:
a window success cannot establish full-ingestion readiness. The pending writer
must include coverage identity in idempotency/fencing, and accept schema 3 only;
schema 1/2 claims have no compatibility conversion. Result-local native chunk
IDs must be scoped by result identity. See the [extraction design](../designs/pymupdf-extraction-service.md)
for consumer constraints and issue ownership. #56 owns this extraction change;
#57 and ADR-0001 require reconciliation before reader-triggered extraction.
Reader-window retrieval exists for the study-block snapshot contract; native schema 3
integration, TTS and deployment remain pending.

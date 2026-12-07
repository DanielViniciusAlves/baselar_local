# PyMuPDF PDF extraction service design

## Status

Accepted design. The synchronous Python CLI, native extraction adapter, snapshot
persistence and authenticated reader API are implemented as separate contracts.
The existing study-block RPC needs adaptation to the worker’s native schema 3
payload. Nuxt claim/outcome endpoints and Cloud Run/Tasks dispatch remain pending.
Speech and playback UI remain planned; user-facing PDF ingestion is disabled.

## Repository and execution update

The worker belongs in this repository as a synchronous one-operation CLI intended for Cloud Run Jobs. Cloud Tasks starts the Job with OAuth; Nuxt remains authoritative for leases and state. Claim/outcome endpoints and the matching snapshot RPC are pending integration. Extraction persists native elements and native chunks in one snapshot.

## Decision summary

Baselar uses a private Python service with a pinned PyMuPDF 2.x release to turn
one immutable private PDF version into a bounded, structured snapshot. The
service is not browser-facing. Nuxt remains the authorization and ingestion-job
boundary; the extractor persists snapshots through one restricted Supabase RPC.

PyMuPDF's current documentation places the former PyMuPDF4LLM API in the
PyMuPDF `Document` API and recommends that API for Markdown/JSON/text output.
The implementation must pin the exact release and verify its behavior against
Baselar fixtures; it must not promise undocumented `header` or `footer`
switches, throughput, or memory figures. See the
[PyMuPDF4LLM API](https://pymupdf.readthedocs.io/en/latest/pymupdf4llm/api.html)
and [licensing information](https://pymupdf.readthedocs.io/en/latest/about.html#license-and-copyright).

## Boundaries

```text
private browser
    |
    v
Nuxt authenticated API -- reader window --> persisted extraction snapshot
    |
    | Cloud Tasks OAuth :run + dispatch ID
    v
Cloud Run Job: pdf-worker CLI -- claim/scoped download --> PyMuPDF native chunks
    |                                                               |
    +------ outcome report <----- restricted snapshot RPC <---------+
```

- The browser communicates only with Nuxt. It never receives Python-service
  credentials, a private object path, or a direct extractor URL.
- Nuxt authorizes the owner, exam context, document state, and immutable
  content version before issuing a short-lived, document-version-scoped
  download capability.
- The extractor downloads that one object into a bounded in-memory buffer,
  verifies its supplied content hash, opens the verified bytes with
  `pymupdf.open(stream=..., filetype="pdf")`, persists one snapshot, and
  discards the bytes.
- The extractor authenticates with a dedicated database role that can execute
  only the snapshot-write RPC. It holds no Supabase service-role key, storage
  credential, table grant, or job-state authority.
- Nuxt retains retry, lease, source removal, and status-transition authority.

## Internal extraction contract

The CLI accepts `extract --dispatch-id <uuid>`. It obtains an ADC-derived Google
identity token and calls the proposed Nuxt claim endpoint. A claim either skips
successfully or returns a lease-fenced identity, fresh scoped download URL,
source hash, schema/release/options, and resource limits. After extraction and
the snapshot RPC, the CLI reports a bounded outcome. These HTTP endpoints are
not implemented yet; the control client is injectable for local tests. A lost
outcome or process termination is reconciled by Nuxt, not inferred from Job
launch success. The writer RPC payload is proposed and requires a matching
migration before deployment.

## Snapshot and consumers

### Native-output refactor plan

The implementation uses snapshot schema `3`; schemas `1` and `2` are no longer accepted.
The pending claim endpoint and snapshot RPC must target this contract.

1. Pass `ChunkedDocument.to_dicts(include_tagged=False)` directly to Pydantic
   collection validation. Preserve native chunk fields and nested metadata;
   do not reconstruct, flatten, filter, or rechunk native chunks in Python.
2. Validate the retained element registry by native attributes (`page`, `box`,
   `boxclass`, `bbox`, and text). Preserve registry order without inventing an
   additional ordinal. Preserve diagnostics as a named, validated object.
3. Return extraction content without dispatch, lease, or document identity.
   The operation constructs one complete snapshot with nested `content` and
   a derived content hash that excludes dispatch/execution/lease identity.
4. Express claim and outcome variants as discriminated Pydantic models, use
   aware timestamps, and keep one fixed extraction policy rather than expose
   unused configurable options.
5. Keep a direct claim/download/verify/extract/persist/report flow. Use the
   remaining lease budget for I/O and check it between stages. Deliver the
   outcome once while preserving the committed-but-unreported distinction.
6. Verify native export fidelity, provenance, limits, deterministic hashes,
   failure delivery, deadlines, and CLI behavior before handoff.

This plan deliberately changes the snapshot representation and hash recipe.
It does not provide a migration for schema `1`: no live snapshot RPC or
ingestion integration has shipped. The existing restricted-write and fencing
requirements still apply. Output caps apply after native materialization;
deployment timeout and memory settings remain responsible for hard limits.

An extraction snapshot is immutable and unique for its document content
version, extraction schema version, pinned extractor release, options and resolved coverage. Changing any
one creates a new snapshot; it does not rewrite existing retrieval or reader
output. The original private PDF remains the unmodified authoritative source.

The snapshot stores native elements and native retrieval chunks as separate
records. The chunk text and element references are the extraction output for
retrieval; downstream consumers do not reconstruct chunks from elements.
Elements retain native classification and geometry for future reader features.
The fixed native header/footer exclusion policy applies to chunks while retaining source elements.

Read-aloud asks Nuxt for a bounded reader window centered on the active page:
the focused page plus at most ten pages before and after, subject to a
server-side cap. Nuxt serves persisted blocks and never calls Python during
playback. A future optional `runningMatterFilter` parameter reserves three
validated values: `keep-more-text`, `recommended`, and
`remove-more-repeated-text`. The MVP has no UI or persisted preference for that
parameter. The current API accepts these values but does not yet filter
classified blocks; they return the full persisted sequence. Future filtering
may change only returned reader/speech text, never snapshots or indexed chunks.

The initial Nuxt endpoint returns 202 with source and ingestion-job status when
the current document version has no persisted snapshot. It serves a snapshot
as soon as the restricted write RPC publishes it, independently of embedding
readiness. A later embedding failure does not make an existing snapshot
unavailable. Pages outside the snapshot page count return 400.

Playback timing and synchronized highlighting remain deferred product work.

## Classification, failure, and limits

Extraction uses one pinned public `Document.to_chunks(use_ocr=False,
header_footer_mode="exclude")` call. Both retained native elements and native chunks
are validated by Baselar-owned Pydantic contracts. Native chunk exports keep
their nested metadata without reconstruction or filtering; diagnostics retain
their named fields. The fixed `header_footer_mode="exclude"` policy omits
classified headers and footers from chunks, while retaining those elements in
the source registry. Changing the policy changes the option hash and produces
a distinct snapshot; existing snapshots are not rewritten.
The snapshot keeps document page count and native chunk
bounding boxes; original page transforms are read from the private PDF by the
viewer. No separate per-page metadata pass occurs. `to_dicts()` omits the full
retained element registry, so the retained elements are validated separately by
native attributes. The worker does not recreate geometry matching,
header/footer repetition detection, IDs, or chunk assembly.

The worker enforces claimed source/page/text/element/result limits against
deployment ceilings. Cloud Run Job timeout and memory settings are deployment
configuration and are not yet provisioned here. Password-protected, malformed,
scanned/no-selectable-text, timeout, resource-limit, and invalid-result
failures map to stable categories. OCR is deferred; there is no silent
fallback to another parser.

Telemetry may include only IDs, page/block counts, elapsed time, bounded
resource measurements, response size, retry count, and stable failure category.
It must not include extracted text, raw geometry associated with text, private
URLs, or PDF bytes.

## Required proof of concept

The fixture suite verifies native elements/chunks, page counts including blank pages,
malformed and encrypted PDFs, and resource limits. Broader layout characterization
remains useful before freezing the persisted schema. Fixture observations do not
generalize into production performance guarantees.


## Authorized bounded extraction (issue #56)

Schema `3` adds `page_selection` to the claim: omitted or `{"kind":"full"}`
means full ingestion extraction; `{"kind":"window","page_start":100,"page_end":102}`
selects one-based inclusive physical PDF positions. Strict positive integer
bounds must be ordered and contain at most ten pages. After verified download
and opening, ranges beyond the document fail as `invalid-page-range`, without
clamping. CLI arguments remain dispatch identifiers only.

`content.page_count` is the original total; `content.coverage` contains `kind`,
`page_start` and `page_end`. Full coverage resolves to `1..page_count`; a window
covering the entire PDF still has kind `window`. Native diagnostic page count
is the number selected. Coverage participates in result identity and constrains
all element, chunk and list geometry references. Source byte and total-page
ceilings remain unchanged; output caps apply to selected output. The complete
source must still be downloaded, verified and opened. Only layout extraction
is bounded by page selection, passed directly as zero-based native indexes.

Blank and header/footer-only windows succeed without chunks. Image-only
windows also succeed; native figure-placeholder chunks can be present. Native
output is preserved without inventing neighboring text. Full extraction retains
`no-extractable-text`; parser failure never persists partial success.

### Consumer and orchestration handoff

Issue #56 owns bounded extraction. #57 owns persistence and authorized reader
windows; its study-block implementation is now present, with schema 3 adaptation pending. Its requirement that reader
requests never invoke Python and ADR-0001 must be reconciled before integrating
reader-triggered extraction. #32/#59/#60 own claim authorization, dispatch,
recovery and deployment. No reader endpoint or deployed integration is implied.
The pending claim and adapted restricted writer must accept schema 3 only (no schema
1/2 conversion), distinguish bounded results from full ingestion snapshots,
and include coverage in idempotency and fencing checks. A successful window
must never mark full ingestion ready or embed a supposedly complete document.

Native chunk IDs restart per result: scope chunk and section registries by
result identity, including for overlapping windows. Element IDs and geometry
are anchors, but text/classification can differ between windows. Windows can
start or end mid-sentence; #27 owns continuity, context overlap and duplicate
suppression. Missing earlier headings must not be fabricated as inherited
section paths. Cross-page table reconstruction remains characterization only.
Future TTS segments ordered eligible elements rather than assuming retrieval
chunks are complete sentences. Highlighting uses exact playback text segments
and source-block PDF geometry; Markdown offsets do not imply sentence boxes.
Speech preparation, private audio delivery and player remain #28/#34/#29 work.

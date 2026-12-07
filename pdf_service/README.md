# Baselar PDF worker

Synchronous one-operation CLI intended for Cloud Run Jobs. Cloud Tasks is
expected to start a Job with `pdf-worker extract --dispatch-id <uuid>` using
OAuth. The worker claims that dispatch through the proposed Nuxt control API,
downloads the fresh scoped URL, verifies its hash, extracts with native
PyMuPDF chunks, writes a validated snapshot through a restricted Postgres RPC,
then reports a durable outcome. Nuxt control endpoints and the matching schema 3 RPC adaptation are not
implemented yet; deployment integration is pending. The existing reader
study-block RPC does not yet accept the native worker payload.

## Local checks

```sh
cd pdf_service
uv sync
uv run ruff check src tests
uv run pyright src
uv run pytest
```

Run the CLI with configured `PDF_WORKER_*` environment variables:

```sh
pnpm pdf:worker -- extract --dispatch-id 00000000-0000-4000-8000-000000000000
```

The control API uses ADC-derived Google identity tokens. Required settings are
`PDF_WORKER_CONTROL_URL`, `PDF_WORKER_CONTROL_AUDIENCE`,
`PDF_WORKER_DATABASE_URL`, and `PDF_WORKER_ALLOWED_STORAGE_HOSTS` (comma
separated exact HTTPS hostnames). Optional deployment ceilings use nested names
such as `PDF_WORKER_LIMITS__MAX_SOURCE_BYTES`; claimed limits cannot exceed
these ceilings.

## Persistence integration dependency

The worker calls `public.write_extraction_snapshot(jsonb)` with a serialized
snapshot containing dispatch, execution, and lease identity for fencing. This
is a proposed native schema 3 contract. The existing study-block RPC uses
the same name but a different payload and must be adapted before integration.
Nuxt must implement claim/outcome endpoints with lease fencing, and database
work must adapt the restricted RPC to the native payload before live dispatch is functional.
The worker does not own job state or lease policy.

Extraction uses one `Document.to_chunks(use_ocr=False,
header_footer_mode="exclude")` call. Both native elements and retrieval chunks are
persisted because native `to_dicts()` exports chunks rather than the retained
element registry. PyMuPDF excludes classified headers and footers from chunks
while preserving them in the retained elements for provenance. This fixed
policy changes the canonical option hash; claims must use the current hash.
No OCR or custom geometry matching/repetition classifier is performed. PyMuPDF/MuPDF licensing must be resolved before deployment.

## Extraction identity and validation

The worker accepts schema `3` and requires the claimed release to equal installed
PyMuPDF metadata. The claim's option hash must equal the SHA-256 of canonical
JSON for the fixed `EXTRACTION_OPTIONS` policy in `extractor.py`: sorted keys,
compact separators, UTF-8, and no non-finite numbers. Content hashes exclude dispatch/execution/lease identity
and the result hash itself. The final payload is checked against the byte cap.
Download receives the remaining lease/operation budget. Expired leases and
exhausted deadlines are rejected between stages and before persistence.
Cloud Run still supplies hard interruption of a native parser call.

CLI/configuration errors exit 2; operation or outcome-delivery failures exit 1;
successful work and authorized skips exit 0. A report failure after persistence
prints `outcome-report-failed: snapshot-persisted` for reconciliation.

The snapshot nests extraction evidence under `content`: document page count,
retained native elements, native chunk exports and named diagnostics. Chunk
exports come directly from `to_dicts(include_tagged=False)`, including
`content_hash` and nested `metadata` with bounding boxes
`(page, x0, y0, x1, y1)`. There is no chunk reconstruction or filtering loop.
Pydantic validates the collection and its source references. Elements retain
`page`, `box`, `boxclass`, and `bbox` directly from native attributes; tuple
order records reading order. The extraction module accepts only PDF bytes and
keyword-only resource limits and authorized page selection, without document or execution identity.

Snapshot `result_hash` is derived from all serialized snapshot fields except
`dispatch_id`, `execution_id`, `lease_token`, and `result_hash` itself. Schema `3`
changes both the serialized representation and hash recipe; schema `1`/`2` claims
are rejected. No compatibility migration is provided for the pending RPC.

The worker does not load every page to build a separate
dimensions/rotation/crop collection. Rendering obtains page
transforms from the original private PDF. Chunk coordinates remain native;
rotated/cropped alignment requires viewer integration validation.

## Input ownership

| Input | Owner / accepted shape |
| --- | --- |
| Invocation | CLI `extract --dispatch-id <uuid>` only |
| Deployment settings | `Settings`, loaded from `PDF_WORKER_*`; credentials, control endpoint/audience, exact storage hosts and maximum limits |
| Claim | Discriminated `kind=skip` with a reason, or `kind=work` with validated `ClaimedWork` |
| Claimed work | Fenced execution/document identity, aware lease expiration, scoped URL, source hash, schema/release/options identity, resource limits |
| Extraction policy | Fixed, read-only `EXTRACTION_OPTIONS`; callers provide its canonical hash, not arbitrary parser keywords |
| Outcome | Discriminated `kind=succeeded` with snapshot ID/hash, or `kind=failed` with a stable category |

Inactive variant fields are omitted rather than serialized as null. The claim
endpoint and snapshot RPC must implement these contracts before live dispatch.
Text/block/chunk/result caps reject oversized output after native extraction;
they do not bound the native parser's peak memory use.

## Validation flow

Run the checks above, then `uv run python tests/scripts/proof_of_concept.py`
from this directory. Expect one retained element and one native chunk. The
HTTP operation smoke test (`uv run pytest tests/test_control.py -q`) starts a
local control endpoint, uses a test identity token, extracts a real PDF, and
records persistence through a controlled adapter. It needs no Supabase or ADC.
It does not exercise the pending database RPC.

There is no browser entry point for invoking extraction. User-facing PDF ingestion
remains unavailable; this refactor does not add a signed-in extraction flow; the existing reader API
serves the separate study-block contract.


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
IDs must be scoped by result identity. See the [extraction design](../docs/designs/pymupdf-extraction-service.md)
for consumer constraints and issue ownership. #56 owns this extraction change;
#57 and ADR-0001 require reconciliation before reader-triggered extraction.
Reader-window retrieval exists for the study-block snapshot contract; native schema 3
integration, TTS and deployment remain pending.


### Reproduce bounded validation

From `pdf_service/`, run `uv run ruff check src tests`, `uv run pyright src`,
and `uv run pytest -q`; expect no lint/type errors and passing tests, including
full/window real HTTP control-adapter smoke checks. No ADC or database is needed:
the HTTP smoke uses a test token and controlled persistence. From the repository
root run `pnpm lint`, `pnpm typecheck`, and `pnpm build`; all should exit zero.

Opt-in: `uv run python tests/scripts/window_characterization.py` runs actual
operations over the local LOTR fixture with controlled claim/download/write
adapters. It asserts exact native page indexes, original references, total vs
selected page counts, nonempty chunks and header/footer exclusion. It prints
only bounded measurements and structural comparisons, never extracted text.

Observed on 2026-12-02 (single process, cumulative peak RSS):

| Physical range | Seconds | Peak MiB | Result bytes | Elements / chunks |
| --- | ---: | ---: | ---: | --- |
| 100–102 | 0.676 | 381.4 | 23914 | 33 / 6 |
| 101–103 | 0.354 | 381.6 | 23573 | 34 / 6 |
| 103–105 | 0.429 | 382.0 | 27291 | 42 / 6 |

The overlapping run shared 18 element IDs with no observed text/classification
changes; native chunk ranges shifted from the 100–102 grouping to the 101–103
grouping. Section-path depths changed from all zero to a final depth of one.
The adjacent run began without inherited section context, then retained the
heading on page 103 (depth one). The latter comparison shares page 103 with
the preceding overlapping run (16 unchanged elements). These measurements
are characterization, not performance or cross-window equality guarantees.

For the application shell, run `pnpm dev` with the usual `.env` configuration:
visiting `/` signed out redirects to `/auth?next=%2F`; `/auth` renders the sign-in
form (HTTP 200). Extraction has no browser route; the existing signed-in reader API serves
study-block snapshots and does not invoke this worker;
its runtime entry remains the identifier-only worker CLI. Local Supabase/ADC
and a restricted writer are required only for future live integration, which
is not delivered here. Existing signed-in catalog behavior is unchanged.

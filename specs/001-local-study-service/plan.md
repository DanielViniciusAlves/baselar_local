# Implementation Plan — Local Baselar Study Service

**Branch** — `001-local-study-service`  
**Date** — 2026-12-07  
**Spec** — [Local Baselar Study Service](spec.md)

## Summary

Port the upstream Nuxt and PyMuPDF application into a single-learner Compose stack. One loopback browser entry point serves the study library, passage search and playback. PostgreSQL holds the originals, extraction output, job state and vectors. A private Python service extracts PDFs. The Nuxt backend owns Gemini requests and keeps the library available when Gemini is unavailable.

## Technical Context

| Area | Decision |
| --- | --- |
| Language and toolchain | Node 24, pnpm 12.15.0, Nuxt 4, Nuxt UI and TypeScript. Python 3.12 and uv for the existing PyMuPDF extraction code. Start with upstream lockfiles. |
| Storage | PostgreSQL with pgvector, named data volume, fresh local migrations. PostgreSQL stores bounded PDF blobs and durable ingestion state. |
| Runtime | Docker Engine 28+ or equivalent Docker Desktop with Compose v2. Validate Linux amd64 and arm64 images before claiming both architectures. |
| Testing | Existing Vitest, Playwright and pytest coverage where applicable. New PostgreSQL and Compose integration coverage for durability, concurrency, connectivity and browser workflows. |
| Scope | One workspace, source passage retrieval and segmented read-aloud. Initial guardrails are one extraction job, PDFs up to 25 MiB and 300 pages, and capped extraction output. Confirm limits against the upstream extractor before shipping. |
| Performance | Preserve responsive local browsing while indexing. Measure startup, time to first search result and time to first playable segment with real Gemini and fixed fixtures. Record provider time separately. Spec criteria govern acceptance. |
| Constraints | No registration, hosted data services or third-party runtime assets. Only Nuxt accesses Gemini. Only necessary text leaves the machine. |

## Constitution Check

**Before research and after design** — The project constitution is an unratified template with no applicable gates. The proposed design satisfies the spec boundaries. Upstream's account requirement changes for the local edition. Preserve upstream source provenance, source-only retrieval, accessibility and relevant coding standards. No constitution exceptions were identified.

## Project Structure

```text
app/                 Nuxt shell, study library, search and playback
server/api/          Same-origin document, search and speech endpoints
server/repositories/ Local PostgreSQL access
server/services/     Ingestion runner, retrieval and Gemini adapters
pdf_service/         PyMuPDF core, private HTTP adapter and pytest
db/migrations/       Local PostgreSQL schema and migration lineage
tests/               Vitest, PostgreSQL and browser verification
compose.yaml         Runtime wiring, health checks and persistent data
specs/001-local-study-service/
  spec.md
  plan.md
  research.md
  data-model.md
  contracts/local-interfaces.md
  quickstart.md
```

Keep the upstream app and extractor layout. Prefer existing validators, error-envelope conventions, extractor models, reader logic and fixtures. See [research decisions](research.md), [data invariants](data-model.md), [interface contracts](contracts/local-interfaces.md) and the [proposed quickstart](quickstart.md).

## Phase 0 — Establish the baseline and test provider feasibility

1. Import the pinned upstream source, preserving this repository's Spec Kit metadata, license attribution and upstream revision in project documentation. Run and record lint, typecheck, build, Vitest and pytest. Identify suites coupled to Supabase or hosted identity before replacing them.
2. Run a small opt-in Gemini test using a learner-supplied key. Confirm 768-dimensional query and passage responses, 1:1 input mapping, audio MIME and decoder behavior, key errors, quota response and speech fidelity in English and PT-BR. Use synthetic text. Pin the tested model, endpoint and response shape. Record latency and request counts. Keep provider-backed verification separate from automated mock tests.
3. Characterize extractor limits, page numbering and output on normal, sparse, encrypted, image-only and over-limit fixtures. Smoke-test the pinned PyMuPDF build and its native `Document.to_chunks()` call in the container. Confirm page-local passages and reader windows. Review the upstream PyMuPDF licensing ADR and settle redistribution obligations before shipping images.

## Phase 1 — Deliver the local runtime and library (FR-001–004, FR-008)

1. Build the production Nuxt and Python images with locked dependencies. Add PostgreSQL/pgvector, an idempotent migration step and the private extraction network. Gate app readiness on migrations and service availability without checking Gemini. Provide clear errors for occupied port, invalid config and failed migration.
2. Replace upstream route guards, auth pages, callback and session APIs, Supabase browser plugin and catalog/exam-context dependency with one workspace. Change product and architecture docs to describe local ownership. Replace account-specific test coverage with unsigned access and browser-origin tests. Preserve reusable UI components and accessible empty and failure states.
3. Add the private Gemini credential file, status endpoint and rotation instructions. Use the API key header and sanitized error mapping. Reject unexpected Host values and require the workspace Origin for uploads, retries, queries and speech. Serve assets locally, disable telemetry, and keep CORS closed.
4. Verify fresh and repeated startup, stop/start, invalid and absent keys, host-only reachability and private service ports before starting the AI flows.

## Phase 2 — Import and search (FR-005, FR-006, FR-008, FR-009)

1. Create the local tables and constraints. Adapt upload validation to PDFs and model each import as one atomic insert of metadata, bytes and queued work. Preserve filename and page provenance. Handle concurrent duplicate uploads through the content hash constraint.
2. Wrap the existing extractor in the private endpoint. Pass bounded PDF bytes and validated options. Keep temp data scoped to a request, enforce deadlines by terminating timed-out extraction subprocesses and cap container memory and CPU, and return typed domain failures. Remove cloud dispatch, workload-identity and storage control wiring from the local runtime.
3. Claim one due job with a durable lease and token. Checkpoint validated extraction before embeddings. Embed chunks with bounded concurrency and timeout, checkpoint validated results per attempt under the selected profile, then publish readiness transactionally. On shutdown stop taking jobs. A restart recovers expired claims and stale tokens cannot commit results.
4. Adapt reader windows to the local store and allow browsing originals and saved text without Gemini. Build import/status/retry UI and search over complete matching-profile vectors only. Evaluate query formatting, page references, relevance cutoff and deterministic ranking with the five paraphrase fixtures and unrelated queries.
5. Verify bad PDFs, empty extraction, wrong vector shape, duplicates, concurrency, partial provider failures, key rotation and restarts after each checkpoint. Run the retrieval acceptance fixture with real embeddings.

## Phase 3 — Add read-aloud (FR-007, FR-009)

1. Segment pasted or selected source text with locale-aware boundaries and preserve source offsets. Keep bounded request length, segment count, timeout and lookahead. Fetch clips from the same-origin backend. Validate audio shape and normalize to browser-playable bytes.
2. Implement a player with play/pause, speed controls, current-source highlight, retry at the failed segment and cancellation when changing text. Drive highlighting from the active audio segment and playback lifecycle. Release audio resources on replacement and teardown.
3. Cover offsets around accented text, pause/resume, rate changes, stale responses, aborts and partial playback failure with deterministic audio. Validate fidelity, segment transitions and Portuguese playback against the live provider.

## Release verification

| Spec criterion | Evidence |
| --- | --- |
| SC-001 | Time five fresh users following the quickstart. Check no account creation and verify app access before supplying a key. |
| SC-002 | Version a three-PDF, five-query fixture with expected source passages and pages. Record top-five results and repeat after restart. |
| SC-003 | Observe five learners using controls on notes and a PDF passage. Verify highlighted segment at normal and changed playback speeds. |
| SC-004 | Capture browser requests and container outbound connections during startup, import, retrieval and playback. Confirm only the Gemini provider is contacted externally. Repeat a reachability check from another device. |
| SC-005 | Block Gemini with data already present. Verify browsing and playback controls remain usable where data is available and each new AI action reports an actionable error. |

Run lint, typecheck, build, Vitest, pytest, migrations against real PostgreSQL, and the Compose browser flow. Verify key and source text redaction in server logs and responses. Document exact tested Docker and platform versions plus any unsupported platform. Completion requires passing the measured spec criteria as well as the automated suites.

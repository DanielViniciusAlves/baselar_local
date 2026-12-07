# Baselar architecture

The local runtime uses Compose, loopback Nuxt, PostgreSQL/pgvector and a private PyMuPDF extractor. The server owns job leases and Gemini requests. Database and extractor traffic stays on the internal network. The architecture below documents the upstream baseline for reference. [Local implementation plan](../specs/001-local-study-service/plan.md)

## Purpose and status

This document is the technical source of truth for Baselar’s application structure and technology choices.

The repository contains the Nuxt application foundation and the private PDF extraction operation. Technologies marked **current** are already present in the repository. Technologies marked **planned** define the target MVP architecture and should be introduced behind the boundaries described here.

## Native ingestion integration status

Issue #32 replaces the legacy study-block representation with native schema 3
snapshots and adds workload-authenticated claim/outcome endpoints. The detailed
[current integration contract](native-ingestion.md) supersedes the older pending
control-endpoint and study-block descriptions below. Dispatch/recovery and cloud
deployment remain pending; deterministic indexing is a local validation adapter.

## Architecture goals

- Keep authentication and authorization server-enforced.
- Keep personal study material private by default.
- Keep product behavior independent from infrastructure vendors.
- Make document ingestion asynchronous and observable.
- Preserve source provenance through upload, indexing, search, and playback.
- Keep the first UI simple while leaving room for future PT-BR localization.
- Prefer the highest useful test seam: authenticated application/server behavior.

## Technology choices

| Area | Technology | Status | Responsibility |
| --- | --- | --- | --- |
| Application framework | Nuxt 4 | Current | SSR-capable Vue application, routing, server routes, and build orchestration |
| UI framework | Vue 3 | Current | Reactive components and application state presentation |
| Design system | Nuxt UI 4 | Current | Accessible UI components and interaction patterns |
| Styling | Tailwind CSS 4 | Current | Utility styling and theme tokens |
| Language | TypeScript | Current | Shared domain types and type-safe application code |
| Icons | Lucide and Simple Icons through Nuxt Icon | Current | Product and brand iconography |
| Linting | ESLint with Nuxt ESLint | Current | Static quality and style validation |
| Package manager | pnpm 12 | Current | Dependency installation and project scripts |
| Authentication | Supabase Auth with `@supabase/ssr` | Current | Email/password sessions, SSR cookies, and validated user identity |
| Python worker | Python 3.12–3.13, synchronous CLI, uv | Current | One PDF extraction operation per Cloud Run Job execution; Python dependencies are locked separately by uv |
| Relational data | Supabase Postgres | Planned | Users’ product metadata, catalog metadata, and processing state |
| Vector retrieval | pgvector through Postgres/Supabase | Planned | Embeddings and semantic passage retrieval |
| Private files | Supabase Storage | Planned | User-owned source documents and controlled baseline files |
| Backend boundary | Nuxt server routes | Planned | Authenticated API boundary and orchestration entry points |
| Text extraction | Versioned snapshots; PyMuPDF extraction service for PDFs | Partial | The private bounded PDF operation and restricted snapshot-RPC adapter are current; Nuxt orchestration and other format normalization remain planned |
| Embeddings | Provider adapter | Planned | Embedding generation without locking the product to a vendor |
| Speech synthesis | Provider adapter | Planned | Audio generation and playback timing metadata |
| Audio playback | Browser audio APIs | Planned | Play, pause, speed, progress, completion, and failure events |
| Deployment | Undecided managed Nuxt-compatible host | Deferred | Production hosting decision remains open |

Specific AI providers are deliberately not selected yet. Provider adapters must expose the product capability without leaking vendor-specific response shapes into pages or components.

## System shape

```text
Authenticated browser
        |
        v
Nuxt pages and components
        |
        v
Composables and typed client API calls
        |
        v
Nuxt server routes
        |
        v
Application services
   |         |          |
   v         v          v
Repositories  Provider adapters  Authorization
   |              |               |
   v              v               v
Supabase      Extraction,       User/session
Auth,         embeddings,       and ownership
Postgres,     retrieval,        checks
Storage       speech
```

The browser owns presentation and transient interaction state. Server routes own authentication checks, authorization, input validation, orchestration, and response shaping. Repositories own persistence access. Provider adapters own external service integration.

## Code structure

Use Nuxt’s application, server, and shared boundaries as the primary structure:

```text
app/
  app.vue                 Application shell and global metadata
  pages/                  Route-level screens
  components/             Reusable UI and feature components
  composables/            Client-side feature state and API orchestration
  assets/css/             Global CSS and design tokens

server/
  api/                    Authenticated HTTP endpoints
  middleware/             Server request/session middleware
  services/               Product use cases and orchestration
  repositories/           Supabase/Postgres/Storage access
  providers/              Extraction, embedding, retrieval, and speech adapters
  validators/              Request and upload validation
  utils/                  Server-only helpers

shared/
  types/                  Client/server domain types and API contracts
  constants/              Shared stable constants and status values

supabase/
  migrations/             Database schema, indexes, RLS policies, and constraints
  seed/                   Local development catalog and fixture data

docs/
  product.md              Product behavior and scope
  architecture.md         Technical structure and decisions
```

Keep route components focused on composition. Move reusable state transitions into composables, business rules into services, persistence into repositories, and external APIs into providers. A page must not call Supabase or an AI provider directly.

## Domain boundaries

The initial domain vocabulary is:

- **User** — authenticated Supabase identity.
- **Workspace** — the user’s private product scope.
- **Exam** — platform-managed concurse context.
- **Source document** — a baseline or user-owned PDF, plain text, or Markdown document.
- **Document chunk** — searchable normalized text with source-location and provenance metadata.
- **Ingestion job** — asynchronous extraction and indexing lifecycle for a source document.
- **Search result** — ranked source passage returned for an authenticated exam context.
- **Playback document** — normalized text prepared for speech playback.
- **Playback segment** — ordered text unit mapped to timing metadata for synchronized highlighting.

Keep these concepts separate even when they share database records. A source document is not a chunk, a search result is not a generated answer, and a playback segment is not an audio provider response.

## Core flows

### Authentication and authorization

1. The browser starts or restores a Supabase session.
2. Nuxt protects all product routes; unauthenticated users see only the authentication entry flow.
3. Every server route resolves the authenticated user before reading or mutating data.
4. Repositories apply ownership and exam-context filters in addition to Supabase Row Level Security.
5. Responses use consistent unauthorized and forbidden behavior without revealing another user’s records.

The current authentication boundary uses separate browser and server clients. Browser auth uses email/password methods and PKCE callback exchange; the server client reads and refreshes the session through request cookies. Server authorization uses `getClaims()` or `getUser()`, never the user object embedded in an unvalidated `getSession()` result. Authenticated responses are private and non-cacheable because refresh responses may contain `Set-Cookie` headers.

The HTTP boundary is fail-closed: `/auth`, `/auth/callback`, the session bootstrap endpoint, and explicitly listed framework assets are public; every other page and server endpoint is protected by default. Server middleware resolves identity with the validated claims helper before a request reaches a protected handler. Anonymous API or JSON requests receive the shared 401 error envelope, while anonymous page GET/HEAD requests receive a 302 to `/auth` with a safely validated `next` path. The route inventory test covers every current server route and keeps the public exception list exact. Client global middleware repeats the check for SPA navigation and session expiry after the server boundary has handled SSR.

The authentication boundary must also keep server and client state aligned: resolve identity during SSR so the first paint matches the session, and reserve `ClientOnly` for UI that genuinely cannot render on the server. Client-side navigation must consult the same auth state through global route middleware; server middleware remains authoritative. Post-auth redirects accept only validated internal paths, and session cookies are read through h3 helpers rather than manual header parsing. Review rules for these judgement calls live in `CODING_STANDARDS.md`.

### Catalog and exam context

1. An authenticated user loads the platform-managed exam catalog.
2. The user selects an exam context.
3. The client stores the selected context for navigation convenience.
4. The server validates the exam identifier on every search, upload, and playback request.

### Document ingestion

1. The user uploads a supported PDF, plain text, or Markdown file.
2. The server validates ownership, exam context, MIME type, size, and metadata.
   PDF.js checks page count before analysis and inspects pages until 20 selectable characters are found. Private metadata stores page count and whether selectable text and image paint operations were detected. Image detection and page-level corruption after early exit are not guaranteed; OCR is deferred.
3. The original file is stored privately and an ingestion job is recorded as `queued`.
4. A worker or durable processing boundary extracts normalized text.
5. Text is split into chunks with source-location metadata.
6. Embeddings are generated through the embedding adapter and stored with chunk ownership and exam context.
7. The job becomes `ready` or `failed`; failed jobs retain actionable error information and can be retried.
8. Removal deletes or tombstones the source, chunks, vectors, and private file so it cannot appear in later retrieval.

### Planned asynchronous processing

The Python worker is a synchronous one-operation CLI intended for Cloud Run Jobs. Cloud Tasks is expected to launch Jobs with OAuth and pass a durable dispatch ID. Nuxt authorizes work, owns job leases and state, and persists stage-specific delivery intents in a transactional outbox. A deterministic local dispatcher can claim and acknowledge those intents; Cloud Tasks delivery and Cloud Run deployment remain pending. The CLI adapter and proposed RPC payload are implemented as injectable seams, not a live production integration. The worker uses one native PyMuPDF `Document.to_chunks(use_ocr=False, header_footer_mode="exclude")` call and persists both retained native elements and native chunks; downstream chunk ownership is therefore part of the extraction snapshot. The document becomes ready only after embeddings complete. Embedding retries reuse the saved extraction.

Cloud Tasks does not guarantee FIFO or priority ordering. Cloud Tasks starts Cloud Run Jobs through OAuth; the Job owns one bounded CLI execution. Launch acknowledgement and durable completion are separate. A dispatch ID correlates claim/outcome reports, while Nuxt retains lease and state authority. Use idempotent stage identities, lease fencing, and the transactional outbox to recover a missed dispatch and prevent removed documents from being restored by stale workers. Outbox publication uses bounded backoff and an explicit safe failure after its delivery budget is exhausted. Tasks carry identifiers, not document contents. Authentication, scoped downloads, and restricted persistence boundaries remain mandatory. The production embedding provider is undecided and must satisfy the existing 768-dimensional contract. The in-repository embedding operation uses a deterministic local adapter with versioned input metadata and an independently retryable indexing lease; production provider integration remains deferred. OCR remains deferred.

### Accepted PDF extraction replacement

The synchronous CLI in `pdf_service/` is intended for one Cloud Run Job execution per dispatch. It claims through the implemented Nuxt control endpoints, downloads a fresh scoped URL, verifies the immutable source hash, performs native PyMuPDF chunk extraction, writes through a restricted RPC adapter with dispatch/execution/lease identity for fencing, and reports an outcome. Local dispatch/recovery and the matching schema 3 snapshot RPC are implemented; Cloud Tasks/Cloud Run delivery and user-facing PDF ingestion remain pending. The worker receives no browser session or broad storage credential and has no job-state authority.

Snapshots retain the document page count, native chunk bounding boxes, native PyMuPDF elements, native retrieval chunks, and diagnostics. Native element IDs and references are scoped to the snapshot. No custom running-matter confidence or geometry reconciliation is generated. PyMuPDF/MuPDF licensing compliance remains a deployment precondition.

The worker accepts snapshot schema `3`. Extraction evidence is nested under
`content`, separate from execution fencing. Chunk records use the native
`to_dicts(include_tagged=False)` export with nested metadata; Pydantic validates
the collection without reconstructing chunks. Retained elements use native
attribute names, and diagnostics retain named fields. The derived result hash
excludes dispatch/execution/lease identity. The pending control endpoints and
snapshot RPC must implement this shape; schema `1`/`2` claims are rejected.

The current schema 3 snapshot and indexing contract is documented in
[native ingestion](native-ingestion.md). It replaces the former study-block
contract: consumers load complete native chunks without reconstructing passages.

### Passage search

1. The user submits a query within a selected exam context.
2. The server verifies authentication, exam scope, and ready source status.
3. The query is embedded through the embedding adapter.
4. pgvector retrieves ranked chunks from platform baseline sources and the user’s private sources.
5. The service shapes results into source title, excerpt, provenance, optional location, and ordering.
6. The UI displays ranked passages and explicit empty/loading/failure states.

The MVP returns source passages only. It does not generate answers, summaries, or conversational responses.

### Read-aloud and highlighting

1. The user provides pasted text or selects supported extracted document text.
2. The server normalizes text into ordered playback segments.
3. The speech adapter returns audio and timing metadata for those segments.
4. The browser audio boundary emits play, pause, progress, completion, and failure events.
5. Client state maps current playback time to the active segment.
6. The UI highlights the active segment and exposes equivalent playback state to assistive technology.

If a speech provider cannot supply usable timing metadata, the service must expose an explicit unsupported or failed state instead of presenting inaccurate synchronization.

## Data and persistence rules

The planned Postgres model should represent at least:

- platform-managed exams;
- baseline source documents;
- user exam contexts;
- user source documents;
- ingestion jobs and status/error metadata;
- document chunks and embeddings;
- provenance and licensing declarations.

Use foreign keys, ownership columns, timestamps, status constraints, and indexes for exam context, owner, document status, and vector retrieval. Supabase Row Level Security must protect user-owned records and storage paths. Server repositories remain the only application code allowed to access Supabase persistence APIs.

The catalog foundation is persisted by `20261108000000_create_catalog_tables.sql`: `exams` and `baseline_sources` are platform-owned, authenticated-readable catalog tables, while `user_exam_contexts` is an owner-scoped selection table. Baseline source revisions are identified by exam, stable source key, and content version, and retain source kind, visibility, indexing status, provenance, and licensing metadata.

Issue #31 extends that foundation in `20261108010000_create_document_persistence.sql`. User `source_documents` are tied to an owner, exam, and exam context, retain storage/provenance/licensing metadata, and have version-matched `ingestion_jobs` with retry state. Immutable `document_chunks` retain source offsets and hashes; `chunk_embeddings` enforce the shared 768-dimensional `extensions.vector` contract and use an HNSW cosine index. Platform-owned `baseline_chunks` and `baseline_chunk_embeddings` keep catalog material out of user ownership policies while using the same vector contract. The `search_user_chunk_embeddings` SQL boundary applies owner, exam, context, and ready-status predicates before nearest-neighbor ordering. `playback_sources` and ordered `playback_segments` retain owner-scoped extracted text and optional timing metadata for authorized read-aloud. Local database tests use deterministic vectors and existing seeded exam data; `pnpm supabase:reset` restores the fixtures before `pnpm test:db`.

Every user-owned `public` table uses `owner_id uuid not null references auth.users (id) on delete cascade` and enables Row Level Security with select, insert, update, and delete policies scoped to `(select auth.uid())`. Platform catalog tables carry no owner column: they are select-only to `authenticated` and writable only by `service_role`. The initial `public.workspaces` table establishes the contract, and the pgTAP coverage guard under `supabase/tests/` fails when a future owner table lacks RLS or owner-scoped policies, or when a catalog table becomes writable by `authenticated`. Validate the database contract with `pnpm test:db` after `pnpm supabase:reset`.

Do not store provider-specific payloads as the application contract. If raw provider metadata is needed for debugging, keep it isolated and redact sensitive content where appropriate.

## API conventions

- Use authenticated Nuxt server routes for all product operations.
- Validate request bodies, query parameters, file metadata, and selected exam context at the server boundary.
- Return stable domain-shaped JSON rather than raw database rows.
- Use consistent error categories for unauthorized, forbidden, invalid input, unavailable dependency, not found, and processing failure. API failures serialize as `{ error: { category, code, message } }` without stack traces, provider details, tokens, cookies, or resource-existence clues.
- Never return private content outside the authenticated owner scope.
- Keep long-running ingestion asynchronous; clients consume status rather than waiting for extraction and indexing in the upload request.
- Keep provider errors behind application error categories so UI behavior does not depend on vendor wording.

## Security and privacy

- Authentication gates catalog browsing, search, uploads, retrieval, and playback.
- Authorization is checked in server services and enforced in Supabase policies.
- Storage objects are private and addressed through authorized access, not public URLs.
- User files live under `documents/{auth.uid()}/...` and `audio/{auth.uid()}/...`. Storage policies validate the first path segment against `auth.uid()`, reject traversal and encoded traversal, and keep every object under the owner prefix.
- `baseline/...` content is platform-owned. Authenticated users may read baseline objects, but writes are service-role only. The service key remains server-only; RLS is the browser boundary and repositories remain the application access boundary.
- Personal documents are deleted from retrieval when the user removes them.
- Source provenance and licensing metadata are retained for indexed content.
- Personal documents are not used for secondary purposes or model training without explicit consent.
- Secrets and provider credentials remain server-side and are never exposed to client bundles.
- Logs must avoid raw document contents, audio payloads, tokens, and unnecessary personal data.

## Accessibility and UX rules

- Use Nuxt UI and semantic HTML for controls.
- Every interactive control has an accessible name, visible focus, and a state indication.
- Highlighting is a visual enhancement; playback state and the active segment must have a non-color equivalent.
- Loading, empty, processing, ready, failed, and unavailable states are explicit.
- Active highlighting must remain readable in light and dark themes.
- Keyboard users can operate authentication, catalog selection, upload, search, result navigation, and playback.

## Testing strategy

Prefer behavior tests at these seams, in order:

1. Authenticated server/application API behavior.
2. Service contracts with deterministic repository and provider adapters.
3. High-level UI behavior for auth, ingestion status, search results, and playback synchronization.

Do not test Supabase, vector databases, browser audio, or AI providers as if they were application logic. Replace them with deterministic boundaries and test the behavior Baselar promises:

- ownership and authorization;
- ingestion state transitions and idempotent retry;
- exam and source scoping;
- result provenance and empty/error states;
- playback timing to highlighted-segment mapping;
- keyboard and assistive-technology state communication.

Required project checks are `pnpm lint`, `pnpm typecheck`, and `pnpm build`.

## Configuration and secrets

Runtime configuration should be server/client scoped explicitly. Public client configuration may contain only non-secret Supabase connection information required by the client SDK. Service-role keys, provider keys, storage credentials, and internal endpoints remain server-only.

The current environment template uses `NUXT_PUBLIC_SUPABASE_URL` and `NUXT_PUBLIC_SUPABASE_ANON_KEY` for public connection values, and `NUXT_SUPABASE_SERVICE_ROLE_KEY` for the server-only service-role key. When Supabase-backed server routes are introduced, they must validate missing settings with a safe message that names missing variables and points to `.env.example` without including configured values.

Document required environment variables when each integration is introduced. Do not commit secrets, local credential files, or production values. Local development should support fixture catalog data and deterministic provider adapters where practical.

## Deferred decisions

- Production hosting provider for the Nuxt application.
- Specific embedding and speech vendors.
- Cloud Tasks queue execution details and operational limits.
- Provider-specific database payloads and worker execution details.
- Voice selection, advanced seeking, bookmarks, and rich player customization.
- Generated-answer RAG and conversational tutoring.
- Broad document formats, OCR, and public/shared workspaces.
- Application-level i18n and PT-BR translation delivery.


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
IDs must be scoped by result identity. See the [extraction design](designs/pymupdf-extraction-service.md)
for consumer constraints and issue ownership. #56 owns this extraction change;
#57 and ADR-0001 require reconciliation before reader-triggered extraction.
Reader-window retrieval exists for the study-block snapshot contract; native schema 3
integration, TTS and deployment remain pending.

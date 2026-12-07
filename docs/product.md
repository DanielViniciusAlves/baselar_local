# Baselar product brief

The local edition ships a single workspace for imported PDFs, source passage search and read-aloud. The hosted account and managed exam catalog described in the original upstream brief are outside the local edition. The local feature spec governs current behavior. [Local implementation plan](../specs/001-local-study-service/plan.md)

## Product

Baselar is a private study platform for people preparing for Brazilian concurse exams. The platform defines the exam catalog and baseline material. An authenticated user selects an exam, searches its material, and may add private supplemental documents for that study context.

Documentation and product copy are English-first for now. The application should remain structured for future PT-BR localization, but implementing i18n is outside the current milestone.

## Current state

Supabase authentication, catalog selection, private uploads, native schema 3 PDF snapshot persistence, workload-authenticated worker control endpoints, authorized native reader windows, and transactional dispatch recovery are implemented. A local deterministic dispatcher and indexing path validate fenced completion through ready. Production queue delivery, production chunk/embedding adapters, cloud deployment and user-facing ingestion/playback UI remain pending. See [native ingestion](native-ingestion.md) for contracts and local validation.

## MVP experience

### Access and workspaces

- Authentication is required for every product action, including catalog browsing, search, uploads, retrieval, and playback.
- Each authenticated user has a private workspace.
- Personal documents are isolated by owner, removable by the owner, and not used for secondary purposes or model training without explicit consent.
- Users select a platform-managed exam context before searching or adding supplemental material.

### Source-based retrieval

- The platform provides baseline material for each catalog exam.
- Users may add PDF, plain text, or Markdown documents to their private exam context.
- PDF uploads are parsed server-side and accepted when PDF.js extracts selectable text. Analysis stops after the first 20 non-whitespace characters; image warnings cover inspected pages only. OCR is deferred.
- Ingestion is asynchronous and exposes queued, processing, ready, and failed states, with retry and removal actions.
- Search returns a simple ranked list of relevant passages with a source title and short excerpt.
- Results preserve provenance and link back to the underlying document when possible.
- The MVP does not generate answers or summaries. Retrieval must stay grounded in indexed source material.
- Indexed material must be user-provided, public, or properly licensed, with origin and licensing metadata retained.

### Read-aloud

- Users can provide pasted text or text extracted from supported PDF, plain text, and Markdown documents.
- Playback supports play and pause.
- Playback supports a small set of adjustable speed presets.
- The interface highlights the sentence or text segment currently being read.
- Highlighting stays synchronized with playback progress and remains readable in light and dark modes.
- Loading, unavailable-audio, extraction, and playback failure states are visible and actionable.
- Voice selection, advanced seeking, bookmarks, and richer player customization are deferred.

## Architecture direction

The detailed technical source of truth is [`docs/architecture.md`](architecture.md). This section records only the product-level architecture decisions that constrain behavior.

- Use Nuxt server routes for application-facing backend behavior.
- Use Supabase as the planned platform for authentication, private object storage, Postgres metadata, and pgvector-backed retrieval.
- Keep embedding, retrieval, extraction, and speech providers behind application adapters so providers can change without reshaping product behavior. The Python extraction CLI, schema 3 snapshot contract, Nuxt control endpoints, and reader API are implemented; automatic dispatch, production indexing adapters, and playback remain pending. See [`docs/designs/pymupdf-extraction-service.md`](designs/pymupdf-extraction-service.md).
- Treat document ownership and authorization as server-enforced invariants, not client-only conventions.
- Keep source text and playback timing data available to support synchronized highlighting.
- Persist versioned extraction snapshots and serve authorized, bounded reader windows through Nuxt; this backend contract is implemented, while automatic dispatch, production indexing, and playback remain planned.
- Production hosting is undecided; local development must remain the first-class validation path.

## Quality and accessibility

- Keyboard users must be able to operate search, upload, result navigation, and playback controls.
- Controls need accessible names, visible focus, and state feedback.
- Processing, empty, loading, success, and failure states must be explicit.
- Source context must remain understandable without relying only on color or audio.
- Product claims and documentation must distinguish implemented behavior from planned behavior.

## Deferred scope

The first milestone does not commit to:

- generated-answer RAG or conversational tutoring;
- broad office, ebook, or other document-format support;
- voice selection or multiple speech providers exposed to users;
- advanced seeking, bookmarks, highlighting customization, or rich player features;
- public sharing or collaborative workspaces;
- production hosting decisions;
- application-level i18n or PT-BR translation delivery.

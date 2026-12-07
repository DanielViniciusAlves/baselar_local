# Tasks — Local Baselar Study Service

**Inputs** — [Spec](spec.md), [plan](plan.md), [research](research.md), [data model](data-model.md), [contracts](contracts/local-interfaces.md), and [quickstart](quickstart.md).

Paths in tasks are relative to the repository root. [P] marks work that can run alongside the named tasks once shared prerequisites are complete. Verification tasks use the spec’s acceptance scenarios and the plan’s release evidence.

## Phase 1 — Setup

- [X] T001 Import Baselar at commit `8ae93076eecc56430437cb7d08f4b72720e1999f` while preserving local Spec Kit files and the current AGENTS.md pointer. Record source revision in `README.md` and retain `LICENSE` and existing notices.
- [X] T002 [P] Install from `pnpm-lock.yaml` and `pdf_service/uv.lock`. Run upstream lint, typecheck, build, Vitest and pytest. Record baseline failures and hosted-stack test dependencies in `docs/local-verification.md`.
- [X] T003 [P] Use a learner-provided key and synthetic text to check Gemini’s 768-dimensional output, independent passage vectors, speech format, errors and English/PT-BR clip latency and fidelity. Record validated endpoints and response formats in `specs/001-local-study-service/research.md`. Accurate live verification requires a working key.
- [X] T004 [P] Characterize `pdf_service/src/pdf_service/extractor.py` against normal, sparse, encrypted, image-only and over-limit inputs. Review the upstream PyMuPDF licensing ADR and record extraction findings and distribution requirements in `pdf_service/PROOF_OF_CONCEPT.md`.

## Phase 2 — Foundational

- [X] T005 [P] Build locked production images in `Dockerfile` and `pdf_service/Dockerfile`. Verify the pinned PyMuPDF build and native chunk extraction inside the image. Record architecture support based on actual image builds.
- [X] T006 [P] Implement scoped PostgreSQL connection handling and repeatable versioned migrations with locking in `server/utils/database.ts` and `db/migrate.mjs`. Use a migration role and a scoped runtime role. Verify clean and repeated migrations.
- [X] T007 [P] Implement a private extractor health endpoint and versioned bounded extraction contract in `pdf_service/src/pdf_service/http.py`. Verify source hashes, preserve page provenance, terminate timed-out subprocesses, clean temporary data, and map extractor failures to stable codes.
- [X] T008 [P] Implement server-only key-file reading, fixed-origin HTTPS Gemini transport, timeouts, redirect rejection and sanitized failure mapping in `server/services/gemini/client.ts` and `server/utils/api-error-handler.ts`. Keep request bodies and credentials out of logs.
- [X] T009 Wire `compose.yaml` to run app, PostgreSQL/pgvector, migrations and extraction with dependency health checks, named database storage and extractor CPU/memory limits. Bind only the UI to loopback. Keep database and extractor on the internal network. Mount the optional key directory read-only into the app and ignore it in `.gitignore`.

## Phase 3 — US1 · Start Baselar on a personal computer (P1)

**Goal** — Launch the workspace without signing in or supplying a key.

**Independent verification** — Start from a clean Compose install with no key, open the workspace and see setup guidance, then confirm a second device cannot connect.

- [X] T010 [US1] Replace the hosted auth and exam-context entry points with a single workspace in `app/pages/index.vue`. Remove local runtime wiring from `app/middleware/auth.global.ts`, `app/plugins/supabase.client.ts`, `server/middleware/auth.ts` and the hosted auth, catalog and worker control routes.
- [X] T011 [P] [US1] Enforce the configured loopback Host and same-origin POSTs with closed CORS in `server/middleware/local-access.ts`. Reject invalid origin before processing requests or spending provider quota.
- [X] T012 [P] [US1] Implement local dependency readiness and the safe Gemini configured flag in `server/api/health.get.ts` and `server/api/settings/status.get.ts`. Key absence leaves readiness intact.
- [X] T013 [P] [US1] Bundle UI fonts and icons and disable runtime telemetry and production devtools in `nuxt.config.ts` and `app/assets/css/main.css`.
- [X] T014 [US1] Surface setup guidance in `app/pages/index.vue` and document required Docker versions, startup, shutdown and key replacement in `README.md`. Describe port collisions and migration failure recovery.
- [X] T015 [US1] Execute the US1 checkpoint and record missing-key startup, repeated startup, no-auth flow, key replacement, rejected hosts/origins and private service reachability in `docs/local-verification.md`.

## Phase 4 — US2 · Search exam material (P1)

**Goal** — Import text-based PDFs and retrieve cited passages from the durable library.

**Independent verification** — With a key, import a PDF, wait for Ready, search using a paraphrase and open the cited page. Restart and repeat the query without importing again.

- [X] T016 [US2] Create document, PDF blob, job, snapshot, passage, profile and vector tables and constraints in `db/migrations/001_study_library.sql`. Enforce unique source hashes, stable passage identity and one embedding per passage and profile.
- [X] T017 [P] [US2] Implement atomic source-and-job persistence and duplicate handling in `server/repositories/source-documents.ts`. Port PDF-only multipart validation and upload responses in `server/api/documents/upload.post.ts` and `server/validators/document-upload.ts`.
- [X] T018 [P] [US2] Implement transactional claim, lease renewal, expired-claim recovery, checkpointing and fenced completion in `server/repositories/ingestion-jobs.ts`. Reuse only compatible partial vectors and mark ready after verifying every passage has a valid vector.
- [X] T019 [P] [US2] Implement fixed-profile document/query formatting and independent 768-dimensional response validation in `server/services/gemini/embeddings.ts`. Bound concurrency and classify retryable failures. Record the model and format identity for both callers.
- [X] T020 [P] [US2] Implement paginated metadata, PDF downloads and bounded reader windows in `server/api/documents/index.get.ts`, `server/api/documents/[id]/file.get.ts` and `server/api/documents/[id]/reader.get.ts`. Keep browsing independent of Gemini.
- [X] T021 [US2] Connect extraction and passage embedding to the durable runner in `server/services/ingestion-runner.ts` and `server/plugins/ingestion.ts`. Stop claiming work on shutdown, back off transient failures and expose an idempotent explicit retry in `server/api/documents/[id]/retry.post.ts`.
- [X] T022 [US2] Implement exact cosine top-k over the active profile and ready snapshots in `server/repositories/passage-search.ts` and `server/api/search.post.ts`. Support optional document scope, deterministic ties, source pages and empty results. Calibrate the cutoff using paraphrases and unrelated queries.
- [X] T023 [US2] Add upload/status/retry, saved document browsing and source passage search in `app/components/StudyLibrary.vue`, `app/components/PassageSearch.vue` and `app/pages/index.vue`. Include keyboard access and processing, empty and error states.
- [X] T024 [US2] Execute the US2 checkpoint using three PDFs and five predefined paraphrases. Record rank and page before and after restart in `docs/local-verification.md`, plus bad PDFs, duplicate uploads, lease loss before extraction commit, interruption during indexing and successful retry without duplicate vectors.

## Phase 5 — US3 · Listen to study material (P2)

**Goal** — Listen to pasted notes or a selected PDF passage with adjustable speed and synchronized source highlighting.

**Independent verification** — Play, pause and change speed using pasted notes. Repeat with a PDF passage and confirm the highlight follows the active segment. Force a speech failure and retry without losing selected text.

- [X] T025 [P] [US3] Implement bounded Gemini speech generation and typed audio validation in `server/services/gemini/speech.ts` and `server/api/speech/segment.post.ts`. Normalize to browser-playable WAV and return actionable errors with no raw provider payload.
- [X] T026 [P] [US3] Segment text into bounded locale-aware sentences or phrases with source offsets in `shared/utils/speech-segments.ts`. Preserve accents and offsets across line breaks and punctuation.
- [X] T027 [US3] Implement play/pause, speed, clip-driven highlighting and retry in `app/composables/useSpeechPlayback.ts` and `app/components/StudyPlayback.vue`. Prefetch at most one segment, cancel stale requests and release object URLs on replacement and teardown.
- [X] T028 [US3] Connect pasted input and PDF passage selection to the player in `app/pages/index.vue` and `app/components/PassageSearch.vue`. Preserve the selected text on failure.
- [ ] T029 [US3] Execute the US3 checkpoint at multiple speeds and record clip fidelity and gap behavior, accented-text highlighting, cancellation and failure recovery in `docs/local-verification.md`.

## Phase 6 — Polish and release verification

- [X] T030 [P] Update `docs/product.md` and `docs/architecture.md` with local ownership, offline behavior, provider data flow, embedding profile changes and upstream attribution. Reconcile support claims with the image and licensing evidence.
- [X] T031 [P] Adapt obsolete hosted-only verification in `tests/auth/route-inventory.test.ts` and `tests/catalog/api-contract.test.ts` to the local interface inventory or remove obsolete cases. Keep valid upload, reader and extractor regression coverage. Update stale script entries in `package.json`.
- [ ] T032 Run lint, typecheck, build, Vitest, pytest and real PostgreSQL/Compose verification. Measure the five-learner startup and playback criteria, confirm the retrieval results, capture runtime outbound connections and confirm offline library access with actionable AI failures. Record SC-001 through SC-005 and credential redaction results in `docs/local-verification.md`.

## Dependencies & Execution Order

- **Setup** — T001 precedes T002–T004. T003 and T004 write separate evidence files.
- **Foundation** — T005–T008 can run together after setup. T009 joins the four outputs before user-story integration.
- **US1** — After T009, T011–T013 can run alongside T010. T014 joins the workspace and status APIs. Finish T015 before using the workspace for end-to-end study flows.
- **US2** — After T016, T017–T020 can run in parallel. T021 needs persistence, job state, extractor and embeddings. T022 needs the schema and embedding adapter. T023 joins the APIs. T024 requires an integrated workspace and live embeddings.
- **US3** — T025 and T026 can start after the foundation, including the speech feasibility check. T027 needs both. T028 also needs US2's passage selection surface and should follow T023 to avoid overlapping edits. Pasted-note playback can be verified before PDF integration.
- **Release** — T030 and T031 can run together after story integration. T032 joins all three stories and the final documentation and verification changes.

## Implementation Strategy

Validate local startup first. The first useful study increment includes both P1 stories, so learners can start Baselar, import a PDF and find cited passages. Add P2 read-aloud next to complete the requested first release. Use the independent checkpoints after each story to isolate local runtime, retrieval and playback failures.

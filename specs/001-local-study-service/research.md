# Research — Local Baselar Study Service

## Baseline and import

**Decision** — Import upstream at `8ae93076eecc56430437cb7d08f4b72720e1999f` into the local repository before changing behavior. Preserve its license and notices, record the revision, and inspect hidden files and examples before copying. Establish a test baseline with the upstream lockfiles. The local repository currently contains Spec Kit artifacts and no application code.

**Rationale** — Source inspection shows more groundwork than the README summary suggests. The upload handler validates and persists PDFs, the reader has window logic, and the dispatcher has a durable outbox. The packaged extraction and indexing code have contract tests. Search UI, user-facing speech, and live Gemini integration require implementation.

**Alternatives considered** — A greenfield rewrite would discard extraction and validation work. A full hosted-stack deployment would carry identity, storage, and catalog prerequisites into the local product. [Upstream source](https://github.com/DanielViniciusAlves/baselar/tree/8ae93076eecc56430437cb7d08f4b72720e1999f)

## Database and worker

**Decision** — Use PostgreSQL with pgvector and a fresh local migration lineage. Store capped original PDFs in PostgreSQL with document metadata and the initial job in the same transaction. Run a durable job consumer inside the Nuxt server process. Put PyMuPDF behind a private extraction endpoint in its own container.

**Rationale** — Existing migrations depend on Supabase auth, RLS, storage and exam context. Preserve useful constraints and transaction behavior without importing those infrastructure assumptions. Storing capped PDFs with metadata avoids cross-store commit and cleanup races. The extractor already returns structured pages and retrieval chunks. A small adapter around that function removes the Cloud Run control, HTTPS audience, signed download URL, and worker database dependencies in one place.

**Alternatives considered** — A private file volume would need staging and orphan recovery. Keeping the current cloud worker protocol would require retaining identity and signed URL machinery. A separate queue adds runtime components without improving the single-learner flow.

## Embeddings

**Decision** — Start with Gemini Embedding 2, text-only requests, 768 dimensions and cosine distance. Use one independently identified request per passage in bounded concurrency and Google's asymmetric search formatting. Record model, dimensionality, formatting revision and chunking revision as a profile. Use exact top-k for the MVP and calibrate a relevance threshold on positive and unrelated test queries.

**Rationale** — Google documents 768-dimensional output and model-specific input formatting. Independent inputs avoid unintended aggregation. Exact retrieval helps establish a reproducible relevance baseline before tuning indexes. A credential replacement leaves the embedding profile intact. A future profile change requires reindexing without mixing vector spaces.

**Alternatives considered** — Embedding 001 uses explicit retrieval task types and a different vector space. Gemini File Search requires remote upload and managed storage. HNSW is an optimization to evaluate only after measuring local library performance. [Gemini embeddings](https://ai.google.dev/gemini-api/docs/embeddings)

## Speech and synchronization

**Decision** — Use the Gemini Developer API speech endpoint with a documented Flash TTS model, initially `gemini-3.8-flash-tts`. Produce independent short sentence-level or phrase-level audio segments and synchronize highlighting from decoded clip boundaries and original source offsets. Normalize the provider audio to browser-playable WAV. Request on demand with at most one segment prefetched.

**Rationale** — The documented output is audio. Each clip provides a real time boundary at the chosen display granularity, independent of playback speed. Segmenting introduces latency, quota and prosody tradeoffs. Run an early live spike with English and Brazilian Portuguese, numbers, abbreviations and punctuation. Measure clip latency, fidelity and gaps across several segments and test pause, speed changes and failure recovery.

**Alternatives considered** — Whole-passage generation with estimated word durations drifts. Forced alignment adds language models, local CPU cost and distribution complexity. Cloud Text-to-Speech adds a separate external service. [Gemini speech generation](https://ai.google.dev/gemini-api/docs/speech-generation)

## Local operation and credential

**Decision** — Publish only the Nuxt port at `127.0.0.1` and put PostgreSQL and PDF extraction on an internal Compose network. Give Nuxt outbound connectivity for a fixed Gemini API origin. Mount an ignored local configuration directory read-only into Nuxt and read the optional key file from it and recreate Nuxt after rotation. Make missing-key startup functional. Bundle or self-host UI fonts and icons and disable runtime telemetry.

**Rationale** — Compose health dependencies prevent readiness races. Docker documents a loopback publishing caveat before Engine 28. Loopback binding must be paired with Host validation and same-origin checks on data-changing or quota-consuming browser requests. The file mount keeps the key out of build arguments and Compose interpolation.

**Alternatives considered** — Browser-held keys expose credentials to client code. LAN exposure would change the single-user trust boundary. A runtime egress proxy adds a container. Verify observed traffic from browser and services before release. [Compose startup order](https://docs.docker.com/compose/how-tos/startup-order/) · [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/)

### Live credential preflight

The configured Gemini project returned model metadata, but the embedding and
speech operations returned HTTP 402 with depleted prepaid credits. The project
also returned 402 for the alternate models probed. Live output shapes,
relevance and timing remain to be measured after credits are available. The
application maps this response to an actionable billing failure and keeps PDF
extraction and saved text available.

Following the billing downgrade, the standard API calls succeeded with the
same key. Embedding 2 returned distinct 768-dimensional vectors. Flash TTS
Interactions returned a completed response with a mono 24 kHz PCM WAV clip.
English and PT-BR clips played in Chromium. See the local verification report
for measured request latency and retrieval results.

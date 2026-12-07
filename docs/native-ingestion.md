# Native PDF ingestion integration

Issue #32 connects the existing synchronous Python worker to application-owned
leases and schema 3 extraction persistence. Transactional dispatch recovery (#59)
and the local embedding adapter are implemented; production queue delivery and
provider selection remain separate work. The independently retryable indexing
operation is implemented here.

The internal claim and outcome endpoints authorize configured Google workload
identities independently of browser sessions. Dispatch bodies contain identifiers
only. Nuxt resolves immutable source identity and supplies a fresh scoped download
capability. Never log tokens, signed URLs or document contents.

The database writer accepts schema 3 only and verifies the current unexpired
execution lease and source identity itself. Canonical JSON evidence is hashed and
checked against the structured payload. Result identity includes options and
coverage; native element/chunk IDs are local to the result. Execution receipts
make persisted-but-unreported success identifiable for future recovery.

Only a verified full outcome publishes the active reader snapshot. Window results,
including windows spanning every page, never publish full ingestion. Readers do
not invoke extraction. Page transforms must come from the private original PDF;
native geometry and diagnostics are preserved without invented classifications.

Extraction completion advances to indexing, not ready. The independently retryable
embedding operation consumes the persisted native chunk set through a provider
adapter. The local deterministic profile is `local-deterministic` version `1`,
using the `native-context-v1` input format and 768-dimensional cosine vectors.
Indexing completion requires the exact native chunk set and one valid vector per
chunk in the same transaction. Indexing failures retain the published snapshot;
retries reuse it. Worker failure categories are stored as stable safe values,
never exception text. The old completion RPC fails closed.

## Migration

The forward schema replacement deletes legacy extraction snapshots and study
blocks, clearing active pointers. Users and original source PDFs survive. Existing
sources require re-extraction. No schema 1/2 claim or payload conversion exists.

## Local validation

Start local Supabase, configure server-only database/service-role settings from
its status output, and apply migrations with `pnpm supabase:reset` on a disposable
local database. Reset deletes local data. Use a fresh `pnpm dev` process for HTTP
smoke checks.

Run `pnpm format:check`, `pnpm lint`, `pnpm typecheck`, `pnpm build`, `pnpm test`,
and `pnpm test:db`. In `pdf_service/`, run `uv run ruff check .`, `uv run pyright`
and `uv run pytest`.

The explicit local indexing adapter is
`node scripts/run-local-indexing.mjs <job-id>` with `NUXT_SUPABASE_DB_URL` set to a
loopback database. It creates deterministic fixture vectors and must never be
used for production retrieval. The Python embedding seam batches at most 32
chunks, validates profile, dimension, finite values and input hashes, and writes
only through the restricted indexing completion RPC. Uploads with the configured
extractor release and options hash create an extraction dispatch and private
transactional outbox intent with the queued job. The local dispatcher is explicit
rather than a background scheduler: run `pnpm dispatch:local` with
`NUXT_SUPABASE_DB_URL` to claim and acknowledge identifier-only delivery intents.
Cloud Tasks publication remains the deployment responsibility of #60.

With Nuxt and Supabase running, run `pnpm reader:smoke`, `pnpm auth:smoke` and
`pnpm auth:browser-smoke`. Signed-out reader requests must fail authentication;
a signed-in owner can read published native content, while another owner cannot.
Before publication the reader reports pending; embedding failure must preserve
access to published extraction.

`pnpm pdf:control-smoke` starts an isolated Nuxt process, uses the shared Caddy
HTTPS gateway, generates local test JWTs and PDF content, and exercises the actual
worker control client and restricted writer. Start the gateway with
`pnpm local:https:up` and verify it with `pnpm local:https:check`. Caddy keeps its
local CA under ignored `.data/local-https/`; the smoke passes that CA explicitly
to Node and Python instead of installing it globally. Stop the gateway with
`pnpm local:https:down` when local HTTPS is no longer needed. The gateway routes
`/internal/*` to Nuxt on port 3102 and all other HTTPS paths to Supabase on port 55421. The smoke fails promptly if the expected service, CA, or upstream health
check is unavailable.
Worker subjects must be configured as a JSON array of strings to preserve numeric
Google subject IDs exactly. The fixture restores the extractor database role to
NOLOGIN after temporary local credential use.

Useful targeted checks: `pnpm test:ingestion-concurrency` verifies concurrent
claims/removal/retry; `BASELAR_TEST_DATABASE_URL=<local-db-url> uv run --project
pdf_service pytest pdf_service/tests` includes actual native-writer integration.

## Native retrieval chunks (#21)

PDF chunk boundaries and Markdown table formatting belong to the pinned extractor,
not an application splitter. Indexing consumes a full schema 3 snapshot identified
by owner, document version and snapshot ID. The repository paginates native rows
and checks diagnostic counts; empty, blank or incomplete sets fail explicitly before embedding consumption. Native IDs
are snapshot-local. Text, hashes, page ranges, geometry and section metadata remain
unchanged; source licensing stays on the source record. Reader filters do not
change retrieval chunks. Standalone text/Markdown ingestion remains deferred.
The indexing completion transaction rejects empty sets and blank passages before
atomic chunk/vector replacement. Production embedding execution remains #22.

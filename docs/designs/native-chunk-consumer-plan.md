# Issue #21 implementation plan

## Contract and scope

Consume persisted schema 3 native chunks, never split or reconstruct text. Keep production embeddings (#22), dispatch, reader filters, standalone text ingestion and speech segmentation outside this change.

## Implementation steps

1. Inspect the native extraction repository, indexing completion RPC, deterministic local adapter, reader HTTP fixture and database tests against the issue acceptance criteria.
2. Retain owner/document/version/active full snapshot predicates before loading rows. Load elements and chunks in ordinal order with bounded pagination and validate both diagnostic counts. Reject empty and blank chunk results before returning them to an embedding consumer.
3. Expand repository tests to verify query scoping, stale document versions, absent/removed sources, pagination boundaries, incomplete results and verbatim native provenance. Confirm errors propagate rather than returning a partial sequence.
4. Review the forward completion migration for exact chunk/vector membership, transactional replacement, current lease fencing and retry idempotency. Preserve source licensing through source-document relations and native IDs through snapshot-qualified provenance. Extend database coverage where existing tests do not exercise these promises.
5. Run repository tests, database tests, lint, typecheck and production build. Start a fresh Nuxt process with local Supabase and run the existing reader HTTP smoke to exercise owner isolation and published extraction through the actual application boundary.
6. Update native ingestion documentation with the final consumer contract and record validation results and any environment blockers in the handoff.

## Validation and expected behavior

- `pnpm test`: complete ordered sequences preserve native payloads; stale, missing, incomplete and blank sources fail closed.
- `pnpm test:db`: exact vector publication is atomic; stale leases cannot publish; retries and owner isolation preserve provenance.
- `pnpm lint`, `pnpm typecheck`, `pnpm build`: all pass.
- With local Supabase and fresh `pnpm dev`, `pnpm reader:smoke`: anonymous reader access receives 401, owners read published snapshots, other users cannot, and indexing failure retains reader access.
- No new UI is introduced. The browser entry remains the authenticated document flow; queued/processing documents become ready only after valid indexing completion. Production dispatch remains deferred.

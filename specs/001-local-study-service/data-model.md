# Data Model — Local Baselar Study Service

| Entity | Fields and constraints |
| --- | --- |
| StudyDocument | UUID, sanitized display filename, SHA-256 unique within the workspace, PDF byte count, creation time. Immutable source bytes in a separate one-to-one row written inside the import transaction. Select metadata without fetching the blob. |
| IngestionJob | One logical job per document. Status, stage, attempt count, due time, lease expiry, attempt token and sanitized failure code. Stage is extraction or embedding. Only the current unexpired token may write checkpoints or finalize. |
| ExtractionSnapshot | One complete extraction per document and extractor revision. Source hash, extractor version, diagnostics and structured page text. Never publish partial extraction. Page IDs are one-based and constrained to the original PDF. |
| Passage | Snapshot foreign key, stable ordinal, page and source offsets into extracted text, passage text and embedding-input hash. Unique snapshot and ordinal pair. Keep passages page-local for unambiguous citations. |
| EmbeddingProfile | Identity consists of model, vector dimension, asymmetric format revision and chunking revision. A single profile is active. |
| PassageEmbedding | Passage and profile identify one row. A nonzero finite 768-dimensional vector and an input hash. Validate shape before persistence. |
| Speech segment | Ephemeral browser state consisting of source text offsets, audio object URL, playback status and selected speed. Browser clears state when the selection changes or the page closes. |
| Gemini configuration | Read-only local key file read by the backend. Browser receives a configured flag and sanitized operation status. |

## State and recovery

- Import commits metadata, PDF and queued job together. A matching file hash returns the existing document. Only explicit retries reopen terminal failures.
- The runner atomically claims due work and assigns a fresh lease token. A bounded extraction attempt verifies the source hash. Commit snapshot and passages together, then advance to embedding.
- Each completed embedding may be checkpointed and reused when profile and input hash match. Mark ready in a transaction after verifying a complete, nonempty set. Search only ready documents for the active profile and current snapshot.
- Expired processing leases are reclaimed with a fresh token. Timeout, quota and transient transport errors may retry with bounded backoff and provider retry hints. Rejected credentials and invalid PDFs become actionable failures. Retain the saved source when indexing fails.
- A model or input-format change is an explicit reindex operation. Keep existing text readable. Never score a new-profile query against old-profile vectors. Ordinary key rotation does not change profile identity.

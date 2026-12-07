# Local port verification

The upstream lockfiles installed successfully on Node 24.12.0 with pnpm 12.15.0 and on Python 3.13.7 with uv. Upstream lint, typecheck, Vitest and production build passed in a separate checkout. The upstream Python suite reported 93 passed and five skipped. Upstream account, catalog and real hosted worker flows exercise an earlier deployment model.

Live Gemini checks require a learner-provided key. Use synthetic Portuguese and English examples for provider checks. Release acceptance includes the five first-time learners and the separate-device reachability check specified in the feature.

## Verified locally

- Docker Engine 29.9.1, Compose 5.6.0 and Linux amd64. Built the app and
  extractor, ran migrations twice, and reached local health with no key.
- Uploaded a generated text PDF. Verified its extraction checkpoint and
  readable page after it reached the expected missing-key error. Confirmed
  the row and extracted text persisted after restarting and recreating the
  app, duplicate upload returned HTTP 200 with the original ID, and retry
  requeued the work. Encrypted and over-limit uploads reported their reasons.
- Requests with unexpected Host or Origin received HTTP 403. Docker published
  only the loopback UI port. A synthetic key file verified key presence and
  rotation without sending a provider request. The host's LAN address did not
  accept a local connection. A separate-device check remains open.
- A separate Compose project with a synthetic Gemini response completed upload,
  embedding persistence, ranked page retrieval and a repeat search after
  restart. The synthetic vectors verify plumbing and storage. Live relevance
  measurements remain open.
- Chromium loaded the saved library without external browser requests.
  Browser contract fixtures exercised passage citations and speech controls.
  A synthetic WAV smoke also exercised recovery from a failed speech request.
- Lint, TypeScript checking, production build and 52 Vitest tests passed.
  Python reported 93 passed and five skipped.

## Remaining acceptance evidence

Live retrieval ranking, speech fidelity, latency, quota handling and the final
Gemini-only runtime traffic capture require a working Gemini key. The five
learner sessions and another-device reachability check remain open. The current
cosine cutoff is provisional pending the live paraphrase and unrelated-query
fixtures. The implementation stores page-local passage provenance and bounds
embedding concurrency to one ingestion passage at a time.

## Live provider check with the configured project

Gemini accepted the key for model metadata. Actual embedding and speech
requests returned HTTP 402 due to depleted prepaid credits. The same response
occurred with both speech interfaces and the alternate embedding and speech
models probed. The application now gives a specific billing message, avoids
automatic retries for that failure, and leaves failed PDF indexing available
for manual retry after credits are restored. The secret and upstream response
body are excluded from application errors.

| Criterion | Current evidence |
| --- | --- |
| SC-001 | Keyless startup smoke passed. Five first-time learner sessions remain open. |
| SC-002 | Synthetic provider import, ranked retrieval and restart passed. Live paraphrase relevance is blocked by billing. |
| SC-003 | Browser playback controls and retry passed with synthetic audio. Live voice quality and five learner sessions remain open. |
| SC-004 | Browser requests stayed local and Compose only published the loopback UI. Full successful live-flow egress and separate-device reachability remain open. |
| SC-005 | Saved PDF navigation and search/speech failure handling were exercised separately. A fully indexed live library followed by a provider block remains open. |

The rebuilt Compose app passed a live 402 smoke check for both speech and PDF
indexing. The imported fixture remained readable, failed indexing offered a
manual retry, and neither the speech response nor app logs contained the key.
The fixture was removed after verification. Lint, typecheck, the production
image build and all 54 Vitest tests passed after the billing fix.

## Retest after disabling project billing

- The existing Gemini key returned six distinct 768-dimensional vectors for
  three synthetic PDFs. All five paraphrases returned the expected page at
  rank one, including after restart. With a calibrated cosine distance cutoff
  of 0.35, the unrelated passport query returned no results. This calibration
  used a small synthetic library.
- Short readable pages without native chunks now fall back to page text for
  indexing. The regression test reproduced the failure and passed after the fix.
  The Python suite reported 94 passed and five skipped.
- Simulated expired job claims before extraction and during partial indexing
  recovered and published the expected four unique vectors for the two
  affected fixtures.
- Live English and PT-BR speech returned mono 24 kHz PCM WAV. Two short test
  segments took 3.07 s and 2.73 s to return. Chromium verified live notes
  playback, pause and resume, and PDF playback at 1.25× with source highlighting
  and stop. The earlier synthetic failure check verified retry.
- The live billing blocker is resolved. Human listening and inter-clip gap
  assessment, five learner sessions, separate-device reachability and a
  complete runtime egress capture remain open. Test PDFs were removed by ID.

# PDF extraction proof of concept

Historical report for the replaced Markdown/JSON geometry reconciliation
pipeline. The measurements below do not describe the current native
`Document.to_chunks()` adapter and are not acceptance evidence for its
persisted schema.

## Environment

- PyMuPDF package pin: `2.2` (declared as `==2.2.0`; package metadata normalizes it to `2.2`).
- Python: `3.13.7` on `Linux-7.2.8-9-omarchy-x86_64-with-glibc2.44` (`x86_64`).
- Extraction ran in a disposable child process with OCR disabled. `peak RSS` is the cumulative maximum child-process resident set size reported by `getrusage(RUSAGE_CHILDREN)`, in KiB on Linux; it is not attributable to one PDF and excludes the parent service process.
- Elapsed time includes child-process startup and layout-model initialization; it is not parser-only time.

## Deterministic fixture results

| Fixture | Outcome | Pages | Blocks | Elapsed ms | Peak child RSS KiB |
| --- | --- | ---: | ---: | ---: | ---: |
| single-column prose | ready | 1 | 2 | 675.6 | 354416 |
| two-column material | ready | 1 | 2 | 628.0 | 354416 |
| repeated running matter | ready | 3 | 6 | 913.1 | 354416 |
| table | ready | 1 | 1 | 746.7 | 354416 |
| malformed PDF | invalid-pdf | 0 | 0 | 152.3 | 354416 |
| selectable-text PDF | ready | 1 | 2 | 603.6 | 354416 |
| scanned PDF | no-extractable-text | 0 | 0 | 608.2 | 354416 |
| password-protected PDF | password-protected | 0 | 0 | 152.3 | 354416 |

## Assertions

- Single-column and selectable-text PDFs produce non-empty blocks with page geometry anchors.
- Two-column fixture returns the complete left column before the right column.
- The three-page repeated header remains in persisted blocks and is classified as `repeated` with source geometry.
- The ruled table is preserved as one table-role block with cell text and geometry.
- Malformed, scanned/image-only, and password-protected inputs return stable categories; OCR is disabled.
- Snapshot write and HTTP response behavior are covered separately by tests with deterministic download and RPC boundaries.

These are fixture-only observations from one local run, not production throughput or memory guarantees.

## Local HTTP adapter verification

The Linux amd64 production image served the health endpoint and extracted a
synthetic text PDF with one-based page provenance inside Compose. It rejected
an encrypted PDF and an over-limit PDF. The Python suite covers malformed
and textless fixtures. The Linux arm64 extractor image built and basic
extraction ran under emulation with CPU affinity set. Native arm64 deployment
of the complete stack remains unverified.

The upstream licensing ADR records PyMuPDF/MuPDF's AGPL or commercial terms.
Review those terms and meet the applicable obligations before publishing images.

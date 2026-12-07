"""Opt-in actual operation characterization, with controlled I/O and no text logs."""

import json
import resource
import time
from datetime import UTC, datetime, timedelta
from hashlib import sha256
from importlib.metadata import version
from pathlib import Path
from uuid import UUID

import pymupdf
from pydantic import SecretStr

from pdf_service.contracts import ClaimedWork, WorkClaim
from pdf_service.extractor import OPTION_HASH
from pdf_service.operation import run_operation
from pdf_service.serialization import canonical_bytes
from pdf_service.settings import Settings


def main():
    source = (
        Path(__file__).resolve().parents[3] / "tests/fixtures/lord_of_the_rings.pdf"
    ).read_bytes()
    previous = None
    real_native = pymupdf.Document.to_chunks
    selected = []

    def record_native(document, **kwargs):
        selected.append(kwargs.get("pages"))
        return real_native(document, **kwargs)

    pymupdf.Document.to_chunks = record_native
    settings = Settings(
        control_url="https://control.example",
        control_audience="test",
        database_url=SecretStr("postgresql://unused"),
        allowed_storage_hosts=("storage.example",),
    )
    try:
        for start, end in [(100, 102), (101, 103), (103, 105)]:
            work = ClaimedWork(
                dispatch_id=UUID(int=1),
                execution_id="characterization",
                lease_token=UUID(int=2),
                lease_expires_at=datetime.now(UTC) + timedelta(minutes=5),
                document_id=UUID(int=3),
                document_version=1,
                source_hash=f"sha256:{sha256(source).hexdigest()}",
                download_url="https://storage.example/source",
                schema_version="3",
                extractor_release=version("PyMuPDF"),
                option_hash=OPTION_HASH,
                limits=settings.limits,
                page_selection={"kind": "window", "page_start": start, "page_end": end},
            )
            snapshots = []

            class Control:
                def claim(self, dispatch_id, work=work):
                    return WorkClaim(work=work)

                def report(self, outcome):
                    assert outcome.kind == "succeeded"

            def persist(url, snapshot, timeout, snapshots=snapshots):
                snapshots.append(snapshot)
                return UUID(int=4)

            before = time.perf_counter()
            assert run_operation(
                work.dispatch_id,
                settings,
                Control(),
                downloader=lambda *args: source,
                snapshot_writer=persist,
            )
            elapsed = time.perf_counter() - before
            result = snapshots[0]
            content = result.content
            assert selected[-1] == list(range(start - 1, end))
            assert (
                content.coverage.page_start == start
                and content.coverage.page_end == end
            )
            assert content.page_count == 1210 and content.diagnostics.page_count == 3
            assert content.chunks and all(
                start <= e.page <= end for e in content.elements
            )
            running = {e.id for e in content.elements if e.is_header_footer}
            assert all(
                not running.intersection(c.metadata.element_ids) for c in content.chunks
            )
            current = {e.id: e for e in content.elements}
            comparison = {}
            if previous:
                shared = previous.keys() & current.keys()
                comparison = {
                    "shared_elements": len(shared),
                    "changed_text_or_classification": sum(
                        (previous[k].text, previous[k].boxclass)
                        != (current[k].text, current[k].boxclass)
                        for k in shared
                    ),
                }
            print(
                json.dumps(
                    {
                        "coverage": content.coverage.model_dump(),
                        "seconds": round(elapsed, 3),
                        "peak_process_mib": round(
                            resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024, 1
                        ),
                        "result_bytes": len(
                            canonical_bytes(result.model_dump(mode="json"))
                        ),
                        "elements": len(content.elements),
                        "chunks": len(content.chunks),
                        "chunk_ranges": [
                            (c.metadata.page_start, c.metadata.page_end)
                            for c in content.chunks
                        ],
                        "section_depths": [
                            len(c.metadata.section_path) for c in content.chunks
                        ],
                        **comparison,
                    }
                )
            )
            previous = current
    finally:
        pymupdf.Document.to_chunks = real_native


if __name__ == "__main__":
    main()

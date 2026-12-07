"""Real HTTP smoke for claim → native extraction → outcome, with a test writer."""

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from uuid import UUID

import pytest

from pdf_service.contracts import (
    OUTCOME,
    ClaimedWork,
    ExtractionSnapshot,
    SuccessfulOutcome,
    WorkClaim,
)
from pdf_service.control import HttpControlClient
from pdf_service.operation import run_operation
from pdf_service.settings import Settings


@pytest.mark.parametrize(
    "selection", [{"kind": "full"}, {"kind": "window", "page_start": 1, "page_end": 1}]
)
def test_http_claim_native_extraction_persistence_and_outcome(
    selection: dict,
    work: ClaimedWork,
    settings: Settings,
    pdf_source: bytes,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    work = ClaimedWork.model_validate(
        {**work.model_dump(), "page_selection": selection}
    )
    monkeypatch.setattr(
        "google.oauth2.id_token.fetch_id_token", lambda *args: "test-identity-token"
    )
    events: list[str] = []
    snapshots: list[ExtractionSnapshot] = []
    requests: list[tuple[str, str | None, object]] = []

    class ControlHandler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            requests.append((self.path, self.headers.get("Authorization"), payload))
            events.append(self.path)
            response = (
                WorkClaim(work=work).model_dump_json().encode()
                if self.path.endswith("claim")
                else b"{}"
            )
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)

        def log_message(self, *args: object) -> None:
            pass

    def download(
        url: str, hosts: tuple[str, ...], max_bytes: int, timeout: int
    ) -> bytes:
        events.append("download")
        assert url == work.download_url
        assert hosts == settings.allowed_storage_hosts
        return pdf_source

    def persist(database_url: str, snapshot: ExtractionSnapshot, timeout: int) -> UUID:
        events.append("persist")
        snapshots.append(snapshot)
        return UUID(int=4)

    with ThreadingHTTPServer(("127.0.0.1", 0), ControlHandler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with HttpControlClient(
                f"http://127.0.0.1:{server.server_port}", "test-audience"
            ) as control:
                assert run_operation(
                    work.dispatch_id,
                    settings,
                    control,
                    downloader=download,
                    snapshot_writer=persist,
                )
        finally:
            server.shutdown()
            thread.join()
    assert events == [
        "/internal/pdf-worker/claim",
        "download",
        "persist",
        "/internal/pdf-worker/outcome",
    ]
    assert all(
        authorization == "Bearer test-identity-token"
        for _, authorization, _ in requests
    )
    assert requests[0][2] == {"dispatch_id": str(work.dispatch_id)}
    outcome = OUTCOME.validate_python(requests[1][2])
    assert isinstance(outcome, SuccessfulOutcome)
    assert outcome.result_hash == snapshots[0].result_hash
    assert snapshots[0].content.chunks[0].metadata.element_ids

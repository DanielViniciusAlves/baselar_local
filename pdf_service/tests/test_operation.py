from datetime import UTC, datetime, timedelta
from types import SimpleNamespace
from uuid import UUID

import httpx
import pytest

from pdf_service import operation
from pdf_service.contracts import (
    ClaimedWork,
    ClaimResponse,
    ExtractionSnapshot,
    FailedOutcome,
    Outcome,
    ResourceLimits,
    SkippedClaim,
    SuccessfulOutcome,
    WorkClaim,
)
from pdf_service.failures import OperationFailure
from pdf_service.operation import run_operation
from pdf_service.settings import Settings


class RecordingControl:
    def __init__(self, claim: ClaimResponse, *, fail_report: bool = False):
        self.response = claim
        self.outcomes: list[Outcome] = []
        self.fail_report = fail_report

    def claim(self, dispatch_id: UUID) -> ClaimResponse:
        return self.response

    def report(self, outcome: Outcome) -> None:
        self.outcomes.append(outcome)
        if self.fail_report:
            raise httpx.ConnectError("private transport detail")


class RecordingIO:
    def __init__(self, source: bytes):
        self.source = source
        self.downloads: list[tuple[str, tuple[str, ...], int, int]] = []
        self.snapshots: list[ExtractionSnapshot] = []
        self.persist_timeout: int | None = None

    def download(
        self, url: str, hosts: tuple[str, ...], max_bytes: int, timeout: int
    ) -> bytes:
        self.downloads.append((url, hosts, max_bytes, timeout))
        return self.source

    def persist(
        self, database_url: str, snapshot: ExtractionSnapshot, timeout: int
    ) -> UUID:
        assert database_url == "postgresql://worker:secret@example/db"
        self.snapshots.append(snapshot)
        self.persist_timeout = timeout
        return UUID(int=4)


def test_skipped_dispatch_is_success_without_download_or_persistence(
    settings: Settings,
) -> None:
    control = RecordingControl(SkippedClaim(reason="already completed"))
    io = RecordingIO(b"unused")
    assert run_operation(
        UUID(int=1),
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert not control.outcomes and not io.downloads and not io.snapshots


def test_success_persists_one_complete_snapshot_then_reports(
    work: ClaimedWork, settings: Settings, pdf_source: bytes
) -> None:
    io = RecordingIO(pdf_source)
    control = RecordingControl(WorkClaim(work=work))
    assert run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert len(io.downloads) == len(io.snapshots) == len(control.outcomes) == 1
    snapshot = io.snapshots[0]
    outcome = control.outcomes[0]
    assert isinstance(outcome, SuccessfulOutcome)
    assert outcome.snapshot_id == UUID(int=4)
    assert outcome.result_hash == snapshot.result_hash
    assert snapshot.schema_version == "3"
    assert snapshot.lease_token == work.lease_token
    assert snapshot.content.chunks[0].metadata.element_ids
    assert snapshot.result_hash == snapshot.model_dump(mode="json")["result_hash"]
    assert 0 < io.persist_timeout <= io.downloads[0][3] < work.limits.timeout_seconds


@pytest.mark.parametrize(
    ("changes", "category"),
    [
        ({"dispatch_id": UUID(int=9)}, "work-unavailable"),
        ({"schema_version": "1"}, "invalid-extraction"),
        ({"schema_version": "2"}, "invalid-extraction"),
        ({"extractor_release": "unsupported"}, "invalid-extraction"),
        ({"option_hash": "sha256:" + "0" * 64}, "invalid-extraction"),
        ({"limits": ResourceLimits(max_source_bytes=100_000_000)}, "resource-limit"),
        ({"lease_expires_at": datetime.now(UTC) - timedelta(seconds=10)}, "timeout"),
    ],
)
def test_rejected_claim_never_downloads_or_persists(
    work: ClaimedWork, settings: Settings, changes: dict, category: str
) -> None:
    claimed = ClaimedWork.model_validate({**work.model_dump(), **changes})
    control = RecordingControl(WorkClaim(work=claimed))
    io = RecordingIO(b"unused")
    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert not io.downloads and not io.snapshots
    assert len(control.outcomes) == 1
    assert isinstance(control.outcomes[0], FailedOutcome)
    assert control.outcomes[0].failure_category == category


@pytest.mark.parametrize(
    "stage", ["download", "source-hash", "extract", "persist", "result-size"]
)
def test_stage_failure_reports_once_without_success(
    work: ClaimedWork, settings: Settings, pdf_source: bytes, stage: str
) -> None:
    if stage == "extract":
        pdf_source = b"invalid PDF"
        from hashlib import sha256

        work = ClaimedWork.model_validate(
            {
                **work.model_dump(),
                "source_hash": f"sha256:{sha256(pdf_source).hexdigest()}",
            }
        )
    if stage == "result-size":
        work = ClaimedWork.model_validate(
            {**work.model_dump(), "limits": ResourceLimits(max_result_bytes=1)}
        )
    control = RecordingControl(WorkClaim(work=work))
    io = RecordingIO(b"changed" if stage == "source-hash" else pdf_source)

    def fail_download(*args: object) -> bytes:
        raise OperationFailure("source-unavailable")

    def fail_persistence(*args: object) -> UUID:
        raise OperationFailure("persistence-failed")

    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=fail_download if stage == "download" else io.download,
        snapshot_writer=fail_persistence if stage == "persist" else io.persist,
    )
    assert not io.snapshots
    assert len(control.outcomes) == 1
    assert isinstance(control.outcomes[0], FailedOutcome)
    expected = {
        "download": "source-unavailable",
        "source-hash": "source-hash-mismatch",
        "extract": "invalid-pdf",
        "persist": "persistence-failed",
        "result-size": "resource-limit",
    }
    assert control.outcomes[0].failure_category == expected[stage]


@pytest.mark.parametrize("persisted", [False, True])
def test_report_failure_keeps_commit_status_and_does_not_retry(
    work: ClaimedWork,
    settings: Settings,
    pdf_source: bytes,
    persisted: bool,
    capsys: pytest.CaptureFixture[str],
) -> None:
    control = RecordingControl(WorkClaim(work=work), fail_report=True)
    io = RecordingIO(pdf_source if persisted else b"wrong content")
    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert len(control.outcomes) == 1
    assert len(io.snapshots) == int(persisted)
    status = "snapshot-persisted" if persisted else "operation-failed"
    assert capsys.readouterr().out == f"outcome-report-failed: {status}\n"


def test_exhausted_download_budget_stops_before_native_extraction(
    work: ClaimedWork,
    settings: Settings,
    pdf_source: bytes,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    clock = [100.0]
    monkeypatch.setattr(operation, "time", SimpleNamespace(monotonic=lambda: clock[0]))
    work = ClaimedWork.model_validate(
        {
            **work.model_dump(),
            "lease_expires_at": datetime.now(UTC) + timedelta(seconds=30),
        }
    )
    io = RecordingIO(pdf_source)
    control = RecordingControl(WorkClaim(work=work))

    def slow_download(
        url: str, hosts: tuple[str, ...], max_bytes: int, timeout: int
    ) -> bytes:
        assert 0 < timeout <= 30
        clock[0] += 31
        return io.download(url, hosts, max_bytes, timeout)

    def unexpected_extraction(*args: object, **kwargs: object) -> None:
        raise AssertionError("extraction must not start after the deadline")

    monkeypatch.setattr(operation, "extract_pdf", unexpected_extraction)
    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=slow_download,
        snapshot_writer=io.persist,
    )
    assert not io.snapshots
    assert isinstance(control.outcomes[0], FailedOutcome)
    assert control.outcomes[0].failure_category == "timeout"


def test_exhausted_extraction_budget_never_persists(
    work: ClaimedWork,
    settings: Settings,
    pdf_source: bytes,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    clock = [100.0]
    monkeypatch.setattr(operation, "time", SimpleNamespace(monotonic=lambda: clock[0]))
    real_extract = operation.extract_pdf

    def slow_extract(source: bytes, *, limits: ResourceLimits, **kwargs):
        result = real_extract(source, limits=limits, **kwargs)
        clock[0] += 2_000
        return result

    monkeypatch.setattr(operation, "extract_pdf", slow_extract)
    io = RecordingIO(pdf_source)
    control = RecordingControl(WorkClaim(work=work))
    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert not io.snapshots
    assert isinstance(control.outcomes[0], FailedOutcome)
    assert control.outcomes[0].failure_category == "timeout"

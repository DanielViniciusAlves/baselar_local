"""Execute one authorized claim and deliver its outcome once."""

import time
from collections.abc import Callable
from datetime import UTC, datetime
from hashlib import sha256
from importlib.metadata import version
from typing import Protocol, TypedDict
from uuid import UUID

import httpx

from pdf_service.contracts import (
    SCHEMA_VERSION,
    ClaimedWork,
    ClaimResponse,
    ExtractionSnapshot,
    FailedOutcome,
    Outcome,
    SuccessfulOutcome,
)
from pdf_service.download import download_pdf
from pdf_service.extractor import OPTION_HASH, extract_pdf
from pdf_service.failures import OperationFailure
from pdf_service.persistence import write_snapshot
from pdf_service.serialization import canonical_bytes
from pdf_service.settings import Settings


class FencingIdentity(TypedDict):
    dispatch_id: UUID
    execution_id: str
    lease_token: UUID


class ControlClient(Protocol):
    def claim(self, dispatch_id: UUID) -> ClaimResponse: ...
    def report(self, outcome: Outcome) -> None: ...


Downloader = Callable[[str, tuple[str, ...], int, int], bytes]
SnapshotWriter = Callable[[str, ExtractionSnapshot, int], UUID]


def run_operation(
    dispatch_id: UUID,
    settings: Settings,
    control: ControlClient,
    *,
    downloader: Downloader = download_pdf,
    snapshot_writer: SnapshotWriter = write_snapshot,
) -> bool:
    claim = control.claim(dispatch_id)
    if claim.kind == "skip":
        return True
    work = claim.work
    identity: FencingIdentity = {
        "dispatch_id": work.dispatch_id,
        "execution_id": work.execution_id,
        "lease_token": work.lease_token,
    }
    try:
        _validate_work(work, dispatch_id, settings)
        deadline = time.monotonic() + min(
            work.limits.timeout_seconds,
            (work.lease_expires_at - datetime.now(UTC)).total_seconds(),
        )
        source = downloader(
            work.download_url,
            settings.allowed_storage_hosts,
            work.limits.max_source_bytes,
            _remaining(deadline),
        )
        _remaining(deadline)
        if f"sha256:{sha256(source).hexdigest()}" != work.source_hash:
            raise OperationFailure("source-hash-mismatch")
        _remaining(deadline)
        content = extract_pdf(
            source, limits=work.limits, page_selection=work.page_selection
        )
        snapshot = ExtractionSnapshot(
            dispatch_id=work.dispatch_id,
            execution_id=work.execution_id,
            lease_token=work.lease_token,
            document_id=work.document_id,
            document_version=work.document_version,
            extractor_release=work.extractor_release,
            source_hash=work.source_hash,
            option_hash=work.option_hash,
            content=content,
        )
        if (
            len(canonical_bytes(snapshot.model_dump(mode="json")))
            > work.limits.max_result_bytes
        ):
            raise OperationFailure("resource-limit")
        snapshot_id = snapshot_writer(
            settings.database_url.get_secret_value(), snapshot, _remaining(deadline)
        )
        outcome: Outcome = SuccessfulOutcome(
            **identity, snapshot_id=snapshot_id, result_hash=snapshot.result_hash
        )
    except OperationFailure as error:
        outcome = FailedOutcome(**identity, failure_category=error.category)
    try:
        control.report(outcome)
    except (httpx.HTTPError, ValueError):
        status = (
            "snapshot-persisted" if outcome.kind == "succeeded" else "operation-failed"
        )
        print(f"outcome-report-failed: {status}")
        return False
    return outcome.kind == "succeeded"


def _validate_work(work: ClaimedWork, dispatch_id: UUID, settings: Settings) -> None:
    if work.dispatch_id != dispatch_id:
        raise OperationFailure("work-unavailable")
    ceilings = settings.limits.model_dump()
    if any(value > ceilings[name] for name, value in work.limits.model_dump().items()):
        raise OperationFailure("resource-limit")
    if (
        work.schema_version != SCHEMA_VERSION
        or work.extractor_release != version("PyMuPDF")
        or work.option_hash != OPTION_HASH
    ):
        raise OperationFailure("invalid-extraction")


def _remaining(deadline: float) -> int:
    remaining = int(deadline - time.monotonic())
    if remaining <= 0:
        raise OperationFailure("timeout")
    return remaining

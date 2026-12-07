from copy import deepcopy
from datetime import datetime
from uuid import UUID

import pytest
from pydantic import ValidationError

from pdf_service.contracts import (
    CLAIM_RESPONSE,
    OUTCOME,
    ClaimedWork,
    ExtractionContent,
    ExtractionSnapshot,
    ResourceLimits,
    SkippedClaim,
    WorkClaim,
)
from pdf_service.download import download_pdf
from pdf_service.extractor import EXTRACTION_OPTIONS, OPTION_HASH, extract_pdf
from pdf_service.failures import OperationFailure
from pdf_service.serialization import content_hash


def test_canonical_hash_is_independent_of_dictionary_order() -> None:
    assert content_hash({"b": 2, "a": 1}) == content_hash({"a": 1, "b": 2})
    assert content_hash(dict(EXTRACTION_OPTIONS)) == OPTION_HASH != content_hash({})


def test_numeric_budgets_reject_booleans() -> None:
    with pytest.raises(ValidationError):
        ResourceLimits(max_chunks=True)


@pytest.mark.parametrize(
    "payload",
    [
        {"kind": "work"},
        {"kind": "skip", "reason": "done", "work": {}},
        {"kind": "unknown"},
    ],
)
def test_claim_variants_reject_invalid_states(payload: dict) -> None:
    with pytest.raises(ValidationError):
        CLAIM_RESPONSE.validate_python(payload)


def test_claim_variants_decode_json(work: ClaimedWork) -> None:
    claimed = CLAIM_RESPONSE.validate_json(WorkClaim(work=work).model_dump_json())
    assert isinstance(claimed, WorkClaim) and claimed.work == work
    assert isinstance(
        CLAIM_RESPONSE.validate_json('{"kind":"skip","reason":"done"}'), SkippedClaim
    )


@pytest.mark.parametrize(
    "fields",
    [
        {"kind": "succeeded"},
        {
            "kind": "failed",
            "failure_category": "timeout",
            "result_hash": "sha256:" + "0" * 64,
        },
        {"kind": "failed", "failure_category": "unrecognized"},
    ],
)
def test_outcome_variants_reject_invalid_states(fields: dict) -> None:
    with pytest.raises(ValidationError):
        OUTCOME.validate_python(
            {
                "dispatch_id": UUID(int=1),
                "execution_id": "fixture",
                "lease_token": UUID(int=2),
                **fields,
            }
        )


def test_claim_requires_an_aware_lease(work: ClaimedWork) -> None:
    with pytest.raises(ValidationError):
        ClaimedWork.model_validate(
            {**work.model_dump(), "lease_expires_at": datetime(2026, 1, 1)}
        )


@pytest.mark.parametrize(
    "mutation",
    [
        "missing-element",
        "bad-page-range",
        "nonfinite-box",
        "reversed-box",
        "missing-box-page",
        "duplicate-chunk",
        "duplicate-element",
        "missing-element-page",
    ],
)
def test_native_content_rejects_invalid_provenance(
    pdf_source: bytes, mutation: str
) -> None:
    payload = deepcopy(
        extract_pdf(pdf_source, limits=ResourceLimits()).model_dump(mode="json")
    )
    metadata = payload["chunks"][0]["metadata"]
    if mutation == "missing-element":
        metadata["element_ids"] = ["absent"]
    elif mutation == "bad-page-range":
        metadata["page_end"] = 0
    elif mutation == "nonfinite-box":
        metadata["bboxes"][0][1] = float("nan")
    elif mutation == "reversed-box":
        metadata["bboxes"][0][3] = -1
    elif mutation == "missing-box-page":
        metadata["bboxes"][0][0] = 2
    elif mutation == "duplicate-chunk":
        payload["chunks"].append(payload["chunks"][0])
    elif mutation == "duplicate-element":
        payload["elements"].append(payload["elements"][0])
    else:
        payload["elements"][0]["page"] = 2
    with pytest.raises(ValidationError):
        ExtractionContent.model_validate(payload)


def test_diagnostics_reject_unexpected_shapes_instead_of_fabricating_zero(
    pdf_source: bytes,
) -> None:
    payload = extract_pdf(pdf_source, limits=ResourceLimits()).model_dump(mode="json")
    payload["diagnostics"]["chunk_count"] = {"unexpected": "value"}
    with pytest.raises(ValidationError):
        ExtractionContent.model_validate(payload)


def test_snapshot_hash_excludes_execution_but_includes_document_identity(
    work: ClaimedWork, pdf_source: bytes
) -> None:
    content = extract_pdf(pdf_source, limits=work.limits)
    fields = work.model_dump(
        exclude={"download_url", "lease_expires_at", "limits", "page_selection"}
    )
    first = ExtractionSnapshot(**fields, content=content)
    retry = ExtractionSnapshot(
        **{
            **fields,
            "dispatch_id": UUID(int=10),
            "execution_id": "retry",
            "lease_token": UUID(int=11),
        },
        content=content,
    )
    changed_document = ExtractionSnapshot(
        **{**fields, "document_version": 2}, content=content
    )
    assert first.result_hash == retry.result_hash != changed_document.result_hash
    encoded = first.model_dump(mode="json")
    assert encoded["result_hash"] == first.result_hash
    assert first.result_hash == content_hash(
        {
            key: value
            for key, value in encoded.items()
            if key not in {"result_hash", "dispatch_id", "execution_id", "lease_token"}
        }
    )
    assert "download_url" not in encoded and "lease_expires_at" not in encoded


@pytest.mark.parametrize(
    "url",
    [
        "https://storage.example:invalid/pdf",
        "https://storage.example/pdf#fragment",
        "https://user:secret@storage.example/pdf",
        "https://other.example/pdf",
    ],
)
def test_download_rejects_invalid_capabilities_before_network(url: str) -> None:
    with pytest.raises(OperationFailure, match="source-unavailable"):
        download_pdf(url, ("storage.example",), 100, 5)


def test_native_list_metadata_accepts_tuple_geometry(pdf_source: bytes) -> None:
    """to_dicts retains tuples inside list metadata, unlike its JSON export."""
    payload = extract_pdf(pdf_source, limits=ResourceLimits()).model_dump(mode="json")
    payload["chunks"][0]["metadata"]["lists"] = [
        {
            "items": [
                {"page": 1, "bbox": (72.0, 72.0, 100.0, 100.0), "text": "List item"}
            ],
            "bboxes": [(1, 72.0, 72.0, 100.0, 100.0)],
        }
    ]
    content = ExtractionContent.model_validate(payload)
    assert content.model_dump(mode="json")["chunks"][0]["metadata"]["lists"] == [
        {
            "items": [
                {"page": 1, "bbox": [72.0, 72.0, 100.0, 100.0], "text": "List item"}
            ],
            "bboxes": [[1, 72.0, 72.0, 100.0, 100.0]],
        }
    ]

"""Authorized physical page windows preserve native provenance and result identity."""

import json
from hashlib import sha256

import pymupdf
import pytest
from pydantic import TypeAdapter, ValidationError
from test_operation import RecordingControl, RecordingIO

from pdf_service.contracts import (
    ClaimedWork,
    ExtractionContent,
    ExtractionSnapshot,
    PageSelection,
    ResourceLimits,
    WindowSelection,
    WorkClaim,
)
from pdf_service.extractor import EXTRACTION_OPTIONS, extract_pdf
from pdf_service.failures import OperationFailure
from pdf_service.operation import run_operation


@pytest.fixture
def multipage() -> bytes:
    with pymupdf.open() as document:
        for number in range(1, 13):
            page = document.new_page(width=612, height=792)
            page.insert_text((72, 30), "Running study header")
            page.insert_text(
                (72, 200),
                f"Physical page {number}: café, ação and study material.\nA sentence continues",
            )
            page.insert_text((72, 770), f"Page {number}")
        return document.tobytes(no_new_id=True)


@pytest.mark.parametrize("start,end", [(1, 1), (12, 12), (2, 11), (5, 7)])
def test_selected_native_export(multipage, start, end):
    selection = WindowSelection(page_start=start, page_end=end)
    result = extract_pdf(multipage, limits=ResourceLimits(), page_selection=selection)
    with pymupdf.open(stream=multipage, filetype="pdf") as document:
        native = document.to_chunks(
            pages=list(range(start - 1, end)), **EXTRACTION_OPTIONS
        )
        assert result.model_dump(mode="json")["chunks"] == json.loads(
            native.to_json(include_tagged=False)
        )
        assert result.diagnostics.model_dump(mode="json") == native.diagnostics
        assert [(e.id, e.page, e.bbox) for e in result.elements] == [
            (e.id, e.page, e.bbox) for e in native.elements
        ]
    assert result.page_count == 12
    assert result.diagnostics.page_count == end - start + 1
    assert result.coverage.model_dump() == {
        "kind": "window",
        "page_start": start,
        "page_end": end,
    }
    assert all(start <= e.page <= end for e in result.elements)
    assert all(e.id.startswith(f"p{e.page}.") for e in result.elements)
    assert result.chunks
    assert all("Running study header" not in c.text for c in result.chunks)


@pytest.mark.parametrize(
    "bounds",
    [
        {},
        {"page_start": 1},
        {"page_start": True, "page_end": 1},
        {"page_start": 0, "page_end": 1},
        {"page_start": -1, "page_end": 1},
        {"page_start": 3, "page_end": 2},
        {"page_start": 1, "page_end": 11},
        {"page_start": 1.0, "page_end": 2},
        {"page_start": 1, "page_end": False},
    ],
)
def test_invalid_selection(bounds):
    with pytest.raises(ValidationError):
        TypeAdapter(PageSelection).validate_python({"kind": "window", **bounds})


@pytest.mark.parametrize("kind", ["blank", "image", "running-matter"])
def test_empty_windows_succeed_without_neighbor_text(kind):
    with pymupdf.open() as document:
        page = document.new_page(width=612, height=792)
        if kind == "image":
            pix = pymupdf.Pixmap(pymupdf.csRGB, (0, 0, 20, 20), False)
            pix.clear_with(200)
            page.insert_image((72, 200, 200, 300), pixmap=pix)
        elif kind == "running-matter":
            page.insert_text((72, 30), "Running header")
            page.insert_text((72, 770), "Page 1")
        document.new_page().insert_text((72, 200), "Neighbor text must not appear")
        source = document.tobytes()
    result = extract_pdf(
        source,
        limits=ResourceLimits(),
        page_selection=WindowSelection(page_start=1, page_end=1),
    )
    if kind != "image":
        assert not result.chunks
    else:
        assert result.diagnostics.figures_without_text
    assert result.coverage.page_end == 1
    assert all("Neighbor" not in e.text for e in result.elements)


def test_range_validation_and_total_page_cap(multipage):
    with pytest.raises(OperationFailure, match="invalid-page-range"):
        extract_pdf(
            multipage,
            limits=ResourceLimits(),
            page_selection=WindowSelection(page_start=12, page_end=13),
        )
    with pytest.raises(OperationFailure, match="resource-limit"):
        extract_pdf(
            multipage,
            limits=ResourceLimits(max_pdf_pages=10),
            page_selection=WindowSelection(page_start=1, page_end=1),
        )


def test_coverage_participates_in_hash_and_rejects_outside_references(work, multipage):
    fields = work.model_dump(
        exclude={"download_url", "lease_expires_at", "limits", "page_selection"}
    )

    def snapshot(start, end):
        return ExtractionSnapshot(
            **fields,
            content=extract_pdf(
                multipage,
                limits=work.limits,
                page_selection=WindowSelection(page_start=start, page_end=end),
            ),
        )

    first, retry, other = snapshot(5, 6), snapshot(5, 6), snapshot(6, 7)
    assert first.result_hash == retry.result_hash != other.result_hash
    assert {c.id for c in first.content.chunks} & {c.id for c in other.content.chunks}
    payload = first.content.model_dump()
    payload["elements"][0]["page"] = 1
    with pytest.raises(ValidationError):
        ExtractionContent.model_validate(payload)


@pytest.mark.parametrize("end,expected", [(7, True), (13, False)])
def test_authorized_operation_window(work, settings, multipage, end, expected):
    work = ClaimedWork.model_validate(
        {
            **work.model_dump(),
            "source_hash": f"sha256:{sha256(multipage).hexdigest()}",
            "page_selection": {"kind": "window", "page_start": 5, "page_end": end},
        }
    )
    control, io = RecordingControl(WorkClaim(work=work)), RecordingIO(multipage)
    assert (
        run_operation(
            work.dispatch_id,
            settings,
            control,
            downloader=io.download,
            snapshot_writer=io.persist,
        )
        is expected
    )
    if expected:
        assert io.snapshots[0].content.coverage.page_start == 5
        assert io.snapshots[0].content.coverage.page_end == end
    else:
        assert not io.snapshots
        assert control.outcomes[0].failure_category == "invalid-page-range"


def test_full_and_whole_document_window_have_distinct_identity(work, pdf_source):
    fields = work.model_dump(
        exclude={"download_url", "lease_expires_at", "limits", "page_selection"}
    )
    full = extract_pdf(pdf_source, limits=work.limits)
    window = extract_pdf(
        pdf_source,
        limits=work.limits,
        page_selection=WindowSelection(page_start=1, page_end=1),
    )
    assert (
        ExtractionSnapshot(**fields, content=full).result_hash
        != ExtractionSnapshot(**fields, content=window).result_hash
    )


@pytest.mark.parametrize("layout", ["columns", "rotated", "cropped", "table", "list"])
def test_layout_window_matches_native_export(layout):
    with pymupdf.open() as document:
        document.new_page().insert_text((72, 200), "Outside selected window")
        page = document.new_page(width=612, height=792)
        page.insert_text(
            (72, 200),
            "Continued sentence: café and ação.\n1. First study item\n2. Second study item",
        )
        if layout == "columns":
            page.insert_text(
                (340, 200), "Right column study passage.\nContinued right column."
            )
        elif layout == "rotated":
            page.set_rotation(90)
        elif layout == "cropped":
            page.set_cropbox(pymupdf.Rect(20, 20, 590, 770))
        elif layout == "table":
            for y in [300, 330, 360]:
                page.draw_line((72, y), (400, y))
            for x in [72, 230, 400]:
                page.draw_line((x, 300), (x, 360))
            page.insert_text((80, 320), "Topic")
            page.insert_text((240, 320), "Evidence")
            page.insert_text((80, 350), "Exam")
            page.insert_text((240, 350), "Source")
        source = document.tobytes()
    result = extract_pdf(
        source,
        limits=ResourceLimits(),
        page_selection=WindowSelection(page_start=2, page_end=2),
    )
    with pymupdf.open(stream=source, filetype="pdf") as document:
        native = document.to_chunks(pages=[1], **EXTRACTION_OPTIONS)
        assert result.model_dump(mode="json")["chunks"] == json.loads(
            native.to_json(include_tagged=False)
        )
    assert result.elements and all(e.page == 2 for e in result.elements)
    assert all("Outside selected" not in e.text for e in result.elements)


@pytest.mark.parametrize("failure", ["expired", "hash", "native"])
def test_failed_window_never_persists(work, settings, pdf_source, monkeypatch, failure):
    from datetime import UTC, datetime, timedelta

    from pdf_service import operation

    fields = {
        **work.model_dump(),
        "page_selection": {"kind": "window", "page_start": 1, "page_end": 1},
    }
    if failure == "expired":
        fields["lease_expires_at"] = datetime.now(UTC) - timedelta(seconds=5)
    work = ClaimedWork.model_validate(fields)
    io = RecordingIO(b"changed" if failure == "hash" else pdf_source)
    control = RecordingControl(WorkClaim(work=work))
    if failure == "native":

        def fail_native(*args, **kwargs):
            raise OperationFailure("invalid-pdf")

        monkeypatch.setattr(operation, "extract_pdf", fail_native)
    assert not run_operation(
        work.dispatch_id,
        settings,
        control,
        downloader=io.download,
        snapshot_writer=io.persist,
    )
    assert not io.snapshots
    assert control.outcomes[0].kind == "failed"
    assert (
        control.outcomes[0].failure_category
        == {
            "expired": "timeout",
            "hash": "source-hash-mismatch",
            "native": "invalid-pdf",
        }[failure]
    )

import json

import pymupdf
import pytest

from pdf_service.contracts import ResourceLimits
from pdf_service.extractor import EXTRACTION_OPTIONS, extract_pdf
from pdf_service.failures import OperationFailure


def test_native_export_is_preserved_without_chunk_reconstruction(
    pdf_source: bytes,
) -> None:
    with pymupdf.open(stream=pdf_source, filetype="pdf") as document:
        native = document.to_chunks(**EXTRACTION_OPTIONS)
        expected_chunks = json.loads(native.to_json(include_tagged=False))
        expected_diagnostics = native.diagnostics
    result = extract_pdf(pdf_source, limits=ResourceLimits())
    assert result.model_dump(mode="json")["chunks"] == expected_chunks
    assert result.model_dump(mode="json")["diagnostics"] == expected_diagnostics
    element = result.elements[0]
    chunk = result.chunks[0]
    assert chunk.text == element.text
    assert "Native extraction preserves source text." in element.text
    assert chunk.metadata.element_ids == (element.id,)
    assert chunk.metadata.bboxes[0] == (1, *element.bbox)
    assert element.bbox[0] == pytest.approx(72, abs=1)
    assert element.page == 1
    assert result.page_count == 1
    assert "dispatch_id" not in result.model_dump()


def test_blank_pages_remain_in_page_metadata() -> None:
    with pymupdf.open() as document:
        document.new_page()
        document.new_page().insert_text((72, 72), "Text on page two.")
        source = document.tobytes(no_new_id=True)
    result = extract_pdf(source, limits=ResourceLimits())
    assert result.page_count == 2
    assert result.elements[0].page == 2
    assert 1 in result.diagnostics.pages_without_chunks


@pytest.mark.parametrize(
    "limits",
    [
        ResourceLimits(max_source_bytes=1),
        ResourceLimits(max_text_characters=1),
        ResourceLimits(max_block_characters=1),
    ],
)
def test_input_and_text_caps_have_stable_failures(
    pdf_source: bytes, limits: ResourceLimits
) -> None:
    with pytest.raises(OperationFailure, match="resource-limit"):
        extract_pdf(pdf_source, limits=limits)


def test_malformed_protected_and_empty_pdfs_have_stable_failures() -> None:
    with pytest.raises(OperationFailure, match="invalid-pdf"):
        extract_pdf(b"not a PDF", limits=ResourceLimits())
    with pymupdf.open() as document:
        document.new_page().insert_text((72, 72), "Secret")
        encrypted = document.tobytes(
            encryption=pymupdf.PDF_ENCRYPT_AES_256, owner_pw="owner", user_pw="user"
        )
    with pytest.raises(OperationFailure, match="password-protected"):
        extract_pdf(encrypted, limits=ResourceLimits())
    with pymupdf.open() as document:
        document.new_page()
        blank = document.tobytes()
    with pytest.raises(OperationFailure, match="no-extractable-text"):
        extract_pdf(blank, limits=ResourceLimits())


def test_page_element_and_chunk_caps() -> None:
    with pymupdf.open() as document:
        for page_number in range(3):
            document.new_page().insert_textbox(
                (72, 72, 540, 720),
                f"Page {page_number}. "
                + "Exam preparation uses source material. " * 40,
            )
        source = document.tobytes()
    for limits in (
        ResourceLimits(max_pdf_pages=1),
        ResourceLimits(max_blocks=1),
        ResourceLimits(max_chunks=1),
    ):
        with pytest.raises(OperationFailure, match="resource-limit"):
            extract_pdf(source, limits=limits)


def test_headers_and_footers_are_retained_but_excluded_from_chunks() -> None:
    with pymupdf.open() as document:
        for number in range(1, 4):
            page = document.new_page(width=612, height=792)
            page.insert_text((72, 30), "Study material running header")
            page.insert_text((72, 200), f"Body passage on page {number} for retrieval.")
            page.insert_text((72, 770), f"Page {number}")
        source = document.tobytes(no_new_id=True)
    result = extract_pdf(source, limits=ResourceLimits())
    running_matter = {
        element.id for element in result.elements if element.is_header_footer
    }
    assert running_matter
    assert any(element.boxclass == "page-header" for element in result.elements)
    assert any(element.boxclass == "page-footer" for element in result.elements)
    assert result.diagnostics.header_footer_excluded > 0
    assert result.chunks
    for chunk in result.chunks:
        assert not running_matter.intersection(chunk.metadata.element_ids)
        assert "header_footer" not in chunk.metadata.types
        assert "Study material running header" not in chunk.text
    combined = "\n".join(chunk.text for chunk in result.chunks)
    for number in range(1, 4):
        assert f"Body passage on page {number}" in combined

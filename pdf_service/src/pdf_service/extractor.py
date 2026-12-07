"""Thin PyMuPDF adapter: native export, validation, and acceptance limits."""

from types import MappingProxyType
from typing import Any, cast

import pymupdf

from pdf_service.contracts import (
    Coverage,
    ExtractionContent,
    FullSelection,
    PageSelection,
    ResourceLimits,
)
from pdf_service.failures import OperationFailure
from pdf_service.serialization import content_hash

# Fixed, versioned extraction policy, not per-invocation configuration.
EXTRACTION_OPTIONS = MappingProxyType(
    {
        "use_ocr": False,
        "header_footer_mode": "exclude",
        "table_output": "markdown",
        "embed_images": False,
        "write_images": False,
        "max_tokens": 400,
        "min_tokens": 120,
        "breakpoint_threshold": 0.5,
        "merge_small_chunks": True,
        "respect_section_starts": True,
        "table_mode": "preserve",
    }
)
OPTION_HASH = content_hash(dict(EXTRACTION_OPTIONS))


FULL_SELECTION = FullSelection()


def extract_pdf(
    source: bytes,
    *,
    limits: ResourceLimits,
    page_selection: PageSelection = FULL_SELECTION,
) -> ExtractionContent:
    if len(source) > limits.max_source_bytes:
        raise OperationFailure("resource-limit")
    try:
        document = cast(Any, pymupdf.open(stream=source, filetype="pdf"))
    except Exception as error:
        raise OperationFailure("invalid-pdf") from error
    with document:
        if document.needs_pass:
            raise OperationFailure("password-protected")
        if not 1 <= document.page_count <= limits.max_pdf_pages:
            raise OperationFailure("resource-limit")
        start = 1 if page_selection.kind == "full" else page_selection.page_start
        end = (
            document.page_count
            if page_selection.kind == "full"
            else page_selection.page_end
        )
        if end > document.page_count:
            raise OperationFailure("invalid-page-range")
        coverage = Coverage(kind=page_selection.kind, page_start=start, page_end=end)
        try:
            # PyMuPDF 2.2 installs this public method dynamically; its stub omits it.
            native = (
                document.to_chunks(**EXTRACTION_OPTIONS)
                if page_selection.kind == "full"
                else document.to_chunks(
                    pages=list(range(start - 1, end)), **EXTRACTION_OPTIONS
                )
            )
        except Exception as error:
            raise OperationFailure("invalid-pdf") from error
        if len(native.elements) > limits.max_blocks or len(native) > limits.max_chunks:
            raise OperationFailure("resource-limit")
        try:
            content = ExtractionContent.model_validate(
                {
                    "page_count": document.page_count,
                    "coverage": coverage,
                    "elements": native.elements,
                    "chunks": native.to_dicts(include_tagged=False),
                    "diagnostics": native.diagnostics,
                }
            )
        except (TypeError, ValueError) as error:
            raise OperationFailure("invalid-extraction") from error
        if page_selection.kind == "full" and not any(
            element.text.strip() for element in content.elements
        ):
            raise OperationFailure("no-extractable-text")
        if sum(
            len(element.text) for element in content.elements
        ) > limits.max_text_characters or any(
            len(element.text) > limits.max_block_characters
            for element in content.elements
        ):
            raise OperationFailure("resource-limit")
        return content

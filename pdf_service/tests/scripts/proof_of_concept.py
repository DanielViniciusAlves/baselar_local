"""Generate a fixture-only native PyMuPDF extraction observation."""

import pymupdf

from pdf_service.contracts import ResourceLimits
from pdf_service.extractor import extract_pdf


def main() -> None:
    with pymupdf.open() as document:
        document.new_page(width=612, height=792).insert_text(
            (72, 200),
            "Fixture evidence for native PyMuPDF chunks.\n"
            "This paragraph contains several lines of study material.\n"
            "Each sentence provides context for the document reader.\n"
            "The final line completes the body passage.",
        )
        source = document.tobytes(no_new_id=True)
    result = extract_pdf(source, limits=ResourceLimits())
    print(
        f"PyMuPDF {pymupdf.VersionBind}: {len(result.elements)} elements, {len(result.chunks)} chunks"
    )


if __name__ == "__main__":
    main()

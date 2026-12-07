from datetime import UTC, datetime, timedelta
from hashlib import sha256
from importlib.metadata import version
from uuid import UUID

import pymupdf
import pytest

from pdf_service.contracts import SCHEMA_VERSION, ClaimedWork, ResourceLimits
from pdf_service.extractor import OPTION_HASH
from pdf_service.settings import Settings


@pytest.fixture
def pdf_source() -> bytes:
    with pymupdf.open() as document:
        document.new_page(width=612, height=792).insert_text(
            (72, 200),
            "Native extraction preserves source text.\n"
            "This paragraph contains several lines of study material.\n"
            "Each sentence provides context for the document reader.\n"
            "The final line completes the body passage.",
        )
        return document.tobytes(no_new_id=True)


@pytest.fixture
def work(pdf_source: bytes) -> ClaimedWork:
    return ClaimedWork(
        dispatch_id=UUID(int=1),
        execution_id="fixture-execution",
        lease_token=UUID(int=2),
        lease_expires_at=datetime.now(UTC) + timedelta(minutes=5),
        document_id=UUID(int=3),
        document_version=1,
        source_hash=f"sha256:{sha256(pdf_source).hexdigest()}",
        download_url="https://storage.example/private.pdf?token=private",
        schema_version=SCHEMA_VERSION,
        extractor_release=version("PyMuPDF"),
        option_hash=OPTION_HASH,
        limits=ResourceLimits(),
    )


@pytest.fixture
def settings() -> Settings:
    return Settings(
        control_url="https://nuxt.example",
        control_audience="https://nuxt.example",
        database_url="postgresql://worker:secret@example/db",
        allowed_storage_hosts=("storage.example",),
    )

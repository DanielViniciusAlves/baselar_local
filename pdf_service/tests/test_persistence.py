"""Opt-in real restricted RPC tests; uses disposable owner rows in local Supabase."""

import os
from collections.abc import Iterator
from hashlib import sha256
from importlib.metadata import version
from uuid import UUID, uuid4

import psycopg
import pymupdf
import pytest
from psycopg.conninfo import make_conninfo
from psycopg.types.json import Jsonb

from pdf_service.contracts import ExtractionSnapshot, ResourceLimits, WindowSelection
from pdf_service.extractor import OPTION_HASH, extract_pdf
from pdf_service.failures import OperationFailure
from pdf_service.persistence import write_snapshot

DATABASE = os.environ.get("BASELAR_TEST_DATABASE_URL")
pytestmark = pytest.mark.skipif(not DATABASE, reason="requires local Supabase database")


@pytest.fixture
def persisted_source() -> Iterator[tuple[str, UUID, UUID, UUID, str]]:
    assert DATABASE
    owner, context, source, job = (uuid4() for _ in range(4))
    source_hash = "sha256:" + "a" * 64
    with psycopg.connect(DATABASE, autocommit=True) as admin:
        admin.execute("grant baselar_extractor_writer to postgres")
        admin.execute(
            "insert into auth.users(id,email) values(%s,%s)",
            (owner, f"{owner}@example.test"),
        )
        admin.execute(
            "insert into public.user_exam_contexts(id,owner_id,exam_id) values(%s,%s,'11111111-1111-4111-8111-111111111111')",
            (context, owner),
        )
        admin.execute(
            "insert into public.source_documents(id,owner_id,exam_context_id,exam_id,title,format,content_hash,storage_path,origin) values(%s,%s,%s,'11111111-1111-4111-8111-111111111111','Native RPC fixture','pdf',%s,%s,'user_upload')",
            (source, owner, context, source_hash, f"{owner}/native.pdf"),
        )
        admin.execute(
            "insert into public.ingestion_jobs(id,owner_id,exam_context_id,exam_id,source_document_id,document_version) values(%s,%s,%s,'11111111-1111-4111-8111-111111111111',%s,1)",
            (job, owner, context, source),
        )
    try:
        yield DATABASE, owner, source, job, source_hash
    finally:
        with psycopg.connect(DATABASE, autocommit=True) as admin:
            admin.execute(
                "delete from private.extraction_receipts where snapshot_id in (select id from public.extraction_snapshots where owner_id=%s)",
                (owner,),
            )
            admin.execute(
                "delete from private.ingestion_executions where dispatch_id in (select id from private.ingestion_dispatches where job_id=%s)",
                (job,),
            )
            admin.execute(
                "delete from private.ingestion_dispatches where job_id=%s", (job,)
            )
            admin.execute("delete from auth.users where id=%s", (owner,))


def test_actual_native_payload_hash_float_geometry_and_idempotency(
    persisted_source, pdf_source: bytes
) -> None:
    database, _owner, source, job, source_hash = persisted_source
    with psycopg.connect(database, autocommit=True) as admin:
        dispatch = admin.execute(
            "select public.create_ingestion_dispatch(%s,%s,%s)",
            (job, version("PyMuPDF"), OPTION_HASH),
        ).fetchone()[0]
        claim = admin.execute(
            "select public.claim_extraction_dispatch(%s)", (dispatch,)
        ).fetchone()[0]
    snapshot = ExtractionSnapshot(
        dispatch_id=dispatch,
        execution_id=claim["execution_id"],
        lease_token=claim["lease_token"],
        document_id=source,
        document_version=1,
        extractor_release=version("PyMuPDF"),
        source_hash=source_hash,
        option_hash=OPTION_HASH,
        content=extract_pdf(pdf_source, limits=ResourceLimits()),
    )
    writer = make_conninfo(database, options="-c role=baselar_extractor_writer")
    result = write_snapshot(writer, snapshot, 10)
    assert write_snapshot(writer, snapshot, 10) == result
    with psycopg.connect(database) as admin:
        row = admin.execute(
            "select result_hash,canonical_result from public.extraction_snapshots where id=%s",
            (result,),
        ).fetchone()
        assert row[0] == snapshot.result_hash
        assert "sha256:" + sha256(row[1].encode()).hexdigest() == snapshot.result_hash
        element = admin.execute(
            "select native from public.extraction_elements where snapshot_id=%s order by ordinal limit 1",
            (result,),
        ).fetchone()[0]
        assert element == snapshot.content.elements[0].model_dump(mode="json")
        assert (
            admin.execute(
                "select active_snapshot_id from public.source_documents where id=%s",
                (source,),
            ).fetchone()[0]
            is None
        )
        assert (
            admin.execute(
                "select snapshot_id from private.extraction_receipts where execution_id=%s",
                (claim["execution_id"],),
            ).fetchone()[0]
            == result
        )
    with psycopg.connect(database, autocommit=True) as admin:
        admin.execute(
            "update private.ingestion_executions set lease_expires_at=clock_timestamp()-interval '1 second' where id=%s",
            (claim["execution_id"],),
        )
    with pytest.raises(OperationFailure, match="persistence-failed"):
        write_snapshot(writer, snapshot, 10)
    # A whole-document-sized window is a separate result even when every
    # native ID and text happens to match the full extraction.
    with psycopg.connect(database, autocommit=True) as admin:
        admin.execute(
            "update public.ingestion_jobs set lease_expires_at=clock_timestamp()-interval '1 second' where id=%s",
            (job,),
        )
        window_dispatch = uuid4()
        admin.execute(
            "insert into private.ingestion_dispatches(id,job_id,stage,source_document_id,document_version,source_hash,schema_version,extractor_release,options_hash,page_selection) values(%s,%s,'extraction',%s,1,%s,'3',%s,%s,%s)",
            (
                window_dispatch,
                job,
                source,
                source_hash,
                version("PyMuPDF"),
                OPTION_HASH,
                Jsonb({"kind": "window", "page_start": 1, "page_end": 1}),
            ),
        )
        window_claim = admin.execute(
            "select public.claim_extraction_dispatch(%s)", (window_dispatch,)
        ).fetchone()[0]
    window_snapshot = ExtractionSnapshot(
        dispatch_id=window_dispatch,
        execution_id=window_claim["execution_id"],
        lease_token=window_claim["lease_token"],
        document_id=source,
        document_version=1,
        extractor_release=version("PyMuPDF"),
        source_hash=source_hash,
        option_hash=OPTION_HASH,
        content=extract_pdf(
            pdf_source,
            limits=ResourceLimits(),
            page_selection=WindowSelection(page_start=1, page_end=1),
        ),
    )
    window_result = write_snapshot(writer, window_snapshot, 10)
    assert window_result != result
    with psycopg.connect(database) as admin:
        assert (
            admin.execute(
                "select count(*) from public.extraction_chunks where id=%s and snapshot_id in (%s,%s)",
                (snapshot.content.chunks[0].id, result, window_result),
            ).fetchone()[0]
            == 2
        )
        assert (
            admin.execute(
                "select active_snapshot_id from public.source_documents where id=%s",
                (source,),
            ).fetchone()[0]
            is None
        )


@pytest.mark.parametrize("bounds", [(1, 1), (1, 10), (10, 10), (2, 2)])
def test_window_preserves_total_pages_and_never_publishes(
    persisted_source, bounds
) -> None:
    database, _owner, source, job, source_hash = persisted_source
    start, end = bounds
    with pymupdf.open() as pdf:
        for page in range(1, 11):
            native_page = pdf.new_page()
            if page != 2:
                native_page.insert_text(
                    (72, 200),
                    f"Native body on physical page {page}.\nStudy text with source geometry.",
                )
        content = extract_pdf(
            pdf.tobytes(no_new_id=True),
            limits=ResourceLimits(),
            page_selection=WindowSelection(page_start=start, page_end=end),
        )
    with psycopg.connect(database, autocommit=True) as admin:
        dispatch = uuid4()
        # A window requires an explicit authorization decision, never queue-owned bounds.
        admin.execute(
            "insert into private.ingestion_dispatches(id,job_id,stage,source_document_id,document_version,source_hash,schema_version,extractor_release,options_hash,page_selection) values(%s,%s,'extraction',%s,1,%s,'3',%s,%s,%s)",
            (
                dispatch,
                job,
                source,
                source_hash,
                version("PyMuPDF"),
                OPTION_HASH,
                Jsonb({"kind": "window", "page_start": start, "page_end": end}),
            ),
        )
        claim = admin.execute(
            "select public.claim_extraction_dispatch(%s)", (dispatch,)
        ).fetchone()[0]
    snapshot = ExtractionSnapshot(
        dispatch_id=dispatch,
        execution_id=claim["execution_id"],
        lease_token=claim["lease_token"],
        document_id=source,
        document_version=1,
        extractor_release=version("PyMuPDF"),
        source_hash=source_hash,
        option_hash=OPTION_HASH,
        content=content,
    )
    result = write_snapshot(
        make_conninfo(database, options="-c role=baselar_extractor_writer"),
        snapshot,
        10,
    )
    with psycopg.connect(database) as admin:
        assert admin.execute(
            "select page_count,coverage from public.extraction_snapshots where id=%s",
            (result,),
        ).fetchone() == (10, {"kind": "window", "page_start": start, "page_end": end})
        assert admin.execute(
            "select active_snapshot_id,status from public.source_documents where id=%s",
            (source,),
        ).fetchone() == (None, "processing")
        if start == end == 2:
            assert (
                admin.execute(
                    "select count(*) from public.extraction_chunks where snapshot_id=%s",
                    (result,),
                ).fetchone()[0]
                == 0
            )

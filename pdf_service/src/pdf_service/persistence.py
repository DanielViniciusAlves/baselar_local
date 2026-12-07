from uuid import UUID

import psycopg
from psycopg.types.json import Jsonb

from pdf_service.contracts import ExtractionSnapshot
from pdf_service.embeddings import EmbeddingResult
from pdf_service.failures import OperationFailure
from pdf_service.indexing import IndexingClaim
from pdf_service.serialization import canonical_bytes


def write_snapshot(
    database_url: str, snapshot: ExtractionSnapshot, timeout_seconds: int
) -> UUID:
    if not database_url:
        raise OperationFailure("persistence-failed")
    try:
        with psycopg.connect(
            database_url, connect_timeout=max(1, min(10, timeout_seconds))
        ) as connection:
            role = connection.execute("select current_user").fetchone()
            if not role or role[0] != "baselar_extractor_writer":
                raise OperationFailure("persistence-failed")
            connection.execute(
                "select set_config('statement_timeout', %s, true)",
                (f"{timeout_seconds * 1000}ms",),
            )
            payload = snapshot.model_dump(mode="json")
            immutable = snapshot.model_dump(
                mode="json",
                exclude={"result_hash", "dispatch_id", "execution_id", "lease_token"},
            )
            payload["canonical_result"] = canonical_bytes(immutable).decode("utf-8")
            row = connection.execute(
                "select public.write_extraction_snapshot(%s::jsonb)", (Jsonb(payload),)
            ).fetchone()
        if not row or not isinstance(row[0], UUID):
            raise OperationFailure("persistence-failed")
        return row[0]
    except OperationFailure:
        raise
    except Exception as error:
        raise OperationFailure("persistence-failed") from error


def write_vectors(
    database_url: str,
    claim: IndexingClaim,
    results: list[EmbeddingResult],
    timeout_seconds: int,
) -> None:
    """Publish one complete, fenced embedding result through the indexing RPC."""
    if not database_url:
        raise OperationFailure("persistence-failed")
    try:
        with psycopg.connect(
            database_url, connect_timeout=max(1, min(10, timeout_seconds))
        ) as connection:
            role = connection.execute("select current_user").fetchone()
            if not role or role[0] != "baselar_indexing_writer":
                raise OperationFailure("persistence-failed")
            connection.execute(
                "select set_config('statement_timeout', %s, true)",
                (f"{timeout_seconds * 1000}ms",),
            )
            vectors = [
                {
                    "native_chunk_id": result.chunk_id,
                    "embedding": list(result.vector),
                    "input_version": result.input_version,
                    "input_hash": result.input_hash,
                }
                for result in results
            ]
            row = connection.execute(
                "select public.complete_indexing_job(%s,%s,%s,%s,%s,%s::jsonb)",
                (
                    claim.dispatch_id,
                    claim.execution_id,
                    claim.lease_token,
                    claim.model,
                    claim.model_version,
                    Jsonb(vectors),
                ),
            ).fetchone()
            if not row or not isinstance(row[0], dict) or row[0].get("kind") != "accepted":
                raise OperationFailure("persistence-failed")
    except OperationFailure:
        raise
    except Exception as error:
        raise OperationFailure("persistence-failed") from error

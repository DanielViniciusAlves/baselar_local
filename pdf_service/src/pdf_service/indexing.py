"""Independently retryable embedding operation for a verified extraction."""

from __future__ import annotations

import time
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Protocol
from uuid import UUID

from pdf_service.embeddings import (
    DIMENSIONS,
    INPUT_VERSION,
    MODEL,
    MODEL_VERSION,
    EmbeddingInput,
    EmbeddingProvider,
    EmbeddingResult,
    validate_results,
)
from pdf_service.failures import OperationFailure


@dataclass(frozen=True)
class IndexingClaim:
    dispatch_id: UUID
    execution_id: UUID
    lease_token: UUID
    lease_expires_at: datetime
    snapshot_id: UUID
    model: str = MODEL
    model_version: str = MODEL_VERSION
    input_version: str = INPUT_VERSION
    batch_size: int = 32
    timeout_seconds: int = 1200


@dataclass(frozen=True)
class IndexedChunk:
    chunk_id: str
    text: str
    title: str = ""
    page_start: int | None = None
    page_end: int | None = None
    section_path: tuple[str, ...] = ()

    def embedding_input(self) -> EmbeddingInput:
        return EmbeddingInput(
            chunk_id=self.chunk_id,
            text=self.text,
            title=self.title,
            page_start=self.page_start,
            page_end=self.page_end,
            section_path=self.section_path,
        )


class IndexingControl(Protocol):
    def claim(self, job_id: UUID) -> IndexingClaim | None: ...
    def report_failure(self, claim: IndexingClaim, category: str) -> None: ...


class ChunkReader(Protocol):
    def read(self, claim: IndexingClaim) -> list[IndexedChunk]: ...


class VectorWriter(Protocol):
    def write(
        self, claim: IndexingClaim, results: list[EmbeddingResult]
    ) -> None: ...


def run_embedding_operation(
    job_id: UUID,
    provider: EmbeddingProvider,
    control: IndexingControl,
    reader: ChunkReader,
    writer: VectorWriter,
    *,
    monotonic: Callable[[], float] = time.monotonic,
) -> bool:
    claim = control.claim(job_id)
    if claim is None:
        return True
    try:
        _validate_claim(claim)
        deadline = min(
            monotonic() + claim.timeout_seconds,
            monotonic() + max(0, (claim.lease_expires_at - datetime.now(UTC)).total_seconds()),
        )
        chunks = reader.read(claim)
        if not chunks or any(not chunk.text.strip() for chunk in chunks):
            raise OperationFailure("embedding-failed")
        all_results: list[EmbeddingResult] = []
        for start in range(0, len(chunks), claim.batch_size):
            if monotonic() >= deadline:
                raise OperationFailure("timeout")
            inputs = [chunk.embedding_input() for chunk in chunks[start : start + claim.batch_size]]
            batch = provider.embed(inputs)
            validate_results(inputs, batch)
            if any(
                (result.model, result.model_version, result.input_version)
                != (claim.model, claim.model_version, claim.input_version)
                for result in batch
            ):
                raise OperationFailure("embedding-failed")
            all_results.extend(batch)
        if monotonic() >= deadline:
            raise OperationFailure("timeout")
        writer.write(claim, all_results)
    except OperationFailure as error:
        control.report_failure(claim, error.category)
        return False
    except (ValueError, RuntimeError, TimeoutError):
        control.report_failure(claim, "embedding-failed")
        return False
    return True


def _validate_claim(claim: IndexingClaim) -> None:
    if claim.batch_size <= 0 or claim.batch_size > 128 or claim.timeout_seconds <= 0:
        raise OperationFailure("resource-limit")
    if claim.model != MODEL or claim.model_version != MODEL_VERSION or claim.input_version != INPUT_VERSION:
        raise OperationFailure("embedding-failed")
    if claim.lease_expires_at <= datetime.now(UTC):
        raise OperationFailure("timeout")


__all__ = ["DIMENSIONS", "IndexedChunk", "IndexingClaim", "run_embedding_operation"]

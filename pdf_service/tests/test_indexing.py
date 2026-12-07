from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID

from pdf_service.embeddings import DeterministicEmbeddingProvider, EmbeddingResult
from pdf_service.indexing import (
    IndexedChunk,
    IndexingClaim,
    run_embedding_operation,
)


class Control:
    def __init__(self, claim):
        self.claim_value = claim
        self.failures = []

    def claim(self, _job_id):
        return self.claim_value

    def report_failure(self, _claim, category):
        self.failures.append(category)


class Reader:
    def __init__(self, chunks):
        self.chunks = chunks

    def read(self, _claim):
        return self.chunks


class Writer:
    def __init__(self):
        self.results = []

    def write(self, _claim, results):
        self.results = results


def claim(**changes):
    values: dict[str, Any] = {
        "dispatch_id": UUID(int=1),
        "execution_id": UUID(int=2),
        "lease_token": UUID(int=3),
        "lease_expires_at": datetime.now(UTC) + timedelta(minutes=5),
        "snapshot_id": UUID(int=4),
    }
    values.update(changes)
    return IndexingClaim(**values)


def test_embedding_operation_batches_and_writes_only_after_complete_success():
    control = Control(claim(batch_size=1))
    writer = Writer()
    chunks = [IndexedChunk("a", "first"), IndexedChunk("b", "second")]
    assert run_embedding_operation(
        UUID(int=9), DeterministicEmbeddingProvider(), control, Reader(chunks), writer
    )
    assert len(writer.results) == 2
    assert not control.failures
    assert all(result.input_hash.startswith("sha256:") for result in writer.results)


def test_provider_failure_reports_retryable_embedding_failure_without_write():
    class Broken:
        def embed(self, _inputs):
            raise RuntimeError("provider secret")

        def query(self, _text):
            raise AssertionError

    control = Control(claim())
    writer = Writer()
    assert not run_embedding_operation(
        UUID(int=9), Broken(), control, Reader([IndexedChunk("a", "first")]), writer
    )
    assert control.failures == ["embedding-failed"]
    assert writer.results == []


def test_provider_with_wrong_profile_is_rejected():
    class WrongProfile:
        def embed(self, inputs):
            return [EmbeddingResult(item.chunk_id, (1.0,) * 768, model="wrong") for item in inputs]

        def query(self, _text):
            raise AssertionError

    control = Control(claim())
    writer = Writer()
    assert not run_embedding_operation(
        UUID(int=9), WrongProfile(), control, Reader([IndexedChunk("a", "first")]), writer
    )
    assert control.failures == ["embedding-failed"]

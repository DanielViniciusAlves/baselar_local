"""Provider-neutral embedding seam and an explicit local testing provider."""

import math
import re
from collections.abc import Sequence
from dataclasses import dataclass
from hashlib import sha256
from typing import Protocol

DIMENSIONS = 768
MODEL = "local-deterministic"
MODEL_VERSION = "1"
INPUT_VERSION = "native-context-v1"
MAX_TITLE_CHARACTERS = 256
MAX_SECTION_CHARACTERS = 1024


@dataclass(frozen=True)
class EmbeddingInput:
    chunk_id: str
    text: str
    title: str = ""
    page_start: int | None = None
    page_end: int | None = None
    section_path: tuple[str, ...] = ()

    @property
    def formatted_text(self) -> str:
        title = self.title.strip()[:MAX_TITLE_CHARACTERS]
        section = " / ".join(part.strip() for part in self.section_path if part.strip())[
            :MAX_SECTION_CHARACTERS
        ]
        page = ""
        if self.page_start is not None:
            page = f"pages {self.page_start}-{self.page_end or self.page_start}"
        context = "\n".join(
            part for part in (f"title: {title}" if title else "", page, f"section: {section}" if section else "") if part
        )
        return f"{context}\npassage: {self.text}" if context else f"passage: {self.text}"

    @property
    def input_hash(self) -> str:
        return "sha256:" + sha256(self.formatted_text.encode("utf-8")).hexdigest()


@dataclass(frozen=True)
class EmbeddingResult:
    chunk_id: str
    vector: tuple[float, ...]
    model: str = MODEL
    model_version: str = MODEL_VERSION
    input_version: str = INPUT_VERSION
    input_hash: str = ""


class EmbeddingProvider(Protocol):
    def embed(self, inputs: Sequence[EmbeddingInput]) -> list[EmbeddingResult]: ...
    def query(self, text: str) -> tuple[float, ...]: ...


def validate_results(
    inputs: Sequence[EmbeddingInput], results: Sequence[EmbeddingResult]
) -> None:
    expected = {item.chunk_id for item in inputs}
    if len(expected) != len(inputs) or len(results) != len(inputs):
        raise ValueError("invalid embedding membership")
    if {item.chunk_id for item in results} != expected:
        raise ValueError("invalid embedding membership")
    profiles = {(result.model, result.model_version, result.input_version) for result in results}
    if len(profiles) != 1:
        raise ValueError("inconsistent embedding profile")
    for input_item, result in zip(inputs, results, strict=True):
        if result.input_hash and result.input_hash != input_item.input_hash:
            raise ValueError("embedding input hash mismatch")
        if (
            len(result.vector) != DIMENSIONS
            or not all(math.isfinite(value) for value in result.vector)
            or not any(result.vector)
        ):
            raise ValueError("invalid embedding vector")


class DeterministicEmbeddingProvider:
    """Token hashing for local fixtures only; no production relevance guarantee."""

    def query(self, text: str) -> tuple[float, ...]:
        tokens = re.findall(r"\w+", text.casefold())
        if not tokens:
            raise ValueError("empty embedding input")
        vector = [0.0] * DIMENSIONS
        for token in tokens:
            digest = sha256(token.encode("utf-8")).digest()
            vector[int.from_bytes(digest[:4]) % DIMENSIONS] += (
                1.0 if digest[4] & 1 else -1.0
            )
        magnitude = math.sqrt(sum(value * value for value in vector))
        if magnitude == 0:
            raise ValueError("zero embedding vector")
        return tuple(value / magnitude for value in vector)

    def embed(self, inputs: Sequence[EmbeddingInput]) -> list[EmbeddingResult]:
        results = [
            EmbeddingResult(
                item.chunk_id,
                self.query(item.formatted_text),
                input_hash=item.input_hash,
            )
            for item in inputs
        ]
        validate_results(inputs, results)
        return results

"""Validated work, native extraction content, and snapshot persistence contracts."""

from __future__ import annotations

from typing import Annotated, Literal
from uuid import UUID

from pydantic import (
    AwareDatetime,
    BaseModel,
    ConfigDict,
    Field,
    FiniteFloat,
    StringConstraints,
    TypeAdapter,
    computed_field,
    model_validator,
)

from pdf_service.serialization import content_hash

SCHEMA_VERSION = "3"
Sha256Hash = Annotated[str, StringConstraints(pattern=r"^sha256:[0-9a-f]{64}$")]
NativeHash = Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{64}$")]
PositiveInt = Annotated[int, Field(strict=True, gt=0)]
NonNegativeInt = Annotated[int, Field(strict=True, ge=0)]
RecordId = Annotated[str, StringConstraints(min_length=1, max_length=128)]
Geometry = tuple[FiniteFloat, FiniteFloat, FiniteFloat, FiniteFloat]
PageGeometry = tuple[PositiveInt, FiniteFloat, FiniteFloat, FiniteFloat, FiniteFloat]
FailureCategory = Literal[
    "resource-limit",
    "source-hash-mismatch",
    "invalid-pdf",
    "invalid-page-range",
    "password-protected",
    "no-extractable-text",
    "timeout",
    "source-unavailable",
    "persistence-failed",
    "invalid-extraction",
    "work-unavailable",
    "embedding-failed",
]


class Contract(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)


class FullSelection(Contract):
    kind: Literal["full"] = "full"


class WindowSelection(Contract):
    kind: Literal["window"] = "window"
    page_start: PositiveInt
    page_end: PositiveInt

    @model_validator(mode="after")
    def bounded_range(self) -> WindowSelection:
        if not 0 <= self.page_end - self.page_start < 10:
            raise ValueError("window must contain one to ten ordered pages")
        return self


PageSelection = Annotated[FullSelection | WindowSelection, Field(discriminator="kind")]


class Coverage(Contract):
    kind: Literal["full", "window"]
    page_start: PositiveInt
    page_end: PositiveInt

    @model_validator(mode="after")
    def ordered_range(self) -> Coverage:
        if self.page_end < self.page_start:
            raise ValueError("coverage must be ordered")
        if self.kind == "window" and self.page_end - self.page_start >= 10:
            raise ValueError("window exceeds ten pages")
        return self


class ResourceLimits(Contract):
    max_source_bytes: PositiveInt = 10 * 1024 * 1024
    max_pdf_pages: PositiveInt = 5_000
    max_text_characters: PositiveInt = 5_000_000
    max_blocks: PositiveInt = 100_000
    max_chunks: PositiveInt = 100_000
    max_block_characters: PositiveInt = 100_000
    max_result_bytes: PositiveInt = 64 * 1024 * 1024
    timeout_seconds: PositiveInt = 1_200


class Invocation(Contract):
    dispatch_id: UUID


class ElementRecord(Contract):
    """The retained native element shape; sequence order is reading order."""

    model_config = ConfigDict(from_attributes=True)

    id: RecordId
    page: PositiveInt
    box: NonNegativeInt
    boxclass: Annotated[str, StringConstraints(min_length=1, max_length=64)]
    text: str
    bbox: Geometry
    is_header_footer: bool

    @model_validator(mode="after")
    def ordered_geometry(self) -> ElementRecord:
        x0, y0, x1, y1 = self.bbox
        if x1 < x0 or y1 < y0:
            raise ValueError("element geometry must be ordered")
        return self


class ChunkListItem(Contract):
    page: PositiveInt
    bbox: Geometry
    text: str


class ChunkList(Contract):
    items: tuple[ChunkListItem, ...]
    bboxes: tuple[PageGeometry, ...]


class ChunkMetadata(Contract):
    """Native chunk metadata, without flattening or discarding export fields."""

    page_start: PositiveInt
    page_end: PositiveInt
    bboxes: tuple[PageGeometry, ...]
    types: tuple[str, ...]
    section_id: str | None
    section_path: tuple[str, ...]
    token_count: NonNegativeInt
    element_ids: tuple[RecordId, ...] = Field(min_length=1)
    table_ids: tuple[str, ...]
    figure_ids: tuple[str, ...]
    lists: tuple[ChunkList, ...]
    ocr: Literal[False]
    file_path: str | None
    page_count: PositiveInt | None


class RetrievalChunk(Contract):
    """One unmodified native to_dicts(include_tagged=False) record."""

    id: RecordId
    text: str
    content_hash: NativeHash
    metadata: ChunkMetadata


class ExtractionDiagnostics(Contract):
    chunk_count: NonNegativeInt
    element_count: NonNegativeInt
    table_count: NonNegativeInt
    figure_count: NonNegativeInt
    section_count: NonNegativeInt
    page_count: NonNegativeInt
    pages_without_chunks: tuple[PositiveInt, ...]
    zero_chunk_causes: tuple[str, ...]
    figures_without_text: tuple[str, ...]
    degenerate_tables: tuple[str, ...]
    header_footer_excluded: NonNegativeInt


class ExtractionContent(Contract):
    """Native extraction evidence, independent of document or execution identity."""

    page_count: PositiveInt
    coverage: Coverage
    elements: tuple[ElementRecord, ...]
    chunks: tuple[RetrievalChunk, ...]
    diagnostics: ExtractionDiagnostics

    @model_validator(mode="after")
    def valid_provenance(self) -> ExtractionContent:
        start, end = self.coverage.page_start, self.coverage.page_end
        if end > self.page_count or (
            self.coverage.kind == "full" and (start != 1 or end != self.page_count)
        ):
            raise ValueError("coverage is outside the document")
        pages = range(start, end + 1)
        elements = {element.id: element for element in self.elements}
        if len(elements) != len(self.elements):
            raise ValueError("element IDs must be unique")
        if any(element.page not in pages for element in self.elements):
            raise ValueError("element references a missing page")
        if len({chunk.id for chunk in self.chunks}) != len(self.chunks):
            raise ValueError("chunk IDs must be unique")
        for chunk in self.chunks:
            metadata = chunk.metadata
            if not start <= metadata.page_start <= metadata.page_end <= end:
                raise ValueError("chunk page range is invalid")
            for reference in metadata.element_ids:
                element = elements.get(reference)
                if element is None or not (
                    metadata.page_start <= element.page <= metadata.page_end
                ):
                    raise ValueError("chunk element reference is invalid")
            for page, x0, y0, x1, y1 in metadata.bboxes:
                if not metadata.page_start <= page <= metadata.page_end:
                    raise ValueError("chunk box references a missing page")
                if x1 < x0 or y1 < y0:
                    raise ValueError("chunk box geometry must be ordered")
            for listing in metadata.lists:
                for item in listing.items:
                    if (
                        item.page not in pages
                        or item.bbox[2] < item.bbox[0]
                        or item.bbox[3] < item.bbox[1]
                    ):
                        raise ValueError("list item geometry is invalid")
                for page, x0, y0, x1, y1 in listing.bboxes:
                    if page not in pages or x1 < x0 or y1 < y0:
                        raise ValueError("list geometry is invalid")
        return self


class ClaimedWork(Contract):
    dispatch_id: UUID
    execution_id: str = Field(min_length=1, max_length=256)
    lease_token: UUID
    lease_expires_at: AwareDatetime
    document_id: UUID
    document_version: PositiveInt
    source_hash: Sha256Hash
    download_url: str = Field(min_length=1, max_length=8192)
    schema_version: str
    extractor_release: str
    option_hash: Sha256Hash
    limits: ResourceLimits
    page_selection: PageSelection = FullSelection()


class WorkClaim(Contract):
    kind: Literal["work"] = "work"
    work: ClaimedWork


class SkippedClaim(Contract):
    kind: Literal["skip"] = "skip"
    reason: str


ClaimResponse = Annotated[WorkClaim | SkippedClaim, Field(discriminator="kind")]
CLAIM_RESPONSE = TypeAdapter(ClaimResponse)


class ExtractionSnapshot(Contract):
    dispatch_id: UUID
    execution_id: str = Field(min_length=1, max_length=256)
    lease_token: UUID
    document_id: UUID
    document_version: PositiveInt
    schema_version: Literal["3"] = SCHEMA_VERSION
    extractor_release: str
    source_hash: Sha256Hash
    option_hash: Sha256Hash
    content: ExtractionContent

    @computed_field
    @property
    def result_hash(self) -> str:
        """Hash immutable content/provenance, excluding attempt-specific fencing."""
        return content_hash(
            self.model_dump(
                mode="json",
                exclude={"result_hash", "dispatch_id", "execution_id", "lease_token"},
            )
        )


class ExecutionIdentity(Contract):
    dispatch_id: UUID
    execution_id: str = Field(min_length=1, max_length=256)
    lease_token: UUID


class SuccessfulOutcome(ExecutionIdentity):
    kind: Literal["succeeded"] = "succeeded"
    snapshot_id: UUID
    result_hash: Sha256Hash


class FailedOutcome(ExecutionIdentity):
    kind: Literal["failed"] = "failed"
    failure_category: FailureCategory


Outcome = Annotated[SuccessfulOutcome | FailedOutcome, Field(discriminator="kind")]
OUTCOME = TypeAdapter(Outcome)

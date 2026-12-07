import math

import pytest
from pdf_service.embeddings import (
    DeterministicEmbeddingProvider,
    EmbeddingInput,
    validate_results,
)


def test_query_matches_the_expected_passage():
    provider = DeterministicEmbeddingProvider()
    inputs = [
        EmbeddingInput("law", "constitutional law rights"),
        EmbeddingInput("math", "algebra arithmetic numbers"),
    ]
    results = provider.embed(inputs)
    query = provider.query("constitutional rights")
    assert len(query) == 768
    assert math.isclose(sum(x * x for x in query), 1)
    scores = [
        sum(x * y for x, y in zip(query, result.vector, strict=True))
        for result in results
    ]
    assert scores[0] > scores[1]
    assert provider.embed(inputs) == results


def test_invalid_vector_cannot_pass_validation():
    from pdf_service.embeddings import EmbeddingResult

    with pytest.raises(ValueError):
        validate_results(
            [EmbeddingInput("one", "text")], [EmbeddingResult("one", (1.0,))]
        )


def test_embedding_input_is_bounded_and_hashed():
    item = EmbeddingInput(
        "one", "canonical passage", "T" * 500, 2, 3, ("Chapter", "Section")
    )
    assert len(item.formatted_text) < 1500
    assert item.input_hash.startswith("sha256:")
    assert item.input_hash == item.input_hash

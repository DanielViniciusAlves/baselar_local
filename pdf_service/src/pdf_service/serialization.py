"""Canonical encoding shared by option identity and persisted content."""

import json
from hashlib import sha256


def canonical_bytes(value: object) -> bytes:
    return json.dumps(
        value,
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
        allow_nan=False,
    ).encode("utf-8")


def content_hash(value: object) -> str:
    return f"sha256:{sha256(canonical_bytes(value)).hexdigest()}"

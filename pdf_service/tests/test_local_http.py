import json
import subprocess
import sys

import pymupdf


def test_short_pages_remain_searchable_when_native_chunks_are_empty() -> None:
    with pymupdf.open() as document:
        document.new_page().insert_text((72, 72), "Mulch helps soil retain water.")
        document.new_page().insert_text((72, 72), "Drip irrigation waters plant roots.")
        source = document.tobytes()

    result = subprocess.run(
        [sys.executable, "-m", "pdf_service.http", "--worker"],
        input=source,
        capture_output=True,
        timeout=30,
        check=True,
    )
    payload = json.loads(result.stdout)
    assert payload["passages"] == payload["pages"]
    assert [passage["page"] for passage in payload["passages"]] == [1, 2]

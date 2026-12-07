"""Private HTTP entry point for local PDF extraction."""

import json
import re
import subprocess
import sys
from collections import defaultdict
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import BoundedSemaphore
from time import monotonic

from pdf_service.contracts import ResourceLimits
from pdf_service.extractor import OPTION_HASH, extract_pdf
from pdf_service.failures import OperationFailure
from pdf_service.serialization import canonical_bytes

LIMITS = ResourceLimits(
    max_source_bytes=25 * 1024 * 1024,
    max_pdf_pages=300,
    timeout_seconds=120,
)
REQUEST_TIMEOUT = 30
PORT = 8000
FAILURES = {
    2: (422, "invalid-pdf"),
    3: (422, "password-protected"),
    4: (422, "no-extractable-text"),
    5: (413, "resource-limit"),
}


def extract_in_worker() -> int:
    source = sys.stdin.buffer.read(LIMITS.max_source_bytes + 1)
    try:
        content = extract_pdf(source, limits=LIMITS)
    except OperationFailure as error:
        return next(
            (
                exit_code
                for exit_code, (_, code) in FAILURES.items()
                if code == error.category
            ),
            1,
        )

    # Native layout represents images without OCR as synthetic figure markers.
    elements = {
        element.id: element
        for element in content.elements
        if element.boxclass != "picture"
        or not re.fullmatch(r"\[Figure [^\]\n]+\]", element.text.strip())
    }
    page_text: dict[int, list[str]] = defaultdict(list)
    for element in elements.values():
        if element.text.strip():
            page_text[element.page].append(element.text)

    if not page_text:
        return 4

    passages: list[dict[str, int | str]] = []
    for chunk in content.chunks:
        if chunk.metadata.page_start == chunk.metadata.page_end and all(
            element_id in elements for element_id in chunk.metadata.element_ids
        ):
            passages.append({"page": chunk.metadata.page_start, "text": chunk.text})
            continue

        # Rebuild cross-page passages and passages containing figure markers.
        by_page: dict[int, list[str]] = defaultdict(list)
        for element_id in chunk.metadata.element_ids:
            element = elements.get(element_id)
            if element is not None and element.text.strip():
                by_page[element.page].append(element.text)
        passages.extend(
            {"page": page, "text": "\n\n".join(blocks)}
            for page, blocks in by_page.items()
        )

    covered_pages = {passage["page"] for passage in passages}
    passages.extend(
        {"page": page, "text": "\n\n".join(blocks)}
        for page, blocks in page_text.items()
        if page not in covered_pages
    )
    passages.sort(key=lambda passage: int(passage["page"]))

    payload = canonical_bytes(
        {
            "version": 1,
            "sourceHash": f"sha256:{sha256(source).hexdigest()}",
            "optionHash": OPTION_HASH,
            "pages": [
                {"page": page, "text": "\n\n".join(page_text[page])}
                for page in range(1, content.page_count + 1)
            ],
            "passages": passages,
            "diagnostics": content.diagnostics.model_dump(mode="json"),
        }
    )
    if len(payload) > LIMITS.max_result_bytes:
        return 5
    sys.stdout.buffer.write(payload)
    return 0


class ExtractionHandler(BaseHTTPRequestHandler):
    timeout = REQUEST_TIMEOUT
    extraction_slot = BoundedSemaphore()

    def log_message(self, format: str, *args: object) -> None:
        # Request paths and headers are private.
        pass

    def reply(self, status: int, body: bytes) -> None:
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def fail(self, status: int, code: str) -> None:
        self.reply(status, json.dumps({"error": {"code": code}}).encode())

    def do_GET(self) -> None:
        if self.path == "/health":
            self.reply(200, b'{"status":"ok"}')
        else:
            self.fail(404, "not-found")

    def do_POST(self) -> None:
        if self.path != "/extract":
            self.fail(404, "not-found")
            return

        hashes = self.headers.get_all("x-source-sha256", [])
        if len(hashes) != 1 or not re.fullmatch(
            r"(?:sha256:)?[0-9a-fA-F]{64}", hashes[0]
        ):
            self.fail(400, "invalid-source-hash")
            return

        lengths = self.headers.get_all("Content-Length", [])
        if self.headers.get("Transfer-Encoding") is not None or len(lengths) != 1:
            self.fail(400, "invalid-content-length")
            return
        length_digits = lengths[0]
        if not re.fullmatch(r"[0-9]+", length_digits):
            self.fail(400, "invalid-content-length")
            return
        length_digits = length_digits.lstrip("0") or "0"
        if (
            len(length_digits) > len(str(LIMITS.max_source_bytes))
            or int(length_digits) > LIMITS.max_source_bytes
        ):
            self.fail(413, "resource-limit")
            return

        if not self.extraction_slot.acquire(blocking=False):
            self.fail(503, "extractor-busy")
            return
        try:
            self.extract(int(length_digits), hashes[0].removeprefix("sha256:").lower())
        finally:
            self.extraction_slot.release()

    def extract(self, length: int, expected_hash: str) -> None:
        source = bytearray()
        deadline = monotonic() + REQUEST_TIMEOUT
        try:
            while len(source) < length:
                remaining = deadline - monotonic()
                if remaining <= 0:
                    raise TimeoutError
                self.connection.settimeout(remaining)
                part = self.rfile.read1(min(64 * 1024, length - len(source)))
                if not part:
                    self.fail(400, "incomplete-body")
                    return
                source.extend(part)
        except TimeoutError:
            self.connection.settimeout(REQUEST_TIMEOUT)
            self.fail(408, "request-timeout")
            return
        self.connection.settimeout(REQUEST_TIMEOUT)

        if sha256(source).hexdigest() != expected_hash:
            self.fail(400, "source-hash-mismatch")
            return

        try:
            result = subprocess.run(
                [sys.executable, "-m", "pdf_service.http", "--worker"],
                input=source,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                timeout=LIMITS.timeout_seconds,
                check=False,
            )
        except subprocess.TimeoutExpired:
            self.fail(504, "extraction-timeout")
            return
        except OSError:
            self.fail(500, "internal-failure")
            return

        if result.returncode == 0:
            self.reply(200, result.stdout)
        else:
            self.fail(*FAILURES.get(result.returncode, (500, "internal-failure")))


if __name__ == "__main__":
    if sys.argv[1:] == ["--worker"]:
        sys.exit(extract_in_worker())
    with ThreadingHTTPServer(("0.0.0.0", PORT), ExtractionHandler) as server:
        server.serve_forever()

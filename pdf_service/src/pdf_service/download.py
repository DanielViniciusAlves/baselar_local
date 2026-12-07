import time
from urllib.parse import urlparse

import httpx

from pdf_service.failures import OperationFailure


def download_pdf(
    url: str, allowed_hosts: tuple[str, ...], max_bytes: int, timeout_seconds: int
) -> bytes:
    try:
        parsed = urlparse(url)
        port = parsed.port
    except ValueError as error:
        raise OperationFailure("source-unavailable") from error
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.hostname.lower() not in allowed_hosts
        or port not in (None, 443)
        or parsed.username
        or parsed.password
        or parsed.fragment
    ):
        raise OperationFailure("source-unavailable")
    timeout = httpx.Timeout(timeout_seconds, connect=min(10, timeout_seconds))
    deadline = time.monotonic() + timeout_seconds
    try:
        with (
            httpx.Client(timeout=timeout, follow_redirects=False) as client,
            client.stream("GET", url) as response,
        ):
            if response.status_code != 200:
                raise OperationFailure("source-unavailable")
            length = response.headers.get("content-length")
            if length:
                try:
                    if int(length) > max_bytes:
                        raise OperationFailure("resource-limit")
                except ValueError:
                    raise OperationFailure("source-unavailable") from None
            content = bytearray()
            for chunk in response.iter_bytes(chunk_size=64 * 1024):
                if time.monotonic() >= deadline:
                    raise OperationFailure("timeout")
                if len(content) + len(chunk) > max_bytes:
                    raise OperationFailure("resource-limit")
                content.extend(chunk)
            if not content:
                raise OperationFailure("source-unavailable")
            return bytes(content)
    except OperationFailure:
        raise
    except httpx.TimeoutException as error:
        raise OperationFailure("timeout") from error
    except httpx.HTTPError as error:
        raise OperationFailure("source-unavailable") from error

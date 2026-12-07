"""Google-authenticated adapter for the proposed Nuxt work-control contract."""

from typing import Any, Self, cast
from uuid import UUID

import google.auth.transport.requests
import google.oauth2.id_token
import httpx

from pdf_service.contracts import CLAIM_RESPONSE, ClaimResponse, Outcome


class HttpControlClient:
    """Adapter for the proposed Nuxt control endpoints; endpoints are not implemented yet."""

    def __init__(self, base_url: str, audience: str):
        request = google.auth.transport.requests.Request()
        id_token_module: Any = cast(Any, google.oauth2.id_token)
        fetch_token = id_token_module.fetch_id_token
        token = cast(str, fetch_token(request, audience))
        self.client = httpx.Client(
            base_url=base_url, headers={"Authorization": f"Bearer {token}"}, timeout=20
        )

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *_: object) -> None:
        self.client.close()

    def claim(self, dispatch_id: UUID) -> ClaimResponse:
        response = self.client.post(
            "/internal/pdf-worker/claim", json={"dispatch_id": str(dispatch_id)}
        )
        response.raise_for_status()
        return CLAIM_RESPONSE.validate_json(response.content)

    def report(self, outcome: Outcome) -> None:
        response = self.client.post(
            "/internal/pdf-worker/outcome", json=outcome.model_dump(mode="json")
        )
        response.raise_for_status()

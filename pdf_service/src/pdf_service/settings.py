from typing import Annotated, cast

from pydantic import SecretStr, field_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict

from pdf_service.contracts import ResourceLimits


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_prefix="PDF_WORKER_", env_nested_delimiter="__", extra="ignore"
    )

    control_url: str
    database_url: SecretStr
    allowed_storage_hosts: Annotated[tuple[str, ...], NoDecode]
    control_audience: str
    limits: ResourceLimits = ResourceLimits()

    @field_validator("allowed_storage_hosts", mode="before")
    @classmethod
    def parse_hosts(cls, value: object) -> object:
        if isinstance(value, str):
            return tuple(
                host.strip().lower() for host in value.split(",") if host.strip()
            )
        return value

    @field_validator("limits", mode="before")
    @classmethod
    def parse_limit_environment(cls, value: object) -> object:
        if isinstance(value, dict):
            entries = cast(dict[str, object], value)
            return {
                key: int(item) if isinstance(item, str) and item.isdecimal() else item
                for key, item in entries.items()
            }
        return value

    @field_validator("control_url")
    @classmethod
    def require_https(cls, value: str) -> str:
        if not value.startswith("https://"):
            raise ValueError("control URL must use HTTPS")
        return value.rstrip("/")

import os
import subprocess
from pathlib import Path

import pytest

from pdf_service import main


@pytest.mark.parametrize(
    "arguments",
    [[], ["extract"], ["extract", "--dispatch-id", "not-a-uuid"]],
)
def test_cli_rejects_malformed_invocation(arguments: list[str]) -> None:
    worker = Path(__file__).parents[1] / ".venv/bin/pdf-worker"
    result = subprocess.run(
        [str(worker), *arguments], check=False, capture_output=True, text=True
    )
    assert result.returncode == 2
    assert "Traceback" not in result.stderr


def test_cli_requires_configuration() -> None:
    worker = Path(__file__).parents[1] / ".venv/bin/pdf-worker"
    environment = {
        name: value
        for name, value in os.environ.items()
        if not name.startswith("PDF_WORKER_")
    }
    result = subprocess.run(
        [
            str(worker),
            "extract",
            "--dispatch-id",
            "00000000-0000-4000-8000-000000000000",
        ],
        env=environment,
        check=False,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 2
    assert result.stdout == "invalid-configuration\n"
    assert "Traceback" not in result.stderr


def test_control_initialization_failure_is_an_operation_failure(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    from pdf_service.control import HttpControlClient

    monkeypatch.setattr(
        "sys.argv",
        [
            "pdf-worker",
            "extract",
            "--dispatch-id",
            "00000000-0000-4000-8000-000000000000",
        ],
    )
    for key, value in {
        "CONTROL_URL": "https://nuxt.example",
        "CONTROL_AUDIENCE": "https://nuxt.example",
        "DATABASE_URL": "postgresql://worker:secret@example/db",
        "ALLOWED_STORAGE_HOSTS": "storage.example",
    }.items():
        monkeypatch.setenv(f"PDF_WORKER_{key}", value)

    def invalid_control(*args: object) -> None:
        raise ValueError("private remote claim details")

    monkeypatch.setattr(HttpControlClient, "__init__", invalid_control)
    assert main() == 1
    assert capsys.readouterr().out == "operation-failed\n"

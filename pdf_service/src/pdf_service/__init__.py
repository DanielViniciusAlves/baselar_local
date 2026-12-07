import argparse

from pydantic import ValidationError


def main() -> int:
    parser = argparse.ArgumentParser(prog="pdf-worker")
    subparsers = parser.add_subparsers(dest="command", required=True)
    extract = subparsers.add_parser("extract")
    extract.add_argument("--dispatch-id", required=True)
    arguments = parser.parse_args()
    try:
        from pdf_service.contracts import Invocation
        from pdf_service.control import HttpControlClient
        from pdf_service.operation import run_operation
        from pdf_service.settings import Settings

        invocation = Invocation.model_validate({"dispatch_id": arguments.dispatch_id})
        settings = Settings()  # pyright: ignore[reportCallIssue]
    except (ValidationError, ValueError):
        print("invalid-configuration")
        return 2
    try:
        with HttpControlClient(
            settings.control_url, settings.control_audience
        ) as control:
            success = run_operation(invocation.dispatch_id, settings, control)
    except Exception:  # noqa: BLE001 - CLI boundary sanitizes all failures.
        # Emit only stable categories; exception strings may contain private URLs.
        print("operation-failed")
        return 1
    return 0 if success else 1

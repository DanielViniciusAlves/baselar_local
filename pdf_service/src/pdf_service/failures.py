"""Stable, non-sensitive failures shared by the operation's adapters."""

from pdf_service.contracts import FailureCategory


class OperationFailure(Exception):
    def __init__(self, category: FailureCategory):
        super().__init__(category)
        self.category: FailureCategory = category

"""Upload limits shared by the presign API (M1) and the worker (M2). SPEC C-3."""

from dataclasses import dataclass, field

MB = 1024 * 1024


@dataclass(frozen=True)
class UploadLimits:
    max_bytes: int = 10 * MB
    allowed_types: frozenset[str] = field(
        default_factory=lambda: frozenset({"image/png", "image/jpeg", "application/pdf", "text/csv"})
    )
    key_prefix: str = "incoming/"


DEFAULT_LIMITS = UploadLimits()


def check_upload(key: str, size: int, content_type: str, limits: UploadLimits = DEFAULT_LIMITS) -> str | None:
    """Return None if the object is acceptable, else a short reason code.

    The presigned POST enforces these at upload time; the worker re-checks them
    because S3 notifications can be replayed or the bucket policy changed.
    """
    if not key.startswith(limits.key_prefix) or ".." in key:
        return "bad_key"
    if size <= 0:
        return "empty"
    if size > limits.max_bytes:
        return "too_large"
    if content_type not in limits.allowed_types:
        return "bad_type"
    return None

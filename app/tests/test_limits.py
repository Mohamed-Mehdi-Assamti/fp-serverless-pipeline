import pytest

from fp.limits import MB, UploadLimits, check_upload


@pytest.mark.parametrize(
    ("key", "size", "ctype", "expected"),
    [
        ("incoming/a.png", 1024, "image/png", None),
        ("incoming/a.pdf", 10 * MB, "application/pdf", None),
        ("incoming/a.pdf", 10 * MB + 1, "application/pdf", "too_large"),
        ("incoming/a.exe", 10, "application/x-msdownload", "bad_type"),
        ("incoming/empty.csv", 0, "text/csv", "empty"),
        ("other/a.png", 10, "image/png", "bad_key"),
        ("incoming/../secret", 10, "image/png", "bad_key"),
    ],
)
def test_check_upload(key, size, ctype, expected):
    assert check_upload(key, size, ctype) == expected


def test_custom_limits():
    limits = UploadLimits(max_bytes=5, allowed_types=frozenset({"text/csv"}))
    assert check_upload("incoming/x.csv", 6, "text/csv", limits) == "too_large"

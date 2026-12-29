"""Check that a file really is what its content type claims, and describe it. S3 only checks the label."""

import csv
import io
import re

from fp.limits import DEFAULT_LIMITS

# Python's own cap is 128 KB per cell, which would refuse some valid files.
csv.field_size_limit(DEFAULT_LIMITS.max_bytes)


class RejectedFile(Exception):
    """The file itself is bad, so trying again cannot help. The message is a short reason code."""


def describe(content_type: str, data: bytes) -> dict:
    """Return a few facts about the file, or raise RejectedFile if the bytes do not match content_type."""
    return DESCRIBERS[content_type](data)


def describe_png(data: bytes) -> dict:
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR" or len(data) < 24:
        raise RejectedFile("not_a_png")
    return image_size(data[16:20], data[20:24], "not_a_png")


def describe_jpeg(data: bytes) -> dict:
    """Walk the JPEG segments until the one that holds the image size."""
    position = 2 if data[:2] == b"\xff\xd8" else len(data)
    while position + 9 <= len(data) and data[position] == 0xFF:
        marker = data[position + 1]
        if marker == 0xFF:  # padding before a marker
            position += 1
        elif 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = data[position + 5 : position + 7], data[position + 7 : position + 9]
            return image_size(width, height, "not_a_jpeg")
        else:
            position += 2 + int.from_bytes(data[position + 2 : position + 4])
    raise RejectedFile("not_a_jpeg")


def image_size(width: bytes, height: bytes, reason: str) -> dict:
    size = {"width": int.from_bytes(width), "height": int.from_bytes(height)}
    if 0 in size.values():
        raise RejectedFile(reason)
    return size


def describe_pdf(data: bytes) -> dict:
    header = re.match(rb"%PDF-(\d\.\d)", data)
    if not header or b"%%EOF" not in data[-1024:]:
        raise RejectedFile("not_a_pdf")
    return {"pdf_version": header[1].decode()}


def describe_csv(data: bytes) -> dict:
    """UTF-8 text only. The column count comes from the first row."""
    try:
        text = data.decode("utf-8-sig")
        if not text or "\0" in text:  # a file with only a byte order mark decodes to nothing
            raise RejectedFile("not_a_csv")
        rows = csv.reader(io.StringIO(text, newline=""), strict=True)
        columns = len(next(rows, []))
        return {"columns": columns, "rows": sum(1 for _ in rows) + 1}
    except (UnicodeDecodeError, csv.Error) as error:
        raise RejectedFile("not_a_csv") from error


DESCRIBERS = {
    "image/png": describe_png,
    "image/jpeg": describe_jpeg,
    "application/pdf": describe_pdf,
    "text/csv": describe_csv,
}

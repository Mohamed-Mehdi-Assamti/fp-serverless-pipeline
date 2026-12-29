"""Check that a file really is what its content type claims, and describe it. S3 only checks the label."""

import csv
import io


class RejectedFile(Exception):
    """The file itself is bad, so trying again cannot help. The message is a short reason code."""


def describe(content_type: str, data: bytes) -> dict:
    """Return a few facts about the file, or raise RejectedFile if the bytes do not match content_type."""
    return DESCRIBERS[content_type](data)


def describe_png(data: bytes) -> dict:
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR" or len(data) < 24:
        raise RejectedFile("not_a_png")
    return {"width": int.from_bytes(data[16:20]), "height": int.from_bytes(data[20:24])}


def describe_jpeg(data: bytes) -> dict:
    """Walk the JPEG segments until the one that holds the image size."""
    position = 2 if data[:2] == b"\xff\xd8" else len(data)
    while position + 9 <= len(data) and data[position] == 0xFF:
        marker = data[position + 1]
        if marker == 0xFF:  # padding before a marker
            position += 1
        elif 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = data[position + 5 : position + 7], data[position + 7 : position + 9]
            return {"width": int.from_bytes(width), "height": int.from_bytes(height)}
        else:
            position += 2 + int.from_bytes(data[position + 2 : position + 4])
    raise RejectedFile("not_a_jpeg")


def describe_pdf(data: bytes) -> dict:
    if data[:5] != b"%PDF-" or b"%%EOF" not in data[-1024:]:
        raise RejectedFile("not_a_pdf")
    return {"pdf_version": data[5:8].decode("ascii", "replace")}


def describe_csv(data: bytes) -> dict:
    """UTF-8 text only. The column count comes from the first row."""
    try:
        text = data.decode("utf-8-sig")
        if "\0" in text:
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

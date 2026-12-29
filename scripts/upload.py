"""Send one file through the live pipeline and print what it found out about the file.

Usage: AWS_PROFILE=fp python scripts/upload.py photo.png
"""

import json
import mimetypes
import subprocess
import sys

from check_pipeline import call_api, wait_for


def main(path: str) -> int:
    content_type = mimetypes.guess_type(path)[0]
    status, answer = call_api("/uploads", {"content_type": content_type})
    if status != 201:
        print(f"Refused: {answer}")
        return 1

    fields = [arg for item in answer["upload"]["fields"].items() for arg in ("--form-string", "=".join(item))]
    command = ["curl", "-sS", "--fail-with-body", *fields, "-F", f"file=@{path}", answer["upload"]["url"]]
    if subprocess.run(command, check=False).returncode:  # noqa: S603
        return 1

    def result():
        status, item = call_api(f"/uploads/{answer['upload_id']}")
        return item if status == 200 else None

    print(json.dumps(wait_for("the result", result, 30), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))

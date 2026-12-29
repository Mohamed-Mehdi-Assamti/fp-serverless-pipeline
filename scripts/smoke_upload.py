"""Live check of the deployed API (SPEC AC-3, AC-4): signed callers only, S3 enforces type, size and key.

Reading a result as a signed caller is checked by check_pipeline.py: CI may not read stored data.

Usage: python scripts/smoke_upload.py https://<api-id>.execute-api.<region>.amazonaws.com
Needs AWS credentials in the environment. Uses only Python and curl, so CI installs nothing next to them.
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import uuid

TOO_BIG = 10 * 1024 * 1024 + 1


def curl(*args: str, config: str = "") -> tuple[int, str]:
    """Run curl and return (HTTP status, body). Secrets go through stdin, never the command line."""
    command = ["curl", "-sS", "--max-time", "60", "-w", "\n%{http_code}", "-K", "-", *args]
    result = subprocess.run(command, input=config, capture_output=True, text=True, check=False)  # noqa: S603
    body, _, status = result.stdout.rpartition("\n")
    if status == "000":
        print(result.stderr.strip())
    return int(status or 0), body


def ask_for_upload(api_url: str, content_type: str, signed: bool = True) -> tuple[int, str]:
    """POST /uploads, waiting out the throttle (1 request per second)."""
    time.sleep(1.5)
    config = ""
    if signed:
        region = api_url.split(".")[2]
        config = (
            f'aws-sigv4 = "aws:amz:{region}:execute-api"\n'
            f'user = "{os.environ["AWS_ACCESS_KEY_ID"]}:{os.environ["AWS_SECRET_ACCESS_KEY"]}"\n'
            f'header = "x-amz-security-token: {os.environ["AWS_SESSION_TOKEN"]}"\n'
        )
    body = json.dumps({"content_type": content_type})
    return curl("-H", "content-type: application/json", "-d", body, f"{api_url}/uploads", config=config)


def send_file(
    api_url: str, data: bytes, tamper: dict | None = None, scheme: str = "https"
) -> tuple[int, str]:
    """Get a text/csv link, upload data with the tampered fields, return (S3 status, file URL)."""
    status, answer = ask_for_upload(api_url, "text/csv")
    if status != 201:
        return status, ""
    upload = json.loads(answer)["upload"]
    fields = {**upload["fields"], **(tamper or {})}
    url = upload["url"].replace("https://", f"{scheme}://")
    form = [arg for name, value in fields.items() for arg in ("--form-string", f"{name}={value}")]
    with tempfile.NamedTemporaryFile() as file:
        file.write(data)
        file.flush()
        status, _ = curl(*form, "-F", f"file=@{file.name}", url)
    return status, url + fields["key"]


def good_upload(api_url: str) -> tuple[int, str]:
    """Brand-new IAM permissions can need a few seconds to work everywhere, so retry a 403."""
    for _ in range(10):
        status, file_url = send_file(api_url, b"a,b\n1,2\n")
        if status != 403:
            break
        time.sleep(5)
    return status, file_url


def main(api_url: str) -> int:
    good_status, file_url = good_upload(api_url)
    checks = [
        ("good file is accepted", good_status, 204),
        ("uploaded file is not public", curl(file_url)[0] if file_url else 0, 403),
        ("unsigned caller gets no link", ask_for_upload(api_url, "text/csv", signed=False)[0], 403),
        ("unsigned caller reads no result", curl(f"{api_url}/uploads/{uuid.uuid4()}")[0], 403),
        ("type outside the allowlist gets no link", ask_for_upload(api_url, "text/html")[0], 400),
        ("wrong type is rejected", send_file(api_url, b"x", {"Content-Type": "image/png"})[0], 403),
        ("other key is rejected", send_file(api_url, b"x", {"key": "outside/x.csv"})[0], 403),
        ("empty file is rejected", send_file(api_url, b"")[0], 400),
        ("file over 10 MB is rejected", send_file(api_url, b"x" * TOO_BIG)[0], 400),
        ("plain http is rejected", send_file(api_url, b"x", scheme="http")[0], 403),
    ]
    for name, got, expected in checks:
        print(f"{'PASS' if got == expected else 'FAIL'}  {name} (HTTP {got}, expected {expected})")
    return 0 if all(got == expected for _, got, expected in checks) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1].rstrip("/")))

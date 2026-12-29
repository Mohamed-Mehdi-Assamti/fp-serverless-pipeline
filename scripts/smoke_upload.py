"""Live check of SPEC AC-4: S3 accepts a good upload and rejects a wrong type or an oversized file.

Usage: python scripts/smoke_upload.py https://<api-id>.execute-api.eu-west-3.amazonaws.com
"""

import json
import sys
import time

import urllib3

TOO_BIG = 10 * 1024 * 1024 + 1
http = urllib3.PoolManager()


def ask_for_upload(api_url: str, content_type: str):
    """Call the API, waiting out the throttle (1 request per second)."""
    time.sleep(1.5)
    body = json.dumps({"content_type": content_type})
    response = http.request(
        "POST", f"{api_url}/uploads", body=body, headers={"content-type": "application/json"}
    )
    return response.status, json.loads(response.data)


def send_file(api_url: str, data: bytes, content_type: str = "text/csv") -> int:
    """Ask for a text/csv link, then upload data while claiming content_type. Return the S3 status."""
    status, answer = ask_for_upload(api_url, "text/csv")
    if status != 201:
        raise SystemExit(f"FAIL  API answered {status}: {answer}")
    fields = {**answer["upload"]["fields"], "Content-Type": content_type}
    fields["file"] = ("test.csv", data, content_type)
    return http.request("POST", answer["upload"]["url"], fields=fields).status


def good_upload(api_url: str) -> int:
    """A brand-new IAM role can need a few seconds before S3 accepts it, so retry a 403."""
    for _ in range(10):
        status = send_file(api_url, b"a,b\n1,2\n")
        if status != 403:
            break
        time.sleep(5)
    return status


def main(api_url: str) -> int:
    checks = [
        ("good file is accepted", good_upload(api_url), 204),
        ("wrong type is rejected by S3", send_file(api_url, b"x", "image/png"), 403),
        ("file over 10 MB is rejected by S3", send_file(api_url, b"x" * TOO_BIG), 400),
        ("type outside the allowlist gets no link", ask_for_upload(api_url, "text/html")[0], 400),
    ]
    for name, got, expected in checks:
        print(f"{'PASS' if got == expected else 'FAIL'}  {name} (HTTP {got}, expected {expected})")
    return 0 if all(got == expected for _, got, expected in checks) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1].rstrip("/")))

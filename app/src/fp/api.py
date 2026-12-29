"""API. POST /uploads returns a presigned S3 POST (C-3), GET /uploads/{id} returns the stored result.

SPEC sections 2 and 3 (rows 1 and 6).
"""

import base64
import json
import os
import uuid
from functools import cache

import boto3
from botocore.config import Config

from fp.limits import DEFAULT_LIMITS, UploadLimits
from fp.tracing import step

URL_LIFETIME_SECONDS = 300


def handler(event, _context):
    """Lambda entry point. API Gateway only sends these two routes here."""
    if event["routeKey"] == "GET /uploads/{id}":
        return read_upload(event["pathParameters"]["id"])
    return create_upload(event)


def create_upload(event) -> dict:
    content_type = read_content_type(event)
    if content_type not in DEFAULT_LIMITS.allowed_types:
        return respond(400, {"error": "bad_type", "allowed": sorted(DEFAULT_LIMITS.allowed_types)})

    upload_id = str(uuid.uuid4())
    with step("create upload link", upload_id):
        upload = presign_upload(upload_id, content_type)
    print(json.dumps({"event": "upload_presigned", "upload_id": upload_id, "content_type": content_type}))
    return respond(201, {"upload_id": upload_id, "expires_in": URL_LIFETIME_SECONDS, "upload": upload})


def read_upload(upload_id: str) -> dict:
    """Return the result, or 404 while the file is not processed yet. Unknown ids look the same."""
    try:
        uuid.UUID(upload_id)
    except ValueError:
        return respond(404, {"error": "not_found"})
    with step("read result", upload_id):
        item = results_table().get_item(Key={"upload_id": upload_id}, ConsistentRead=True).get("Item")
    return respond(200, item) if item else respond(404, {"error": "not_found"})


def read_content_type(event) -> str | None:
    """Return content_type from a body like {"content_type": "image/png"}, or None if the body is unusable."""
    body = event.get("body") or ""
    try:
        if event.get("isBase64Encoded"):
            body = base64.b64decode(body)
        value = json.loads(body)["content_type"]
    except (ValueError, KeyError, TypeError):
        return None
    return value if isinstance(value, str) else None


def presign_upload(upload_id: str, content_type: str, limits: UploadLimits = DEFAULT_LIMITS) -> dict:
    """Return the url and form fields for one upload. S3 itself rejects a wrong key, type or size (AC-4)."""
    return s3_client().generate_presigned_post(
        Bucket=os.environ["UPLOAD_BUCKET"],
        Key=f"{limits.key_prefix}{upload_id}",
        Fields={"Content-Type": content_type},
        Conditions=[{"Content-Type": content_type}, ["content-length-range", 1, limits.max_bytes]],
        ExpiresIn=URL_LIFETIME_SECONDS,
    )


@cache
def s3_client():
    """Regional endpoint: the global one answers new buckets with a redirect, which breaks form uploads."""
    region = os.environ["AWS_REGION"]
    return boto3.client(
        "s3",
        region_name=region,
        endpoint_url=f"https://s3.{region}.amazonaws.com",
        config=Config(signature_version="s3v4", s3={"addressing_style": "virtual"}),
    )


@cache
def results_table():
    return boto3.resource("dynamodb").Table(os.environ["RESULTS_TABLE"])


def respond(status: int, body: dict) -> dict:
    return {
        "statusCode": status,
        "headers": {"content-type": "application/json"},
        "body": json.dumps(body, default=int),  # DynamoDB returns numbers as Decimal, all of ours are whole
    }

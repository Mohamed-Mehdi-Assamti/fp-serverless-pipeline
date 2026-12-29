"""Worker (M2): takes upload jobs from SQS, checks each file, stores the result. SPEC section 3 rows 2-5.

A failed job is reported back to SQS, which retries it and moves it to the dead-letter queue after 3 tries.
Processing a job twice is safe: the same file always gives the same item.
"""

import hashlib
import json
import os
from datetime import UTC, datetime
from functools import cache
from urllib.parse import unquote_plus

import boto3

from fp.file_details import RejectedFile, describe
from fp.limits import DEFAULT_LIMITS, check_upload


def handler(event, _context):
    """Lambda entry point. Returns the ids of the messages that SQS must retry."""
    failed = []
    for message in event["Records"]:
        try:
            process_message(json.loads(message["body"]))
        except Exception as error:  # one bad job must not stop the others
            log("job_failed", message_id=message["messageId"], error=f"{type(error).__name__}: {error}")
            failed.append({"itemIdentifier": message["messageId"]})
    return {"batchItemFailures": failed}


def process_message(notification: dict) -> None:
    """Handle one S3 notification. S3 also sends a test message without records when it is set up."""
    if notification.get("Event") == "s3:TestEvent":
        return
    for record in notification["Records"]:
        process_file(record["s3"]["bucket"]["name"], unquote_plus(record["s3"]["object"]["key"]))


def process_file(bucket: str, key: str) -> None:
    """Store DONE with the file's details, or store FAILED with a reason and raise."""
    upload_id = key.removeprefix(DEFAULT_LIMITS.key_prefix)
    file = s3_client().get_object(Bucket=bucket, Key=key)
    size, content_type = file["ContentLength"], file["ContentType"]
    facts = {"content_type": content_type, "size": size}
    try:
        if reason := check_upload(key, size, content_type):
            raise RejectedFile(reason)
        data = file["Body"].read()
        details = describe(content_type, data)
    except RejectedFile as error:
        save_result(upload_id, status="FAILED", reason=str(error), **facts)
        raise
    save_result(upload_id, status="DONE", sha256=hashlib.sha256(data).hexdigest(), details=details, **facts)
    log("job_done", upload_id=upload_id, size=size)


def save_result(upload_id: str, **fields) -> None:
    item = {"upload_id": upload_id, "processed_at": datetime.now(UTC).isoformat(timespec="seconds"), **fields}
    results_table().put_item(Item=item)


def log(event: str, **fields) -> None:
    print(json.dumps({"event": event, **fields}))


@cache
def s3_client():
    return boto3.client("s3")


@cache
def results_table():
    return boto3.resource("dynamodb").Table(os.environ["RESULTS_TABLE"])

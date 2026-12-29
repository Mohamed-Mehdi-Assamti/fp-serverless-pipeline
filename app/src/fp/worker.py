"""Worker (M2): takes upload jobs from SQS, checks each file, stores the result. SPEC section 3 rows 2-5.

A failed job is reported back to SQS, which retries it and moves it to the dead-letter queue after 3 tries.
Processing a job twice or out of order is safe: an older upload never replaces the result of a newer one.
"""

import hashlib
import json
import os
from contextlib import closing
from datetime import UTC, datetime
from functools import cache
from urllib.parse import unquote_plus

import boto3

from fp.file_details import RejectedFile, describe
from fp.limits import DEFAULT_LIMITS, check_upload
from fp.tracing import step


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
    """Handle one S3 notification. S3 also sends a test message without records when it is set up.

    One failed file fails the whole message, but only after the others are done. Repeating those is safe.
    """
    if notification.get("Event") == "s3:TestEvent":
        return
    failures = []
    for record in notification["Records"]:
        bucket, key = record["s3"]["bucket"]["name"], unquote_plus(record["s3"]["object"]["key"])
        try:
            process_file(bucket, key, uploaded_at=record["eventTime"])
        except Exception as error:
            failures.append(error)
    if failures:
        raise failures[0]


def process_file(bucket: str, key: str, uploaded_at: str) -> None:
    """Store DONE with the file's details, or store FAILED with a reason and raise."""
    upload_id = key.removeprefix(DEFAULT_LIMITS.key_prefix)
    with step("open file", upload_id):
        file = s3_client().get_object(Bucket=bucket, Key=key)
    size, content_type = file["ContentLength"], file["ContentType"]
    facts = {"content_type": content_type, "size": size, "uploaded_at": uploaded_at}
    try:
        with step("check file", upload_id):
            with closing(file["Body"]) as body:
                if reason := check_upload(key, size, content_type):
                    raise RejectedFile(reason)
                data = body.read()
            details = describe(content_type, data)
    except RejectedFile as error:
        save_result(upload_id, status="FAILED", reason=str(error), **facts)
        raise
    save_result(upload_id, status="DONE", sha256=hashlib.sha256(data).hexdigest(), details=details, **facts)
    log("job_done", upload_id=upload_id, size=size)


def save_result(upload_id: str, uploaded_at: str, **fields) -> None:
    """Save the item, unless it already describes a newer upload to the same key."""
    now = datetime.now(UTC).isoformat(timespec="seconds")
    table = results_table()
    with step("save result", upload_id):  # around the try: keeping a newer result is no error
        try:
            table.put_item(
                Item={"upload_id": upload_id, "uploaded_at": uploaded_at, "processed_at": now, **fields},
                ConditionExpression="attribute_not_exists(upload_id) OR uploaded_at <= :uploaded_at",
                ExpressionAttributeValues={":uploaded_at": uploaded_at},
            )
        except table.meta.client.exceptions.ConditionalCheckFailedException:
            log("newer_result_kept", upload_id=upload_id)


def log(event: str, **fields) -> None:
    print(json.dumps({"event": event, **fields}))


@cache
def s3_client():
    return boto3.client("s3")


@cache
def results_table():
    return boto3.resource("dynamodb").Table(os.environ["RESULTS_TABLE"])

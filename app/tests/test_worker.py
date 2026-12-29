import hashlib
import json
from urllib.parse import quote_plus

import boto3
import pytest
from moto import mock_aws

from fp import worker
from fp.limits import MB

BUCKET = "fp-uploads-111111111111-dev"
TABLE = "fp-results-dev"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0\0\0\rIHDR" + (640).to_bytes(4) + (480).to_bytes(4) + b"\x08\x02\0\0\0"
JPEG = b"\xff\xd8\xff\xe0\0\x04ab\xff\xc0\0\x11\x08" + (480).to_bytes(2) + (640).to_bytes(2) + b"\x03"
PDF = b"%PDF-1.7\nbody\n%%EOF\n"
CSV = b'name,note\nA,"two\nlines"\nB,x\n'


@pytest.fixture(autouse=True)
def aws(monkeypatch):
    monkeypatch.setenv("RESULTS_TABLE", TABLE)
    monkeypatch.setenv("AWS_DEFAULT_REGION", "eu-west-3")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "fake")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "fake")
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    worker.s3_client.cache_clear()
    worker.results_table.cache_clear()
    with mock_aws():
        boto3.client("s3").create_bucket(
            Bucket=BUCKET, CreateBucketConfiguration={"LocationConstraint": "eu-west-3"}
        )
        boto3.client("dynamodb").create_table(
            TableName=TABLE,
            BillingMode="PAY_PER_REQUEST",
            KeySchema=[{"AttributeName": "upload_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "upload_id", "AttributeType": "S"}],
        )
        yield


def upload(name: str, data: bytes, content_type: str) -> None:
    boto3.client("s3").put_object(Bucket=BUCKET, Key=f"incoming/{name}", Body=data, ContentType=content_type)


def message(name: str, message_id: str = "m1") -> dict:
    key = quote_plus(f"incoming/{name}", safe="/")
    body = {"Records": [{"s3": {"bucket": {"name": BUCKET}, "object": {"key": key}}}]}
    return {"messageId": message_id, "body": json.dumps(body)}


def run(*messages) -> list[str]:
    """Run the worker and return the ids of the messages it wants retried."""
    answer = worker.handler({"Records": list(messages)}, None)
    return [failure["itemIdentifier"] for failure in answer["batchItemFailures"]]


def result(name: str) -> dict | None:
    return worker.results_table().get_item(Key={"upload_id": name}).get("Item")


@pytest.mark.parametrize(
    ("content_type", "data", "details"),
    [
        ("image/png", PNG, {"width": 640, "height": 480}),
        ("image/jpeg", JPEG, {"width": 640, "height": 480}),
        ("application/pdf", PDF, {"pdf_version": "1.7"}),
        ("text/csv", CSV, {"columns": 2, "rows": 3}),
        ("text/csv", b"\xef\xbb\xbfa;b\n", {"columns": 1, "rows": 1}),
    ],
)
def test_good_file_is_done(content_type, data, details):
    upload("good", data, content_type)
    assert run(message("good")) == []
    item = result("good")
    assert item["status"] == "DONE"
    assert item["details"] == details
    assert item["size"] == len(data)
    assert item["sha256"] == hashlib.sha256(data).hexdigest()


@pytest.mark.parametrize(
    ("content_type", "data", "reason"),
    [
        ("image/png", b"<html>not a picture</html>", "not_a_png"),
        ("image/png", PNG[:18], "not_a_png"),
        ("image/jpeg", PNG, "not_a_jpeg"),
        ("image/jpeg", b"\xff\xd8", "not_a_jpeg"),
        ("image/jpeg", b"\xff\xd8" + b"\xff" * 50, "not_a_jpeg"),
        ("application/pdf", b"%PDF-1.7 cut off", "not_a_pdf"),
        ("text/csv", b"\xff\xfe\x00", "not_a_csv"),
        ("text/csv", b"a,b\0", "not_a_csv"),
        ("text/csv", b'a,"never closed', "not_a_csv"),
        ("text/html", b"<html>", "bad_type"),
        ("text/csv", b"", "empty"),
        ("text/csv", b"a" * (10 * MB + 1), "too_large"),
    ],
)
def test_bad_file_is_failed_and_retried(content_type, data, reason):
    upload("bad", data, content_type)
    assert run(message("bad")) == ["m1"]
    item = result("bad")
    assert (item["status"], item["reason"]) == ("FAILED", reason)
    assert "sha256" not in item


def test_only_the_bad_message_of_a_batch_is_retried():
    upload("good", CSV, "text/csv")
    upload("bad", b"x", "image/png")
    assert run(message("bad", "m1"), message("good", "m2")) == ["m1"]
    assert result("good")["status"] == "DONE"


def test_missing_file_is_retried_without_a_result():
    assert run(message("gone")) == ["m1"]
    assert result("gone") is None


def test_unreadable_message_is_retried():
    assert run({"messageId": "m1", "body": "not json"}) == ["m1"]
    assert run({"messageId": "m2", "body": "{}"}) == ["m2"]


def test_s3_test_message_is_ignored():
    assert run({"messageId": "m1", "body": json.dumps({"Event": "s3:TestEvent", "Bucket": BUCKET})}) == []


def test_key_is_decoded():
    upload("my file+é.csv", CSV, "text/csv")
    assert run(message("my file+é.csv")) == []
    assert result("my file+é.csv")["status"] == "DONE"


def test_second_delivery_and_a_later_success_overwrite():
    upload("again", b"x", "image/png")
    run(message("again"))
    upload("again", PNG, "image/png")
    assert run(message("again")) == run(message("again")) == []
    assert result("again")["status"] == "DONE"
    assert "reason" not in result("again")

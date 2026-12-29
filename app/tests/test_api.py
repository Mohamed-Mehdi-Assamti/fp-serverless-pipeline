import base64
import json
import uuid

import boto3
import pytest
from moto import mock_aws

from fp import api
from fp.limits import MB


@pytest.fixture(autouse=True)
def lambda_env(monkeypatch):
    env = {
        "UPLOAD_BUCKET": "fp-uploads-111111111111-dev",
        "RESULTS_TABLE": "fp-results-dev",
        "AWS_REGION": "eu-west-3",
        "AWS_DEFAULT_REGION": "eu-west-3",
        "AWS_ACCESS_KEY_ID": "fake",
        "AWS_SECRET_ACCESS_KEY": "fake",
        "AWS_SESSION_TOKEN": "fake-token",
    }
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    api.s3_client.cache_clear()
    api.results_table.cache_clear()


def call(body, **extra):
    response = api.handler({"routeKey": "POST /uploads", "body": body, **extra}, None)
    return response["statusCode"], json.loads(response["body"])


@pytest.mark.parametrize("content_type", ["image/png", "image/jpeg", "application/pdf", "text/csv"])
def test_returns_a_presigned_post_with_the_spec_limits(content_type):
    status, body = call(json.dumps({"content_type": content_type}))
    fields = body["upload"]["fields"]
    policy = json.loads(base64.b64decode(fields["policy"]))["conditions"]

    assert status == 201
    assert body["expires_in"] == 300
    assert body["upload"]["url"] == "https://fp-uploads-111111111111-dev.s3.eu-west-3.amazonaws.com/"
    assert fields["key"] == f"incoming/{body['upload_id']}"
    assert ["content-length-range", 1, 10 * MB] in policy
    assert {"Content-Type": content_type} in policy
    assert {"key": fields["key"]} in policy
    assert {"bucket": "fp-uploads-111111111111-dev"} in policy


def test_every_upload_gets_its_own_key():
    _, first = call('{"content_type": "text/csv"}')
    _, second = call('{"content_type": "text/csv"}')
    assert first["upload"]["fields"]["key"] != second["upload"]["fields"]["key"]


def test_accepts_a_base64_body():
    status, _ = call(base64.b64encode(b'{"content_type": "text/csv"}').decode(), isBase64Encoded=True)
    assert status == 201


@pytest.mark.parametrize(
    "body",
    [
        None,
        "",
        "not json",
        "[]",
        "{}",
        '"image/png"',
        '{"content_type": null}',
        '{"content_type": ["image/png"]}',
        '{"content_type": "application/x-msdownload"}',
    ],
)
def test_rejects_anything_else(body):
    status, answer = call(body)
    assert status == 400
    assert answer["error"] == "bad_type"


def test_rejects_broken_base64():
    status, _ = call("a", isBase64Encoded=True)
    assert status == 400


def read(upload_id):
    response = api.handler({"routeKey": "GET /uploads/{id}", "pathParameters": {"id": upload_id}}, None)
    return response["statusCode"], json.loads(response["body"])


@mock_aws
def test_reads_a_stored_result():
    boto3.client("dynamodb").create_table(
        TableName="fp-results-dev",
        BillingMode="PAY_PER_REQUEST",
        KeySchema=[{"AttributeName": "upload_id", "KeyType": "HASH"}],
        AttributeDefinitions=[{"AttributeName": "upload_id", "AttributeType": "S"}],
    )
    item = {
        "upload_id": str(uuid.uuid4()),
        "status": "DONE",
        "size": 20,
        "details": {"columns": 2, "rows": 3},
    }
    api.results_table().put_item(Item=item)

    assert read(item["upload_id"]) == (200, item)
    assert read(str(uuid.uuid4())) == (404, {"error": "not_found"})


@pytest.mark.parametrize("upload_id", ["", "x", "../secret", "a" * 3000])
def test_an_id_that_we_never_gave_out_is_not_looked_up(upload_id):
    assert read(upload_id) == (404, {"error": "not_found"})

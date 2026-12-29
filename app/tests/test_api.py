import base64
import json

import pytest

from fp import api
from fp.limits import MB


@pytest.fixture(autouse=True)
def lambda_env(monkeypatch):
    env = {
        "UPLOAD_BUCKET": "fp-uploads-111111111111-dev",
        "AWS_REGION": "eu-west-3",
        "AWS_ACCESS_KEY_ID": "fake",
        "AWS_SECRET_ACCESS_KEY": "fake",
        "AWS_SESSION_TOKEN": "fake-token",
    }
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    api.s3_client.cache_clear()


def call(body, **extra):
    response = api.handler({"body": body, **extra}, None)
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

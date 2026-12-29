"""Live check of the whole pipeline in dev (SPEC AC-5, AC-6, AC-7), following docs/runbooks/dlq.md.

A good file gets a DONE result that the API returns, and its steps show up in X-Ray. A disguised file gets
FAILED, lands in the dead-letter queue and raises the alarm (this sends a real alarm mail). Then the file is
fixed and the job is sent again.

Usage: AWS_PROFILE=fp python scripts/check_pipeline.py
Run it from the owner's laptop: it reads results and queues, which CI may not do. Takes 5 to 15 minutes.
"""

import json
import sys
import time
import urllib.error
import urllib.request
import uuid

import boto3
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest

ENV = "dev"
ALARM = f"fp-jobs-dlq-not-empty-{ENV}"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0\0\0\rIHDR" + (640).to_bytes(4) + (480).to_bytes(4) + b"\x08\x02\0\0\0"

session = boto3.Session()
s3, sqs = session.client("s3"), session.client("sqs")
table = session.resource("dynamodb").Table(f"fp-results-{ENV}")


def main() -> int:
    account = session.client("sts").get_caller_identity()["Account"]
    bucket = f"fp-uploads-{account}-{ENV}"
    dead_letters = sqs.get_queue_url(QueueName=f"fp-jobs-dlq-{ENV}")["QueueUrl"]
    check("the dead-letter queue is empty (if not: docs/runbooks/dlq.md)", messages_in(dead_letters) == 0)
    check("the alarm is quiet", alarm_state() != "ALARM")
    check("the alarm mail address is confirmed", mail_confirmed(account))

    good = upload(bucket, str(uuid.uuid4()), b"name,amount\nA,1\nB,2\n", "text/csv")
    item = wait_for("AC-5 good file is DONE", lambda: result_with(good, "DONE"), 30)
    status, answer = call_api(f"/uploads/{good}")
    check("API returns the result", status == 200 and answer["sha256"] == item["sha256"])
    check(
        "API answers 404 for an unknown id",
        call_api(f"/uploads/{uuid.uuid4()}") == (404, {"error": "not_found"}),
    )

    # Only our own steps carry the upload id, so a match proves that this function sent them.
    wait_for("X-Ray shows the steps of the worker", lambda: traces_of(good, "worker"), 120)
    wait_for(
        "X-Ray shows the steps of the API",
        lambda: call_api(f"/uploads/{good}") and traces_of(good, "api"),
        120,
    )

    bad = upload(bucket, str(uuid.uuid4()), b"this is not a picture", "image/png")
    failed = wait_for("disguised file is FAILED", lambda: result_with(bad, "FAILED"), 30)
    wait_for("AC-6 it reached the dead-letter queue", lambda: messages_in(dead_letters) == 1, 300)
    wait_for("AC-6 it raised the alarm", lambda: alarm_state() == "ALARM", 900)

    # The new upload alone already gives DONE. Delete that result, so only the old job can bring it back.
    upload(bucket, bad, PNG, "image/png")
    wait_for("fixed file is DONE", lambda: result_with(bad, "DONE"), 30)
    table.delete_item(Key={"upload_id": bad})
    queue_arn = sqs.get_queue_attributes(QueueUrl=dead_letters, AttributeNames=["QueueArn"])
    sqs.start_message_move_task(SourceArn=queue_arn["Attributes"]["QueueArn"])
    item = wait_for("AC-7 the old job ran again and is DONE", lambda: result_with(bad, "DONE"), 120)
    check("it really was the old job", item["uploaded_at"] == failed["uploaded_at"])
    wait_for("alarm is quiet again", lambda: alarm_state() == "OK", 900)
    return 0


def upload(bucket: str, upload_id: str, data: bytes, content_type: str) -> str:
    s3.put_object(Bucket=bucket, Key=f"incoming/{upload_id}", Body=data, ContentType=content_type)
    return upload_id


def result_with(upload_id: str, status: str) -> dict | None:
    item = table.get_item(Key={"upload_id": upload_id}, ConsistentRead=True).get("Item")
    return item if item and item["status"] == status else None


def messages_in(queue_url: str) -> int:
    """Count all messages, also those that someone is looking at right now."""
    names = ["ApproximateNumberOfMessages", "ApproximateNumberOfMessagesNotVisible"]
    answer = sqs.get_queue_attributes(QueueUrl=queue_url, AttributeNames=names)
    return sum(int(count) for count in answer["Attributes"].values())


def mail_confirmed(account: str) -> bool:
    topic = f"arn:aws:sns:{session.region_name}:{account}:fp-alerts"
    subscriptions = session.client("sns").list_subscriptions_by_topic(TopicArn=topic)["Subscriptions"]
    return any(subscription["SubscriptionArn"].startswith(topic) for subscription in subscriptions)


def traces_of(upload_id: str, function: str) -> list:
    now = time.time()
    answer = session.client("xray").get_trace_summaries(
        StartTime=now - 600,
        EndTime=now,
        FilterExpression=f'service("fp-{function}-{ENV}") AND annotation.upload_id = "{upload_id}"',
    )
    return answer["TraceSummaries"]


def alarm_state() -> str:
    alarms = session.client("cloudwatch").describe_alarms(AlarmNames=[ALARM])["MetricAlarms"]
    return alarms[0]["StateValue"]


def call_api(path: str, body: dict | None = None) -> tuple[int, dict]:
    """GET the path, or POST the body to it, signed with the caller's AWS credentials."""
    apis = session.client("apigatewayv2").get_apis()["Items"]
    base_url = next(api["ApiEndpoint"] for api in apis if api["Name"] == f"fp-api-{ENV}")
    data = json.dumps(body).encode() if body else None
    headers = {"Content-Type": "application/json"}
    request = AWSRequest("POST" if data else "GET", f"{base_url}{path}", headers, data)
    SigV4Auth(session.get_credentials(), "execute-api", session.region_name).add_auth(request)
    try:
        with urllib.request.urlopen(  # noqa: S310  the address comes from our own AWS account
            urllib.request.Request(request.url, data=data, headers=dict(request.headers)),  # noqa: S310
            timeout=30,
        ) as answer:
            return answer.status, json.load(answer)
    except urllib.error.HTTPError as error:
        return error.code, json.load(error)


def wait_for(name: str, find, seconds: int):
    """Call find() every 2 seconds until it returns something, and return that."""
    start = time.monotonic()
    print(f"      waiting: {name} (up to {seconds}s)", flush=True)
    while not (answer := find()) and time.monotonic() - start < seconds:
        time.sleep(2)
    check(f"{name} after {round(time.monotonic() - start)}s", answer)
    return answer


def check(name: str, ok) -> None:
    """Print the outcome and stop at the first failure: every later step builds on this one."""
    print(f"{'PASS' if ok else 'FAIL'}  {name}", flush=True)
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    sys.exit(main())

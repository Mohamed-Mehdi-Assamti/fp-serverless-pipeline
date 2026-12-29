"""Live check of SPEC AC-5 and AC-6 in dev: a good file gets a DONE result within 30 seconds,
a disguised file gets a FAILED result and lands in the dead-letter queue.

Usage: python scripts/check_pipeline.py
Run it from the owner's laptop: it reads results and queues, which CI may not do. Takes about 3 minutes.
"""

import sys
import time
import uuid

import boto3

ENV = "dev"


def wait_for(find, seconds: int):
    """Call find() every 2 seconds until it returns something. Return (answer or None, seconds waited)."""
    start = time.monotonic()
    while not (answer := find()) and time.monotonic() - start < seconds:
        time.sleep(2)
    return answer, round(time.monotonic() - start)


def main() -> int:
    account = boto3.client("sts").get_caller_identity()["Account"]
    s3, sqs = boto3.client("s3"), boto3.client("sqs")
    table = boto3.resource("dynamodb").Table(f"fp-results-{ENV}")
    dead_letters = sqs.get_queue_url(QueueName=f"fp-jobs-dlq-{ENV}")["QueueUrl"]

    def upload(data: bytes, content_type: str) -> str:
        upload_id = str(uuid.uuid4())
        key = f"incoming/{upload_id}"
        s3.put_object(Bucket=f"fp-uploads-{account}-{ENV}", Key=key, Body=data, ContentType=content_type)
        return upload_id

    def find_result(upload_id: str) -> dict | None:
        return table.get_item(Key={"upload_id": upload_id}).get("Item")

    def take_dead_letter(upload_id: str) -> bool:
        """Find our own test message and delete it. Other messages stay in the queue."""
        answer = sqs.receive_message(QueueUrl=dead_letters, MaxNumberOfMessages=10, VisibilityTimeout=5)
        for message in answer.get("Messages", []):
            if upload_id in message["Body"]:
                sqs.delete_message(QueueUrl=dead_letters, ReceiptHandle=message["ReceiptHandle"])
                return True
        return False

    good = upload(b"name,amount\nA,1\nB,2\n", "text/csv")
    item, seconds = wait_for(lambda: find_result(good), 30)
    good_ok = bool(item) and item["status"] == "DONE"
    print(f"{'PASS' if good_ok else 'FAIL'}  AC-5 good file is DONE after {seconds}s: {item}")

    bad = upload(b"this is not a picture", "image/png")
    item, seconds = wait_for(lambda: find_result(bad), 30)
    bad_ok = bool(item) and item["status"] == "FAILED" and item["reason"] == "not_a_png"
    print(f"{'PASS' if bad_ok else 'FAIL'}  disguised file is FAILED after {seconds}s: {item}")

    print("Waiting for 3 tries, up to 5 minutes...")
    found, seconds = wait_for(lambda: take_dead_letter(bad), 300)
    print(
        f"{'PASS' if found else 'FAIL'}  AC-6 disguised file reached the dead-letter queue after {seconds}s"
    )
    return 0 if good_ok and bad_ok and found else 1


if __name__ == "__main__":
    sys.exit(main())

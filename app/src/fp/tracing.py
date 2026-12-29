"""Time the steps of a request in AWS X-Ray, labelled with the upload id (ADR 0005).

Find everything about one file in X-Ray with the filter: annotation.upload_id = "<upload id>"
"""

import json
import os
import secrets
import socket
import time
from contextlib import contextmanager, suppress


@contextmanager
def step(name: str, upload_id: str):
    """Measure the code inside "with step(...)" and send it to X-Ray. An error marks it as failed."""
    start, failed = time.time(), True
    try:
        yield
        failed = False
    finally:
        send({"name": name, "start_time": start, "fault": failed, "annotations": {"upload_id": upload_id}})


def send(details: dict) -> None:
    """Hand one step to the X-Ray daemon that Lambda runs next to our code. Never fails."""
    header = os.environ.get("_X_AMZN_TRACE_ID", "")  # Root=1-...;Parent=...;Sampled=1
    trace = dict(part.split("=", 1) for part in header.split(";") if "=" in part)
    if trace.get("Sampled") != "1":
        return
    with suppress(OSError, KeyError, ValueError), socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        host, port = os.environ["AWS_XRAY_DAEMON_ADDRESS"].split(":")
        segment = {
            "type": "subsegment",
            "id": secrets.token_hex(8),
            "trace_id": trace["Root"],
            "parent_id": trace["Parent"],
            "end_time": time.time(),
            **details,
        }
        message = '{"format": "json", "version": 1}\n' + json.dumps(segment)
        sender.sendto(message.encode(), (host, int(port)))

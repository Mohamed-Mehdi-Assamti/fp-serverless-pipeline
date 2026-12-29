import json
import socket

import pytest

from fp.tracing import step

TRACE = "Root=1-581cf771-a006649127e371903a2de979;Parent=70de5b6f19ff9a0b;Sampled={};Lineage=1:abc:0"


@pytest.fixture
def daemon(monkeypatch):
    """A local stand-in for the X-Ray program that Lambda runs."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as receiver:
        receiver.bind(("127.0.0.1", 0))
        receiver.settimeout(0.2)
        monkeypatch.setenv("AWS_XRAY_DAEMON_ADDRESS", f"127.0.0.1:{receiver.getsockname()[1]}")
        monkeypatch.setenv("_X_AMZN_TRACE_ID", TRACE.format(1))
        yield receiver


def test_sends_a_labelled_step(daemon):
    with step("check file", upload_id="abc"):
        pass
    header, segment = daemon.recv(65535).decode().split("\n")
    segment = json.loads(segment)
    assert json.loads(header) == {"format": "json", "version": 1}
    assert segment["trace_id"] == "1-581cf771-a006649127e371903a2de979"
    assert segment["parent_id"] == "70de5b6f19ff9a0b"
    assert (segment["type"], segment["name"], segment["fault"]) == ("subsegment", "check file", False)
    assert segment["annotations"] == {"upload_id": "abc"}
    assert len(segment["id"]) == 16
    assert segment["start_time"] <= segment["end_time"]


def test_a_failed_step_is_marked_and_the_error_goes_on(daemon):
    with pytest.raises(ValueError), step("check file", upload_id="abc"):
        raise ValueError
    assert json.loads(daemon.recv(65535).decode().split("\n")[1])["fault"] is True


@pytest.mark.parametrize("header", ["", TRACE.format(0), "Root=1-2-3", "Root=1-2-3;Sampled=1"])
def test_sends_nothing_when_the_request_is_not_traced(daemon, monkeypatch, header):
    monkeypatch.setenv("_X_AMZN_TRACE_ID", header)
    with step("check file", upload_id="abc"):
        pass
    with pytest.raises(TimeoutError):
        daemon.recv(65535)


@pytest.mark.parametrize(
    "address", [None, "", "no-port", "127.0.0.1:x", "127.0.0.1:70000", "not a host:2000"]
)
def test_a_broken_trace_never_breaks_the_job(daemon, monkeypatch, address):
    if address is None:
        monkeypatch.delenv("AWS_XRAY_DAEMON_ADDRESS")
    else:
        monkeypatch.setenv("AWS_XRAY_DAEMON_ADDRESS", address)
    with step("check file", upload_id="abc"):
        done = True
    assert done

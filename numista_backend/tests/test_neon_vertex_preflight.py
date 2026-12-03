"""Stubbed tests for the deploy-time Neon Vertex preflight. No live probe."""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from _scripts import neon_vertex_preflight as preflight


class _StubModels:
    def __init__(self, exc=None):
        self.exc = exc
        self.calls = []

    def generate_content(self, **kwargs):
        self.calls.append(kwargs)
        if self.exc is not None:
            raise self.exc
        return {"text": "ok"}


class _StubClient:
    def __init__(self, exc=None):
        self.models = _StubModels(exc)


def test_probe_pass_prints_yes_and_does_not_print_body(capsys):
    client = _StubClient()
    code = preflight.probe(client, location="global")
    assert code == 0
    out = capsys.readouterr().out
    assert "status=200 ok=yes" in out
    assert "ok" not in out.replace("ok=yes", "")
    assert client.models.calls[0]["model"] == "gemini-4-neon"
    thinking = client.models.calls[0]["config"].thinking_config
    assert str(thinking.thinking_level).lower().endswith("low")


def test_probe_failure_prints_status_only(capsys):
    err = RuntimeError("secret-body-should-not-print")
    err.status_code = 403
    client = _StubClient(err)
    code = preflight.probe(client, location="global")
    assert code == 1
    out = capsys.readouterr().out
    assert "status=403 ok=no" in out
    assert "secret-body" not in out


def test_probe_refuses_us_central1():
    client = _StubClient()
    with pytest.raises(ValueError, match="us-central1"):
        preflight.probe(client, location="us-central1")
    assert client.models.calls == []

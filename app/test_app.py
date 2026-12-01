"""Tests run a real server on a free port and talk to it over HTTP."""

import json
import os
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest
from cryptography.fernet import Fernet

import app as tenant_app


@pytest.fixture()
def server(tmp_path, monkeypatch):
    key_file = tmp_path / "key"
    key_file.write_bytes(Fernet.generate_key())
    monkeypatch.setattr(tenant_app, "KEY_FILE", str(key_file))
    monkeypatch.setattr(tenant_app, "TENANT_ID", "acme")
    monkeypatch.setattr(tenant_app, "STORE", tenant_app.Store(3))
    monkeypatch.setattr(tenant_app, "METRICS", tenant_app.Metrics())
    srv = ThreadingHTTPServer(("127.0.0.1", 0), tenant_app.Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{srv.server_port}", key_file
    srv.shutdown()


def call(url, method="GET", body=None, tenant="acme"):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    if tenant:
        req.add_header("X-Tenant-ID", tenant)
    if data:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def test_store_and_read_back(server):
    base, _ = server
    assert call(base + "/events", "POST", {"type": "task.done", "user": 7})[0] == 201
    code, body = call(base + "/events")
    assert code == 200
    assert json.loads(body)["events"] == [{"type": "task.done", "user": 7}]


def test_events_are_encrypted_at_rest(server):
    base, _ = server
    call(base + "/events", "POST", {"type": "secret-value"})
    stored = tenant_app.STORE.all()[0]
    assert b"secret-value" not in stored


def test_other_tenant_is_denied_and_counted(server):
    base, _ = server
    assert call(base + "/events", tenant="globex")[0] == 403
    assert call(base + "/events", tenant=None)[0] == 403
    _, metrics = call(base + "/metrics")
    assert 'reflow_cross_tenant_denied_total{tenant="acme"} 2' in metrics


def test_revoked_key_makes_tenant_unready(server):
    base, key_file = server
    assert call(base + "/readyz")[0] == 200
    key_file.write_text("revoked")
    assert call(base + "/readyz")[0] == 503
    assert call(base + "/events", "POST", {"type": "x"})[0] == 503
    _, metrics = call(base + "/metrics")
    assert 'reflow_tenant_key_loaded{tenant="acme"} 0' in metrics


def test_rotated_key_never_returns_garbage(server):
    base, key_file = server
    call(base + "/events", "POST", {"type": "x"})
    key_file.write_bytes(Fernet.generate_key())
    assert call(base + "/events")[0] == 500


def test_event_limit_protects_memory(server):
    base, _ = server
    for _ in range(3):
        assert call(base + "/events", "POST", {"type": "x"})[0] == 201
    assert call(base + "/events", "POST", {"type": "x"})[0] == 429


def test_rejects_bad_input(server):
    base, _ = server
    assert call(base + "/events", "POST", {"no_type": 1})[0] == 422
    assert call(base + "/nope")[0] == 404

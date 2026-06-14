"""Smoke tests for minimal Hermes Voice bridge server."""

from fastapi.testclient import TestClient

from pipecat_bots.voice_bridge_server import app


def test_health_endpoint():
    client = TestClient(app)
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json().get("service") == "hermes-voice-bridge"

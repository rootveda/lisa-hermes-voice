"""Tests for mobile_voice_ws helpers."""

from pipecat_bots.mobile_voice_ws import build_mobile_voice_body


def test_build_mobile_voice_body_workspace_bridge():
    body = build_mobile_voice_body(
        {
            "type": "client-ready",
            "workspace_bridge": True,
            "workspace_session_key": "main",
            "workspace_friendly_id": "main",
            "messages": [{"role": "system", "content": "x"}],
            "asr_target_lang": "en-US",
        }
    )
    assert body["workspace_bridge"] is True
    assert body["workspace_session_key"] == "main"
    assert body["asr_target_lang"] == "en-US"
    assert body["client_ready_messages"][0]["role"] == "system"

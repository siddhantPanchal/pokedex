"""Tests for WS /ws/live Gemini Live bidirectional relay."""

from __future__ import annotations

import asyncio
import base64
from contextlib import asynccontextmanager
from types import SimpleNamespace
from typing import Any, AsyncIterator

from fastapi.testclient import TestClient
from google.genai import types

from app.main import create_app


class FakeLiveSession:
    """Async mock mirroring google.genai.live.AsyncSession."""

    def __init__(self, turns: list[list[types.LiveServerMessage]]) -> None:
        self._turns = list(turns)
        self.realtime_inputs: list[dict[str, Any]] = []
        self.client_contents: list[dict[str, Any]] = []
        self.tool_responses: list[Any] = []
        self.closed = False

    async def send_realtime_input(self, **kwargs: Any) -> None:
        self.realtime_inputs.append(kwargs)

    async def send_client_content(self, **kwargs: Any) -> None:
        self.client_contents.append(kwargs)

    async def send_tool_response(self, *, function_responses: Any) -> None:
        self.tool_responses.append(function_responses)

    async def receive(self) -> AsyncIterator[types.LiveServerMessage]:
        if not self._turns:
            # Idle until cancelled by WebSocket disconnect
            while not self.closed:
                await asyncio.sleep(0.05)
            return
        turn_messages = self._turns.pop(0)
        for msg in turn_messages:
            yield msg
            await asyncio.sleep(0)


class FakeLiveConnector:
    def __init__(self, session: FakeLiveSession) -> None:
        self.session = session
        self.connect_calls: list[dict[str, Any]] = []

    @asynccontextmanager
    async def connect(self, *, model: str, config: Any) -> AsyncIterator[FakeLiveSession]:
        self.connect_calls.append({"model": model, "config": config})
        try:
            yield self.session
        finally:
            self.session.closed = True


def _make_fake_client(turns: list[list[types.LiveServerMessage]]) -> tuple[Any, FakeLiveConnector, FakeLiveSession]:
    session = FakeLiveSession(turns)
    connector = FakeLiveConnector(session)
    client = SimpleNamespace(aio=SimpleNamespace(live=connector))
    return client, connector, session


def test_live_ws_passes_v1beta_http_options(monkeypatch: Any) -> None:
    captured: list[dict[str, Any]] = []
    fake_client, connector, _ = _make_fake_client([
        [
            types.LiveServerMessage(setup_complete=types.LiveServerSetupComplete()),
            types.LiveServerMessage(
                server_content=types.LiveServerContent(turn_complete=True)
            ),
        ]
    ])

    def fake_create_client(*, api_key: str | None = None, http_options: dict[str, Any] | None = None) -> Any:
        captured.append({"api_key": api_key, "http_options": http_options})
        return fake_client

    monkeypatch.setattr("app.live_ws.create_genai_client", fake_create_client)

    app = create_app()
    client = TestClient(app)

    with client.websocket_connect("/ws/live") as ws:
        assert ws.receive_json() == {"type": "setup_complete"}
        assert ws.receive_json() == {"type": "turn_complete"}

    assert captured == [{"api_key": None, "http_options": {"api_version": "v1beta"}}]
    assert len(connector.connect_calls) == 1
    assert connector.connect_calls[0]["model"] == "gemini-2.5-flash-native-audio-preview-12-2025"
    cfg = connector.connect_calls[0]["config"]
    assert isinstance(cfg, types.LiveConnectConfig)
    assert "No data in Kanto Registry #001-#151" in cfg.system_instruction
    assert len(cfg.tools[0].function_declarations) == 4


def test_live_ws_bidirectional_relay_and_tools() -> None:
    pcm_out = b"\x01\x02\x03\x04"
    turns = [
        # Turn 1: setup + tool calls + audio + transcript + turn_complete
        [
            types.LiveServerMessage(setup_complete=types.LiveServerSetupComplete()),
            types.LiveServerMessage(
                tool_call=types.LiveServerToolCall(
                    function_calls=[
                        types.FunctionCall(
                            id="fc-1",
                            name="lookup_kanto_pokemon",
                            args={"query": "Pikachu"},
                        ),
                        types.FunctionCall(
                            id="fc-2",
                            name="register_pokemon_state",
                            args={"pokemon_id": 25, "state": "caught"},
                        ),
                        types.FunctionCall(
                            id="fc-3",
                            name="play_pokemon_cry",
                            args={"pokemon_id": 25},
                        ),
                    ]
                )
            ),
            types.LiveServerMessage(
                server_content=types.LiveServerContent(
                    model_turn=types.Content(
                        role="model",
                        parts=[
                            types.Part(
                                inline_data=types.Blob(
                                    data=pcm_out,
                                    mime_type="audio/pcm;rate=24000",
                                )
                            )
                        ],
                    ),
                    output_transcription=types.Transcription(
                        text="Pikachu, the Mouse Pokemon.",
                        finished=True,
                    ),
                    turn_complete=True,
                )
            ),
        ],
        # Turn 2: verifies receive() continues across multiple turns + interrupted handling
        [
            types.LiveServerMessage(
                server_content=types.LiveServerContent(interrupted=True)
            ),
        ],
    ]

    fake_client, _, session = _make_fake_client(turns)
    app = create_app()
    app.state.genai_client = fake_client
    client = TestClient(app)

    pcm_in = base64.b64encode(b"\x10\x20\x30\x40").decode("ascii")
    jpeg_in = base64.b64encode(b"\xff\xd8\xff\xe0").decode("ascii")

    with client.websocket_connect("/ws/live") as ws:
        # Drain server messages from turn 1 and turn 2
        received: list[dict[str, Any]] = []
        for _ in range(7):
            received.append(ws.receive_json())

        assert received[0] == {"type": "setup_complete"}
        assert received[1] == {
            "type": "tool_action",
            "action": "register_pokemon_state",
            "args": {"pokemon_id": 25, "name": "Pikachu", "state": "caught"},
        }
        assert received[2] == {
            "type": "tool_action",
            "action": "play_pokemon_cry",
            "args": {"pokemon_id": 25, "name": "Pikachu"},
        }
        assert received[3] == {
            "type": "audio",
            "data": base64.b64encode(pcm_out).decode("ascii"),
            "mime_type": "audio/pcm;rate=24000",
        }
        assert received[4] == {
            "type": "transcript",
            "role": "assistant",
            "text": "Pikachu, the Mouse Pokemon.",
            "finished": True,
        }
        assert received[5] == {"type": "turn_complete"}
        assert received[6] == {"type": "interrupted"}

        # Send all supported client event types
        ws.send_json({"type": "audio", "data": pcm_in})
        ws.send_json({"type": "video_frame", "data": jpeg_in})
        ws.send_json({
            "type": "scan_event",
            "pokemon_id": 25,
            "confidence": 0.94,
            "visual_medium": "card",
            "source": "gemini_vision",
        })
        ws.send_json({"type": "text", "text": "What are its weaknesses?"})
        ws.send_json({"type": "end_turn"})

        # Bad base64 should return error frame without breaking connection
        ws.send_json({"type": "audio", "data": "%%%bad%%%"})
        err = ws.receive_json()
        assert err["type"] == "error"
        assert err["code"] == "invalid_audio"

    # Verify tool responses were sent back to Gemini Live
    assert len(session.tool_responses) == 1
    tool_resps = session.tool_responses[0]
    assert [r.name for r in tool_resps] == [
        "lookup_kanto_pokemon",
        "register_pokemon_state",
        "play_pokemon_cry",
    ]
    assert tool_resps[0].response["found"] is True
    assert tool_resps[1].response["ok"] is True

    # Verify client inputs were forwarded to Gemini Live
    assert len(session.realtime_inputs) == 3
    assert session.realtime_inputs[0]["audio"].data == b"\x10\x20\x30\x40"
    assert session.realtime_inputs[0]["audio"].mime_type == "audio/pcm;rate=16000"
    assert session.realtime_inputs[1]["video"].data == b"\xff\xd8\xff\xe0"
    assert session.realtime_inputs[1]["video"].mime_type == "image/jpeg"
    assert session.realtime_inputs[2]["audio_stream_end"] is True

    assert len(session.client_contents) == 2
    assert "#025 Pikachu" in session.client_contents[0]["turns"].parts[0].text
    assert session.client_contents[1]["turns"].parts[0].text == "What are its weaknesses?"


def test_live_ws_missing_api_key_closes_gracefully(monkeypatch: Any) -> None:
    monkeypatch.setenv("GEMINI_API_KEY", "")
    app = create_app()
    client = TestClient(app)

    with client.websocket_connect("/ws/live") as ws:
        msg = ws.receive_json()
        assert msg["type"] == "error"
        assert msg["code"] == "missing_api_key"


def test_live_ws_filters_thought_parts_and_handles_non_kanto_scan_and_nav_tool() -> None:
    turns = [
        [
            types.LiveServerMessage(
                tool_call=types.LiveServerToolCall(
                    function_calls=[
                        types.FunctionCall(
                            id="fc-nav",
                            name="navigate_pokedex_ui",
                            args={"target": "dex_list", "filter_type": "Electric"},
                        ),
                    ]
                )
            ),
            types.LiveServerMessage(
                server_content=types.LiveServerContent(
                    input_transcription=types.Transcription(text="Open Electric Pokemon", finished=True),
                    model_turn=types.Content(
                        role="model",
                        parts=[
                            types.Part(text="internal reasoning should not leak", thought=True),
                            types.Part(text="Filtering Kanto registry to Electric type."),
                        ],
                    ),
                    turn_complete=True,
                )
            ),
        ]
    ]

    fake_client, _, session = _make_fake_client(turns)
    app = create_app()
    app.state.genai_client = fake_client
    client = TestClient(app)

    with client.websocket_connect("/ws/live") as ws:
        msgs = [ws.receive_json() for _ in range(4)]
        assert msgs[0] == {
            "type": "tool_action",
            "action": "navigate_pokedex_ui",
            "args": {"target": "dex_list", "filter_type": "Electric"},
        }
        assert msgs[1] == {
            "type": "transcript",
            "role": "user",
            "text": "Open Electric Pokemon",
            "finished": True,
        }
        assert msgs[2] == {
            "type": "transcript",
            "role": "assistant",
            "text": "Filtering Kanto registry to Electric type.",
            "finished": False,
        }
        assert msgs[3] == {"type": "turn_complete"}

        ws.send_json({"type": "scan_event", "pokemon_id": 152, "name": "Chikorita"})

    assert len(session.client_contents) == 1
    assert "No data in Kanto Registry #001-#151" in session.client_contents[0]["turns"].parts[0].text


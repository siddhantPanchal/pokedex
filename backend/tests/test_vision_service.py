"""Tests for /health, CORS, and POST /api/v1/vision/identify."""

from __future__ import annotations

import base64
import io
import json
from types import SimpleNamespace
from typing import Any

from fastapi.testclient import TestClient
from PIL import Image

from app.main import create_app
from app.vision_service import GeminiVisionOutput, VisionDetectionCandidate


def _make_jpeg_bytes(fmt: str = "JPEG") -> bytes:
    buf = io.BytesIO()
    img = Image.new("RGB", (64, 64), color=(255, 210, 40))
    img.save(buf, format=fmt)
    return buf.getvalue()


class FakeAsyncInteractions:
    def __init__(self, response: Any) -> None:
        self._response = response
        self.calls: list[dict[str, Any]] = []

    async def create(self, **kwargs: Any) -> Any:
        self.calls.append(kwargs)
        return self._response


class FakeVisionClient:
    def __init__(self, response: Any) -> None:
        self._interactions = FakeAsyncInteractions(response)
        self.aio = SimpleNamespace(interactions=self._interactions)


def test_health_and_cors(monkeypatch: Any) -> None:
    monkeypatch.delenv("GEMINI_VISION_MODEL", raising=False)
    app = create_app()
    client = TestClient(app)

    res = client.get("/health", headers={"Origin": "http://localhost:3000"})
    assert res.status_code == 200
    body = res.json()
    assert body["status"] == "ok"
    assert body["registry_count"] == 151
    assert body["vision_model"] == "gemini-3.5-flash-lite"
    assert res.headers.get("access-control-allow-origin") == "*"


def test_vision_identify_filters_non_gen1_and_low_confidence(monkeypatch: Any) -> None:
    monkeypatch.delenv("GEMINI_VISION_MODEL", raising=False)
    fake_output = GeminiVisionOutput(
        detections=[
            VisionDetectionCandidate(
                pokemon_id=25,
                name="pikachu",
                confidence=0.92,
                box_2d=[100, 150, 820, 790],
                visual_medium="card",
            ),
            VisionDetectionCandidate(
                pokemon_id=1,
                name="Bulbasaur",
                confidence=0.55,
                box_2d=[20, 30, 400, 420],
                visual_medium="plush",
            ),
            VisionDetectionCandidate(
                pokemon_id=4,
                name="Charmander",
                confidence=0.54,
                box_2d=[10, 10, 200, 200],
                visual_medium="figure",
            ),
            VisionDetectionCandidate(
                pokemon_id=152,
                name="Chikorita",
                confidence=0.99,
                box_2d=[50, 50, 500, 500],
                visual_medium="card",
            ),
            VisionDetectionCandidate(
                pokemon_id=0,
                name="MissingNo",
                confidence=0.90,
                box_2d=[0, 0, 100, 100],
                visual_medium="screen",
            ),
        ]
    )
    fake_client = FakeVisionClient(SimpleNamespace(output_text=fake_output.model_dump_json(), steps=None))
    app = create_app()
    app.state.genai_client = fake_client
    client = TestClient(app)

    b64_img = base64.b64encode(_make_jpeg_bytes()).decode("ascii")
    res = client.post(
        "/api/v1/vision/identify",
        json={"image_base64": b64_img, "mirage_hints": ["Pikachu", "yellow"]},
    )
    assert res.status_code == 200
    data = res.json()
    assert data["model"] == "gemini-3.5-flash-lite"
    assert data["filtered_count"] == 3
    assert len(data["detections"]) == 2
    assert data["detections"][0] == {
        "pokemon_id": 25,
        "name": "Pikachu",
        "confidence": 0.92,
        "box_2d": [100, 150, 820, 790],
        "visual_medium": "card",
    }
    assert data["detections"][1]["pokemon_id"] == 1
    assert data["detections"][1]["confidence"] == 0.55

    assert len(fake_client._interactions.calls) == 1
    call = fake_client._interactions.calls[0]
    assert call["model"] == "gemini-3.5-flash-lite"
    assert call["store"] is False
    assert call["generation_config"] == {"thinking_level": "minimal"}
    assert "temperature" not in call["generation_config"]
    assert call["response_format"]["type"] == "text"
    assert call["response_format"]["mime_type"] == "application/json"
    assert call["response_format"]["schema"] == GeminiVisionOutput.model_json_schema()
    assert call["input"][0]["type"] == "text"
    assert "Pikachu" in call["input"][0]["text"]
    assert call["input"][1]["type"] == "image"
    assert call["input"][1]["mime_type"] == "image/jpeg"


def test_vision_identify_multipart_and_raw_jpeg_and_steps_fallback(monkeypatch: Any) -> None:
    monkeypatch.setenv("GEMINI_VISION_MODEL", "gemini-4-hydrogen")
    json_payload = {
        "detections": [
            {
                "pokemon_id": 133,
                "name": "Eevee",
                "confidence": 0.87,
                "box_2d": [-20, 1200, 500, 200],
                "visual_medium": "illustration",
            }
        ]
    }
    fake_client = FakeVisionClient(
        SimpleNamespace(
            output_text=None,
            steps=[
                SimpleNamespace(
                    type="model_output",
                    content=[
                        SimpleNamespace(
                            type="text",
                            text=f"```json\n{json.dumps(json_payload)}\n```",
                        )
                    ],
                )
            ],
        )
    )
    app = create_app()
    app.state.genai_client = fake_client
    client = TestClient(app)

    # Multipart upload (PNG auto-normalized to JPEG)
    png_bytes = _make_jpeg_bytes(fmt="PNG")
    res_mp = client.post(
        "/api/v1/vision/identify",
        files={"image": ("scan.png", png_bytes, "image/png")},
        data={"mirage_hints": "brown fox"},
    )
    assert res_mp.status_code == 200
    det = res_mp.json()["detections"][0]
    assert det["pokemon_id"] == 133
    assert det["name"] == "Eevee"
    # Clamped to 0..1000 and ordered [ymin, xmin, ymax, xmax]
    assert det["box_2d"] == [0, 200, 500, 1000]

    # Raw image/jpeg body
    jpeg_bytes = _make_jpeg_bytes(fmt="JPEG")
    res_raw = client.post(
        "/api/v1/vision/identify?mirage_hints=eevee",
        content=jpeg_bytes,
        headers={"Content-Type": "image/jpeg"},
    )
    assert res_raw.status_code == 200
    assert res_raw.json()["detections"][0]["pokemon_id"] == 133
    assert fake_client._interactions.calls[-1]["generation_config"] == {"thinking_level": "low"}


def test_vision_identify_error_cases(monkeypatch: Any) -> None:
    app = create_app()
    client = TestClient(app)

    # Bad base64
    res_b64 = client.post("/api/v1/vision/identify", json={"image_base64": "not-base64!!!"})
    assert res_b64.status_code == 400

    # Corrupt image bytes
    res_bad_img = client.post(
        "/api/v1/vision/identify",
        content=b"not a real jpeg",
        headers={"Content-Type": "image/jpeg"},
    )
    assert res_bad_img.status_code == 400

    # Missing API key when no mock client set
    monkeypatch.setenv("GEMINI_API_KEY", "")
    valid_b64 = base64.b64encode(_make_jpeg_bytes()).decode("ascii")
    res_key = client.post("/api/v1/vision/identify", json={"image_base64": valid_b64})
    assert res_key.status_code == 503


def test_vision_identify_empty_and_upstream_error() -> None:
    app = create_app()
    app.state.genai_client = FakeVisionClient(SimpleNamespace(output_text="not json", steps=None))
    client = TestClient(app)

    valid_b64 = base64.b64encode(_make_jpeg_bytes()).decode("ascii")
    res_empty = client.post("/api/v1/vision/identify", json={"image_base64": valid_b64})
    assert res_empty.status_code == 200
    assert res_empty.json()["detections"] == []

    class BoomInteractions:
        async def create(self, **kwargs: Any) -> Any:
            raise RuntimeError("upstream timeout")

    app.state.genai_client = SimpleNamespace(aio=SimpleNamespace(interactions=BoomInteractions()))
    res_502 = client.post("/api/v1/vision/identify", json={"image_base64": valid_b64})
    assert res_502.status_code == 502


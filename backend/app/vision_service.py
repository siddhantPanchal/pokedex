"""Gemini Vision identification service for Gen-1 Kanto (#001-#151) Pokemon."""

from __future__ import annotations

import base64
import binascii
import io
import json
import logging
import math
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from google.genai import errors as genai_errors
from PIL import Image, UnidentifiedImageError
from pydantic import BaseModel, Field

from app.config import create_genai_client, get_settings, resolve_vision_thinking_level
from app.kanto_knowledge import get_pokemon_by_id

logger = logging.getLogger(__name__)

MIN_CONFIDENCE = 0.55
MIN_KANTO_ID = 1
MAX_KANTO_ID = 151

router = APIRouter(prefix="/api/v1/vision", tags=["vision"])


class VisionDetectionCandidate(BaseModel):
    """Unfiltered detection schema passed to Gemini Vision response_schema."""

    pokemon_id: int = Field(description="Pokedex ID (1-151 for Kanto). Use actual ID if non-Kanto.")
    name: str = Field(description="Pokemon name.")
    confidence: float = Field(description="Detection confidence from 0.0 to 1.0.")
    box_2d: list[int] = Field(
        description="Normalized bounding box [ymin, xmin, ymax, xmax] with integers in 0..1000.",
    )
    visual_medium: str = Field(
        description="Visual medium, e.g. card, plush, figure, screen, illustration, toy, or other.",
    )


class GeminiVisionOutput(BaseModel):
    """Structured output schema requested from Gemini Vision."""

    detections: list[VisionDetectionCandidate] = Field(default_factory=list)


class VisionDetection(BaseModel):
    """Validated and filtered Kanto #001-#151 detection returned to clients."""

    pokemon_id: int = Field(ge=MIN_KANTO_ID, le=MAX_KANTO_ID)
    name: str
    confidence: float = Field(ge=MIN_CONFIDENCE, le=1.0)
    box_2d: list[int] = Field(min_length=4, max_length=4)
    visual_medium: str


class VisionIdentifyResponse(BaseModel):
    """Response payload for POST /api/v1/vision/identify."""

    detections: list[VisionDetection]
    model: str
    filtered_count: int = 0


_VISION_SYSTEM_INSTRUCTION = (
    "You are Dexter's high-precision optical scanner specializing exclusively in "
    "Generation-1 Kanto Pokemon (#001 Bulbasaur through #151 Mew). "
    "Detect any visible Pokemon in the image, return accurate [ymin, xmin, ymax, xmax] "
    "bounding boxes normalized to 0..1000, classify the visual_medium "
    "(card, plush, figure, screen, illustration, toy, or other), and estimate confidence in [0.0, 1.0]. "
    "If a subject is a non-Kanto Pokemon (#152+), report its true ID (>151) or omit it; "
    "never force a non-Gen-1 Pokemon into a Kanto ID."
)


def _decode_base64_image(raw_b64: str) -> bytes:
    cleaned = raw_b64.strip()
    if not cleaned:
        raise HTTPException(status_code=400, detail="Empty image_base64 payload.")
    if cleaned.startswith("data:") and "," in cleaned:
        cleaned = cleaned.split(",", 1)[1].strip()
    try:
        return base64.b64decode(cleaned, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise HTTPException(status_code=400, detail="Invalid base64 image payload.") from exc


def _normalize_jpeg_bytes(raw_bytes: bytes) -> bytes:
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Empty image bytes.")
    try:
        with Image.open(io.BytesIO(raw_bytes)) as img:
            img.load()
            if img.format == "JPEG" and img.mode in ("RGB", "L"):
                return raw_bytes
            rgb = img.convert("RGB")
            buf = io.BytesIO()
            rgb.save(buf, format="JPEG", quality=90)
            return buf.getvalue()
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        raise HTTPException(status_code=400, detail="Invalid or unreadable image data.") from exc


def _format_mirage_hints(hints: Any) -> str:
    if hints is None:
        return ""
    if isinstance(hints, str):
        text = hints.strip()
        if not text:
            return ""
        return text
    try:
        serialized = json.dumps(hints, ensure_ascii=False)
    except (TypeError, ValueError):
        serialized = str(hints)
    return serialized.strip()


async def _extract_image_and_hints(request: Request) -> tuple[bytes, str]:
    content_type = request.headers.get("content-type", "").lower()

    if "multipart/form-data" in content_type:
        form = await request.form()
        upload = form.get("image") or form.get("file")
        if upload is None:
            raise HTTPException(status_code=400, detail="Missing 'image' or 'file' multipart field.")
        if hasattr(upload, "read"):
            raw_bytes = await upload.read()
        elif isinstance(upload, str):
            raw_bytes = _decode_base64_image(upload)
        else:
            raw_bytes = bytes(upload)
        hints_raw = form.get("mirage_hints")
        return _normalize_jpeg_bytes(raw_bytes), _format_mirage_hints(hints_raw)

    if "application/json" in content_type:
        try:
            body = await request.json()
        except Exception as exc:
            raise HTTPException(status_code=400, detail="Invalid JSON request body.") from exc
        if not isinstance(body, dict):
            raise HTTPException(status_code=400, detail="JSON body must be an object.")
        b64_payload = body.get("image_base64") or body.get("image")
        if not isinstance(b64_payload, str):
            raise HTTPException(status_code=400, detail="Missing string 'image_base64' field.")
        raw_bytes = _decode_base64_image(b64_payload)
        return _normalize_jpeg_bytes(raw_bytes), _format_mirage_hints(body.get("mirage_hints"))

    # Fallback: raw JPEG / binary request body
    raw_bytes = await request.body()
    hints = request.query_params.get("mirage_hints") or request.headers.get("x-mirage-hints")
    return _normalize_jpeg_bytes(raw_bytes), _format_mirage_hints(hints)


def _clamp_box_2d(raw_box: Any) -> list[int] | None:
    if not isinstance(raw_box, (list, tuple)) or len(raw_box) != 4:
        return None
    coords: list[int] = []
    for value in raw_box:
        if isinstance(value, bool):
            return None
        try:
            num = float(value)
        except (TypeError, ValueError):
            return None
        if math.isnan(num) or math.isinf(num):
            return None
        coords.append(max(0, min(1000, int(round(num)))))
    ymin, xmin, ymax, xmax = coords
    if ymin > ymax:
        ymin, ymax = ymax, ymin
    if xmin > xmax:
        xmin, xmax = xmax, xmin
    return [ymin, xmin, ymax, xmax]


def filter_kanto_detections(candidates: list[dict[str, Any] | VisionDetectionCandidate]) -> tuple[list[VisionDetection], int]:
    """Filter candidate detections to Kanto #001-#151 with confidence >= 0.55."""
    valid: list[VisionDetection] = []
    filtered_count = 0

    for item in candidates:
        data = item.model_dump() if isinstance(item, BaseModel) else dict(item)
        raw_id = data.get("pokemon_id")
        raw_conf = data.get("confidence")

        if isinstance(raw_id, bool) or isinstance(raw_conf, bool):
            filtered_count += 1
            continue

        try:
            pokemon_id = int(raw_id)
            confidence = float(raw_conf)
        except (TypeError, ValueError):
            filtered_count += 1
            continue

        if math.isnan(confidence) or math.isinf(confidence):
            filtered_count += 1
            continue

        if pokemon_id < MIN_KANTO_ID or pokemon_id > MAX_KANTO_ID:
            filtered_count += 1
            continue

        if confidence < MIN_CONFIDENCE:
            filtered_count += 1
            continue

        entry = get_pokemon_by_id(pokemon_id)
        if entry is None:
            filtered_count += 1
            continue

        box = _clamp_box_2d(data.get("box_2d"))
        if box is None:
            filtered_count += 1
            continue

        medium = str(data.get("visual_medium") or "other").strip() or "other"
        valid.append(
            VisionDetection(
                pokemon_id=pokemon_id,
                name=entry["name"],
                confidence=min(1.0, round(confidence, 4)),
                box_2d=box,
                visual_medium=medium,
            )
        )

    valid.sort(key=lambda det: det.confidence, reverse=True)
    return valid, filtered_count


def _extract_interaction_text(response: Any) -> str:
    output_text = getattr(response, "output_text", None)
    if isinstance(output_text, str) and output_text.strip():
        return output_text.strip()

    steps = getattr(response, "steps", None) or []
    collected: list[str] = []
    for step in steps:
        step_type = step.get("type") if isinstance(step, dict) else getattr(step, "type", None)
        if step_type != "model_output":
            continue
        content = step.get("content") if isinstance(step, dict) else getattr(step, "content", None)
        for item in content or []:
            item_type = item.get("type") if isinstance(item, dict) else getattr(item, "type", None)
            if item_type != "text":
                continue
            item_text = item.get("text") if isinstance(item, dict) else getattr(item, "text", None)
            if isinstance(item_text, str) and item_text:
                collected.append(item_text)
    if collected:
        return "".join(collected).strip()

    return (getattr(response, "text", None) or "").strip()


def _parse_gemini_candidates(response: Any) -> list[dict[str, Any] | VisionDetectionCandidate]:
    parsed = getattr(response, "parsed", None)
    if parsed is not None:
        if isinstance(parsed, GeminiVisionOutput):
            return list(parsed.detections)
        if isinstance(parsed, dict) and isinstance(parsed.get("detections"), list):
            return list(parsed["detections"])
        if hasattr(parsed, "detections"):
            return list(getattr(parsed, "detections"))

    raw_text = _extract_interaction_text(response)
    if not raw_text:
        return []
    if raw_text.startswith("```"):
        lines = raw_text.splitlines()
        if len(lines) >= 3:
            raw_text = "\n".join(lines[1:-1]).strip()
    try:
        payload = json.loads(raw_text)
    except json.JSONDecodeError:
        logger.warning("Gemini Vision returned non-JSON text: %s", raw_text[:200])
        return []
    if isinstance(payload, dict) and isinstance(payload.get("detections"), list):
        return list(payload["detections"])
    if isinstance(payload, list):
        return payload
    return []


def _get_vision_client(request: Request) -> Any:
    override = getattr(request.app.state, "genai_client", None)
    if override is not None:
        return override
    try:
        return create_genai_client()
    except ValueError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/identify", response_model=VisionIdentifyResponse)
async def identify_pokemon(request: Request) -> VisionIdentifyResponse:
    """Identify Kanto #001-#151 Pokemon in a JPEG image using Gemini Vision."""
    jpeg_bytes, hints_text = await _extract_image_and_hints(request)
    settings = get_settings()
    client = _get_vision_client(request)

    prompt = (
        "Identify every Generation-1 Kanto Pokemon (#001-#151) visible in this image. "
        "Return JSON matching the schema with detections: "
        "[{pokemon_id, name, confidence, box_2d [ymin, xmin, ymax, xmax] 0..1000, visual_medium}]."
    )
    if hints_text:
        prompt += (
            f"\n\nAdvisory on-device Mirage pre-scan hints (verify visually against the image): {hints_text}"
        )

    b64_jpeg = base64.b64encode(jpeg_bytes).decode("ascii")
    thinking_level = resolve_vision_thinking_level(settings.gemini_vision_model)

    try:
        response = await client.aio.interactions.create(
            model=settings.gemini_vision_model,
            system_instruction=_VISION_SYSTEM_INSTRUCTION,
            input=[
                {"type": "text", "text": prompt},
                {"type": "image", "data": b64_jpeg, "mime_type": "image/jpeg"},
            ],
            response_format={
                "type": "text",
                "mime_type": "application/json",
                "schema": GeminiVisionOutput.model_json_schema(),
            },
            generation_config={"thinking_level": thinking_level},
            store=False,
        )
    except HTTPException:
        raise
    except genai_errors.APIError as exc:
        logger.exception("Gemini Vision API request failed")
        raise HTTPException(
            status_code=502,
            detail=f"Gemini Vision upstream error ({exc.code}): {exc.message}",
        ) from exc
    except Exception as exc:
        logger.exception("Gemini Vision request failed")
        raise HTTPException(status_code=502, detail=f"Gemini Vision upstream error: {exc}") from exc

    candidates = _parse_gemini_candidates(response)
    detections, filtered_count = filter_kanto_detections(candidates)
    return VisionIdentifyResponse(
        detections=detections,
        model=settings.gemini_vision_model,
        filtered_count=filtered_count,
    )

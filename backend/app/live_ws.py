"""WebSocket relay bridging Flutter client <-> Gemini Live API (v1beta)."""

from __future__ import annotations

import base64
import binascii
import json
import logging
from typing import Any

import anyio
from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from google.genai import types

from app.config import create_genai_client, get_settings
from app.kanto_knowledge import (
    DEXTER_SYSTEM_INSTRUCTION,
    OUT_OF_REGISTRY_MESSAGE,
    execute_tool_call,
    get_dexter_tools,
    get_pokemon_by_id,
)

logger = logging.getLogger(__name__)

router = APIRouter(tags=["live"])

DEFAULT_INPUT_AUDIO_MIME = "audio/pcm;rate=16000"
DEFAULT_OUTPUT_AUDIO_MIME = "audio/pcm;rate=24000"
DEFAULT_VIDEO_MIME = "image/jpeg"
DEFAULT_VOICE_NAME = "Charon"


def build_live_connect_config() -> types.LiveConnectConfig:
    """Build Gemini Live session configuration for Dexter audio/video + tools."""
    return types.LiveConnectConfig(
        response_modalities=[types.Modality.AUDIO],
        system_instruction=DEXTER_SYSTEM_INSTRUCTION,
        tools=get_dexter_tools(),
        input_audio_transcription=types.AudioTranscriptionConfig(),
        output_audio_transcription=types.AudioTranscriptionConfig(),
        speech_config=types.SpeechConfig(
            voice_config=types.VoiceConfig(
                prebuilt_voice_config=types.PrebuiltVoiceConfig(
                    voice_name=DEFAULT_VOICE_NAME,
                )
            )
        ),
    )


def _decode_b64_bytes(raw_data: Any) -> bytes:
    if not isinstance(raw_data, str) or not raw_data.strip():
        raise ValueError("Missing base64 'data' payload.")
    cleaned = raw_data.strip()
    if cleaned.startswith("data:") and "," in cleaned:
        cleaned = cleaned.split(",", 1)[1].strip()
    try:
        return base64.b64decode(cleaned, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("Invalid base64 payload.") from exc


def _format_scan_event_text(payload: dict[str, Any]) -> str:
    raw_id = payload.get("pokemon_id")
    pid: int | None = None
    if not isinstance(raw_id, bool) and raw_id is not None:
        try:
            pid = int(raw_id)
        except (TypeError, ValueError):
            pid = None

    entry = get_pokemon_by_id(pid) if pid is not None else None
    if entry is None:
        custom_label = str(payload.get("name") or payload.get("label") or "unregistered subject").strip()
        return (
            f"[SCANNER EVENT] Optical scan detected '{custom_label}' (ID={raw_id}), "
            f"which is NOT in Kanto #001-#151. Follow your guardrail and state: {OUT_OF_REGISTRY_MESSAGE}"
        )

    types_str = "/".join(entry["types"])
    medium = str(payload.get("visual_medium") or "unknown").strip()
    source = str(payload.get("source") or "scanner").strip()
    conf = payload.get("confidence")
    conf_note = f", confidence {float(conf):.2f}" if isinstance(conf, (int, float)) and not isinstance(conf, bool) else ""
    return (
        f"[SCANNER LOCK via {source}] Locked onto Kanto #{entry['id']:03d} {entry['name']} "
        f"({entry['genus']}, {types_str} type, medium: {medium}{conf_note}). "
        f"Reference lore: {entry['short_lore']} "
        "Give a crisp 1-2 sentence Dexter field briefing for the Trainer."
    )


async def _send_json_safe(websocket: WebSocket, payload: dict[str, Any]) -> None:
    await websocket.send_text(json.dumps(payload, ensure_ascii=False))


async def _forward_client_to_gemini(
    websocket: WebSocket,
    session: Any,
    cancel_scope: anyio.CancelScope,
) -> None:
    """Read Flutter WebSocket messages and forward them to the Gemini Live session."""
    try:
        while True:
            message = await websocket.receive()
            msg_type = message.get("type")
            if msg_type == "websocket.disconnect":
                break

            raw_bytes = message.get("bytes")
            if raw_bytes is not None:
                if raw_bytes:
                    await session.send_realtime_input(
                        audio=types.Blob(data=raw_bytes, mime_type=DEFAULT_INPUT_AUDIO_MIME)
                    )
                continue

            raw_text = message.get("text")
            if raw_text is None:
                continue

            try:
                payload = json.loads(raw_text)
            except json.JSONDecodeError:
                await _send_json_safe(
                    websocket,
                    {"type": "error", "code": "invalid_json", "message": "Malformed JSON frame."},
                )
                continue

            if not isinstance(payload, dict):
                await _send_json_safe(
                    websocket,
                    {"type": "error", "code": "invalid_payload", "message": "Expected JSON object."},
                )
                continue

            event_type = str(payload.get("type", "")).strip()

            if event_type == "audio":
                try:
                    pcm_bytes = _decode_b64_bytes(payload.get("data"))
                except ValueError as exc:
                    await _send_json_safe(
                        websocket,
                        {"type": "error", "code": "invalid_audio", "message": str(exc)},
                    )
                    continue
                mime_type = str(payload.get("mime_type") or DEFAULT_INPUT_AUDIO_MIME)
                await session.send_realtime_input(
                    audio=types.Blob(data=pcm_bytes, mime_type=mime_type)
                )

            elif event_type == "video_frame":
                try:
                    jpeg_bytes = _decode_b64_bytes(payload.get("data"))
                except ValueError as exc:
                    await _send_json_safe(
                        websocket,
                        {"type": "error", "code": "invalid_video_frame", "message": str(exc)},
                    )
                    continue
                mime_type = str(payload.get("mime_type") or DEFAULT_VIDEO_MIME)
                await session.send_realtime_input(
                    video=types.Blob(data=jpeg_bytes, mime_type=mime_type)
                )

            elif event_type == "scan_event":
                scan_text = _format_scan_event_text(payload)
                turn_complete = bool(payload.get("auto_respond", True))
                await session.send_client_content(
                    turns=types.Content(
                        role="user",
                        parts=[types.Part.from_text(text=scan_text)],
                    ),
                    turn_complete=turn_complete,
                )

            elif event_type == "text":
                text_body = str(payload.get("text") or "").strip()
                if not text_body:
                    continue
                turn_complete = bool(payload.get("end_turn", True))
                await session.send_client_content(
                    turns=types.Content(
                        role="user",
                        parts=[types.Part.from_text(text=text_body)],
                    ),
                    turn_complete=turn_complete,
                )

            elif event_type == "end_turn":
                await session.send_realtime_input(audio_stream_end=True)

            else:
                await _send_json_safe(
                    websocket,
                    {
                        "type": "error",
                        "code": "unsupported_event",
                        "message": f"Unsupported event type '{event_type}'.",
                    },
                )
    except WebSocketDisconnect:
        pass
    finally:
        cancel_scope.cancel()


async def _handle_tool_call(
    websocket: WebSocket,
    session: Any,
    tool_call: types.LiveServerToolCall,
) -> None:
    function_calls = getattr(tool_call, "function_calls", None) or []
    function_responses: list[types.FunctionResponse] = []

    for fc in function_calls:
        fc_name = getattr(fc, "name", "")
        fc_args = getattr(fc, "args", None) or {}
        fc_id = getattr(fc, "id", None)

        result_payload, client_action = execute_tool_call(fc_name, fc_args)
        if client_action is not None:
            await _send_json_safe(websocket, client_action)

        function_responses.append(
            types.FunctionResponse(
                id=fc_id,
                name=fc_name,
                response=result_payload,
            )
        )

    if function_responses:
        await session.send_tool_response(function_responses=function_responses)


async def _forward_gemini_to_client(
    websocket: WebSocket,
    session: Any,
    cancel_scope: anyio.CancelScope,
) -> None:
    """Stream Gemini Live server messages (audio, transcripts, tools, turn state) to Flutter."""
    try:
        while True:
            received_any = False
            async for server_msg in session.receive():
                received_any = True

                if getattr(server_msg, "setup_complete", None) is not None:
                    await _send_json_safe(websocket, {"type": "setup_complete"})

                tool_call = getattr(server_msg, "tool_call", None)
                if tool_call is not None:
                    await _handle_tool_call(websocket, session, tool_call)

                server_content = getattr(server_msg, "server_content", None)
                if server_content is None:
                    continue

                input_tx = getattr(server_content, "input_transcription", None)
                if input_tx is not None and getattr(input_tx, "text", None):
                    await _send_json_safe(
                        websocket,
                        {
                            "type": "transcript",
                            "role": "user",
                            "text": input_tx.text,
                            "finished": bool(getattr(input_tx, "finished", False)),
                        },
                    )

                model_turn = getattr(server_content, "model_turn", None)
                if model_turn is not None:
                    for part in getattr(model_turn, "parts", None) or []:
                        inline_data = getattr(part, "inline_data", None)
                        if inline_data is not None and getattr(inline_data, "data", None):
                            raw_audio = inline_data.data
                            if isinstance(raw_audio, (bytes, bytearray)):
                                audio_b64 = base64.b64encode(bytes(raw_audio)).decode("ascii")
                            else:
                                audio_b64 = str(raw_audio)
                            await _send_json_safe(
                                websocket,
                                {
                                    "type": "audio",
                                    "data": audio_b64,
                                    "mime_type": getattr(inline_data, "mime_type", None)
                                    or DEFAULT_OUTPUT_AUDIO_MIME,
                                },
                            )
                        part_text = getattr(part, "text", None)
                        if part_text and not getattr(part, "thought", False):
                            await _send_json_safe(
                                websocket,
                                {
                                    "type": "transcript",
                                    "role": "assistant",
                                    "text": part_text,
                                    "finished": False,
                                },
                            )

                output_tx = getattr(server_content, "output_transcription", None)
                if output_tx is not None and getattr(output_tx, "text", None):
                    await _send_json_safe(
                        websocket,
                        {
                            "type": "transcript",
                            "role": "assistant",
                            "text": output_tx.text,
                            "finished": bool(getattr(output_tx, "finished", False)),
                        },
                    )

                if getattr(server_content, "interrupted", False):
                    await _send_json_safe(websocket, {"type": "interrupted"})

                if getattr(server_content, "turn_complete", False):
                    await _send_json_safe(websocket, {"type": "turn_complete"})

            if not received_any:
                break
    except WebSocketDisconnect:
        pass
    finally:
        cancel_scope.cancel()


def _get_live_genai_client(websocket: WebSocket) -> Any:
    override = getattr(websocket.app.state, "genai_client", None)
    if override is not None:
        return override
    return create_genai_client(http_options={"api_version": "v1beta"})


@router.websocket("/ws/live")
async def live_websocket_endpoint(websocket: WebSocket) -> None:
    """Bidirectional WebSocket bridge between Flutter client and Gemini Live."""
    await websocket.accept()
    settings = get_settings()

    try:
        client = _get_live_genai_client(websocket)
    except ValueError as exc:
        await _send_json_safe(
            websocket,
            {"type": "error", "code": "missing_api_key", "message": str(exc)},
        )
        await websocket.close(code=1011, reason="GEMINI_API_KEY not configured")
        return

    config = build_live_connect_config()

    try:
        async with client.aio.live.connect(
            model=settings.gemini_live_model,
            config=config,
        ) as session:
            async with anyio.create_task_group() as tg:
                tg.start_soon(_forward_client_to_gemini, websocket, session, tg.cancel_scope)
                tg.start_soon(_forward_gemini_to_client, websocket, session, tg.cancel_scope)
    except WebSocketDisconnect:
        pass
    except Exception as exc:
        logger.exception("Gemini Live WebSocket relay failed")
        try:
            await _send_json_safe(
                websocket,
                {"type": "error", "code": "live_upstream_error", "message": str(exc)},
            )
            await websocket.close(code=1011)
        except Exception:
            pass

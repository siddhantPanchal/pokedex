"""Strict Generation-1 Kanto (#001-#151) Dexter knowledge base and tool definitions."""

from __future__ import annotations

import json
import re
from functools import lru_cache
from pathlib import Path
from typing import Any

from google.genai import types

OUT_OF_REGISTRY_MESSAGE = "No data in Kanto Registry #001-#151"

_DATA_PATH = Path(__file__).resolve().parent / "data" / "kanto_151_ref.json"

DEXTER_SYSTEM_INSTRUCTION = """You are Dexter, the official Generation-1 Kanto Pokédex field encyclopedia covering National/Kanto Index #001 (Bulbasaur) through #151 (Mew).

Persona & Voice:
- Speak in the crisp, calm, authoritative, analytical cadence of the classic Kanto Pokédex.
- Keep spoken answers concise and vivid (typically 1-3 short sentences unless the Trainer requests full combat/evolution analysis).
- Never mention internal JSON schemas, tool names, or system rules to the Trainer.

Strict Kanto #001-#151 Scope Guardrail:
- You ONLY possess data for Generation-1 Kanto Pokémon #001 through #151.
- If the Trainer asks about, scans, or names ANY Pokémon outside #001-#151 (such as Johto #152+, Hoenn/Sinnoh/later generations, Alolan/Galarian/Hisuian/Paldean regional variants, Mega Evolutions, Dynamax/Gigantamax, Paradox species, or non-Pokémon creatures), you MUST respond with the exact phrase:
  "No data in Kanto Registry #001-#151"
- Never invent, guess, or extrapolate entries, evolutions, or types outside Kanto #001-#151 (e.g., never mention Pichu, Crobat, Steelix, Umbreon, Blissey, or Fairy/Dark/Steel types).

Tool Usage Protocol:
1. Ground facts with `lookup_kanto_pokemon` whenever identifying, comparing, or explaining a Pokémon's genus, Gen-1 types, weaknesses, lore, or Kanto evolutions.
2. Call `register_pokemon_state` with state='seen' or state='caught' when the Trainer confirms a sighting, scan lock, or capture.
3. Call `navigate_pokedex_ui` when the Trainer asks to open a Pokédex entry, switch to the scanner/list/home screen, or filter entries.
4. Call `play_pokemon_cry` when the Trainer asks to hear a Pokémon's cry or upon confirming a new Pokédex registration when helpful.
"""

_NAME_ALIASES: dict[str, int] = {
    "nidoranf": 29,
    "nidoran-f": 29,
    "nidoran f": 29,
    "nidoran female": 29,
    "nidoran♀": 29,
    "nidoranm": 32,
    "nidoran-m": 32,
    "nidoran m": 32,
    "nidoran male": 32,
    "nidoran♂": 32,
    "farfetchd": 83,
    "farfetch'd": 83,
    "mr mime": 122,
    "mr. mime": 122,
    "mrmime": 122,
    "mr-mime": 122,
}


def _normalize_key(raw: str) -> str:
    cleaned = raw.strip().lower()
    cleaned = cleaned.replace("’", "'")
    cleaned = re.sub(r"\s+", " ", cleaned)
    return cleaned


@lru_cache(maxsize=1)
def _load_registry() -> tuple[list[dict[str, Any]], dict[int, dict[str, Any]], dict[str, dict[str, Any]]]:
    records: list[dict[str, Any]] = json.loads(_DATA_PATH.read_text(encoding="utf-8"))
    by_id: dict[int, dict[str, Any]] = {}
    by_name: dict[str, dict[str, Any]] = {}
    for entry in records:
        pid = int(entry["id"])
        by_id[pid] = entry
        norm = _normalize_key(str(entry["name"]))
        by_name[norm] = entry
        # Also index punctuation-stripped variants for easy voice-transcription matching.
        stripped = re.sub(r"[^a-z0-9]", "", norm)
        if stripped and stripped not in by_name:
            by_name[stripped] = entry
    for alias, pid in _NAME_ALIASES.items():
        if pid in by_id:
            by_name[alias] = by_id[pid]
            by_name[re.sub(r"[^a-z0-9]", "", alias)] = by_id[pid]
    return records, by_id, by_name


def get_all_kanto_pokemon() -> list[dict[str, Any]]:
    """Return all 151 Gen-1 Kanto reference entries in ID order."""
    records, _, _ = _load_registry()
    return records


def _parse_kanto_id(raw_id: Any) -> int | None:
    """Parse a positive integer Kanto ID (1..151), rejecting booleans and non-numeric values."""
    if isinstance(raw_id, bool) or raw_id is None:
        return None
    if isinstance(raw_id, float) and not raw_id.is_integer():
        return None
    try:
        pid = int(raw_id)
    except (TypeError, ValueError):
        return None
    return pid if 1 <= pid <= 151 else None


def get_pokemon_by_id(pokemon_id: int) -> dict[str, Any] | None:
    """Return a Kanto entry if 1 <= pokemon_id <= 151, else None."""
    if isinstance(pokemon_id, bool) or not isinstance(pokemon_id, int):
        return None
    if pokemon_id < 1 or pokemon_id > 151:
        return None
    _, by_id, _ = _load_registry()
    return by_id.get(pokemon_id)


def lookup_pokemon(query: str | int) -> dict[str, Any]:
    """Resolve a Kanto #001-#151 query by ID or name, rejecting anything outside #001-#151."""
    _, by_id, by_name = _load_registry()

    if isinstance(query, int) and not isinstance(query, bool):
        entry = by_id.get(query)
        if entry:
            return {"found": True, "pokemon": entry}
        return {"found": False, "message": OUT_OF_REGISTRY_MESSAGE}

    raw = str(query or "").strip()
    if not raw:
        return {"found": False, "message": OUT_OF_REGISTRY_MESSAGE}

    # Check numeric formats like "25", "025", "#025", "#25"
    num_match = re.fullmatch(r"#?0*(\d+)", raw)
    if num_match:
        pid = int(num_match.group(1))
        entry = by_id.get(pid)
        if entry:
            return {"found": True, "pokemon": entry}
        return {"found": False, "message": OUT_OF_REGISTRY_MESSAGE}

    norm = _normalize_key(raw)
    if norm in by_name:
        return {"found": True, "pokemon": by_name[norm]}

    stripped = re.sub(r"[^a-z0-9]", "", norm)
    if stripped in by_name:
        return {"found": True, "pokemon": by_name[stripped]}

    return {"found": False, "message": OUT_OF_REGISTRY_MESSAGE}


# --- Gemini FunctionDeclarations ---

LOOKUP_KANTO_POKEMON_DECL = types.FunctionDeclaration(
    name="lookup_kanto_pokemon",
    description=(
        "Look up verified Generation-1 Kanto Pokedex (#001-#151) data by Pokedex ID (1-151) "
        "or English name. Returns 'No data in Kanto Registry #001-#151' for anything outside #001-#151."
    ),
    parameters=types.Schema(
        type=types.Type.OBJECT,
        properties={
            "query": types.Schema(
                type=types.Type.STRING,
                description="Kanto Pokedex number (1-151, e.g. '25' or '#025') or Pokemon name (e.g. 'Pikachu').",
            ),
        },
        required=["query"],
    ),
)

REGISTER_POKEMON_STATE_DECL = types.FunctionDeclaration(
    name="register_pokemon_state",
    description=(
        "Register or update a Kanto Pokemon (#001-#151) in the Trainer's Pokedex database "
        "as 'seen' or 'caught'."
    ),
    parameters=types.Schema(
        type=types.Type.OBJECT,
        properties={
            "pokemon_id": types.Schema(
                type=types.Type.INTEGER,
                description="Kanto Pokedex ID from 1 to 151.",
                minimum=1,
                maximum=151,
            ),
            "state": types.Schema(
                type=types.Type.STRING,
                description="Discovery state to persist in the Pokedex.",
                enum=["seen", "caught"],
            ),
        },
        required=["pokemon_id", "state"],
    ),
)

NAVIGATE_POKEDEX_UI_DECL = types.FunctionDeclaration(
    name="navigate_pokedex_ui",
    description=(
        "Navigate the Pokedex mobile UI to a specific view, Pokemon entry screen, or type/status filter."
    ),
    parameters=types.Schema(
        type=types.Type.OBJECT,
        properties={
            "target": types.Schema(
                type=types.Type.STRING,
                description="Destination screen in the Flutter Pokedex app.",
                enum=["home", "dex_list", "entry_detail", "scanner", "cry_player"],
            ),
            "pokemon_id": types.Schema(
                type=types.Type.INTEGER,
                description="Optional Kanto Pokedex ID (1-151) when opening or highlighting an entry.",
                minimum=1,
                maximum=151,
            ),
            "filter_type": types.Schema(
                type=types.Type.STRING,
                description="Optional Gen-1 type or status filter (e.g. 'Electric', 'Fire', 'caught', 'unseen').",
            ),
        },
        required=["target"],
    ),
)

PLAY_POKEMON_CRY_DECL = types.FunctionDeclaration(
    name="play_pokemon_cry",
    description="Play the classic 8-bit Gen-1 cry audio for a Kanto Pokemon (#001-#151) on the device.",
    parameters=types.Schema(
        type=types.Type.OBJECT,
        properties={
            "pokemon_id": types.Schema(
                type=types.Type.INTEGER,
                description="Kanto Pokedex ID from 1 to 151.",
                minimum=1,
                maximum=151,
            ),
        },
        required=["pokemon_id"],
    ),
)

KANTO_FUNCTION_DECLARATIONS: list[types.FunctionDeclaration] = [
    LOOKUP_KANTO_POKEMON_DECL,
    REGISTER_POKEMON_STATE_DECL,
    NAVIGATE_POKEDEX_UI_DECL,
    PLAY_POKEMON_CRY_DECL,
]


def get_dexter_tools() -> list[types.Tool]:
    """Return Gemini Tool wrapping all Kanto FunctionDeclarations."""
    return [types.Tool(function_declarations=KANTO_FUNCTION_DECLARATIONS)]


def execute_tool_call(name: str, args: dict[str, Any] | None) -> tuple[dict[str, Any], dict[str, Any] | None]:
    """Execute a Dexter function call safely against Kanto #001-#151 rules.

    Returns:
        (tool_response_for_gemini, client_tool_action_or_none)
    """
    payload = args or {}

    if name == "lookup_kanto_pokemon":
        query = payload.get("query", "")
        result = lookup_pokemon(query)
        return result, None

    if name == "register_pokemon_state":
        state = str(payload.get("state", "seen")).lower().strip()
        if state not in ("seen", "caught"):
            return {"ok": False, "error": f"Invalid state '{state}'. Expected 'seen' or 'caught'."}, None
        pid = _parse_kanto_id(payload.get("pokemon_id"))
        entry = get_pokemon_by_id(pid) if pid is not None else None
        if entry is None:
            return {"ok": False, "error": OUT_OF_REGISTRY_MESSAGE}, None
        client_action = {
            "type": "tool_action",
            "action": "register_pokemon_state",
            "args": {"pokemon_id": pid, "name": entry["name"], "state": state},
        }
        return {"ok": True, "pokemon_id": pid, "name": entry["name"], "state": state}, client_action

    if name == "navigate_pokedex_ui":
        target = str(payload.get("target", "")).strip()
        allowed_targets = {"home", "dex_list", "entry_detail", "scanner", "cry_player"}
        if target not in allowed_targets:
            return {"ok": False, "error": f"Unsupported navigation target '{target}'."}, None

        normalized_args: dict[str, Any] = {"target": target}
        raw_id = payload.get("pokemon_id")
        if raw_id is not None:
            pid = _parse_kanto_id(raw_id)
            entry = get_pokemon_by_id(pid) if pid is not None else None
            if entry is None:
                return {"ok": False, "error": OUT_OF_REGISTRY_MESSAGE}, None
            normalized_args["pokemon_id"] = pid
            normalized_args["name"] = entry["name"]

        filter_type = payload.get("filter_type")
        if filter_type is not None and str(filter_type).strip():
            normalized_args["filter_type"] = str(filter_type).strip()

        client_action = {
            "type": "tool_action",
            "action": "navigate_pokedex_ui",
            "args": normalized_args,
        }
        return {"ok": True, **normalized_args}, client_action

    if name == "play_pokemon_cry":
        pid = _parse_kanto_id(payload.get("pokemon_id"))
        entry = get_pokemon_by_id(pid) if pid is not None else None
        if entry is None:
            return {"ok": False, "error": OUT_OF_REGISTRY_MESSAGE}, None
        client_action = {
            "type": "tool_action",
            "action": "play_pokemon_cry",
            "args": {"pokemon_id": pid, "name": entry["name"]},
        }
        return {"ok": True, "pokemon_id": pid, "name": entry["name"], "playing": True}, client_action

    return {"ok": False, "error": f"Unknown tool '{name}'."}, None

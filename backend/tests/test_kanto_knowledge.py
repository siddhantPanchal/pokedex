"""Tests for Kanto #001-#151 reference data, Dexter prompt, and tool declarations."""

from __future__ import annotations

from app.kanto_knowledge import (
    DEXTER_SYSTEM_INSTRUCTION,
    KANTO_FUNCTION_DECLARATIONS,
    OUT_OF_REGISTRY_MESSAGE,
    execute_tool_call,
    get_all_kanto_pokemon,
    get_dexter_tools,
    get_pokemon_by_id,
    lookup_pokemon,
)

GEN1_TYPES = {
    "Normal", "Fire", "Water", "Electric", "Grass",
    "Ice", "Fighting", "Poison", "Ground", "Flying",
    "Psychic", "Bug", "Rock", "Ghost", "Dragon",
}


def test_kanto_151_reference_complete_and_gen1_strict() -> None:
    records = get_all_kanto_pokemon()
    assert len(records) == 151
    ids = [r["id"] for r in records]
    assert ids == list(range(1, 152))

    required_keys = {"id", "name", "genus", "types", "short_lore", "evolutions", "weaknesses"}
    for entry in records:
        assert required_keys.issubset(entry.keys())
        assert 1 <= len(entry["types"]) <= 2
        assert all(t in GEN1_TYPES for t in entry["types"])
        assert all(w in GEN1_TYPES for w in entry["weaknesses"])
        assert entry["short_lore"].strip()
        assert entry["genus"].strip()
        assert len(entry["evolutions"]) >= 1
        for evo in entry["evolutions"]:
            assert 1 <= evo["id"] <= 151


def test_dexter_system_instruction_and_declarations() -> None:
    assert "#001" in DEXTER_SYSTEM_INSTRUCTION
    assert "#151" in DEXTER_SYSTEM_INSTRUCTION
    assert OUT_OF_REGISTRY_MESSAGE in DEXTER_SYSTEM_INSTRUCTION

    names = [decl.name for decl in KANTO_FUNCTION_DECLARATIONS]
    assert names == [
        "lookup_kanto_pokemon",
        "register_pokemon_state",
        "navigate_pokedex_ui",
        "play_pokemon_cry",
    ]
    tools = get_dexter_tools()
    assert len(tools) == 1
    assert len(tools[0].function_declarations) == 4


def test_lookup_pokemon_valid_and_aliases() -> None:
    assert lookup_pokemon(25)["pokemon"]["name"] == "Pikachu"
    assert lookup_pokemon("025")["pokemon"]["name"] == "Pikachu"
    assert lookup_pokemon("#025")["pokemon"]["name"] == "Pikachu"
    assert lookup_pokemon("pikachu")["pokemon"]["name"] == "Pikachu"
    assert lookup_pokemon("nidoran-f")["pokemon"]["id"] == 29
    assert lookup_pokemon("Nidoran-M")["pokemon"]["id"] == 32
    assert lookup_pokemon("farfetchd")["pokemon"]["id"] == 83
    assert lookup_pokemon("mr mime")["pokemon"]["id"] == 122
    assert get_pokemon_by_id(151)["name"] == "Mew"


def test_lookup_pokemon_rejects_outside_kanto() -> None:
    for invalid in (0, -1, 152, 251, "#152", "Chikorita", "Lucario", "Pichu", "", True):
        result = lookup_pokemon(invalid)
        assert result == {"found": False, "message": OUT_OF_REGISTRY_MESSAGE}
    assert get_pokemon_by_id(0) is None
    assert get_pokemon_by_id(152) is None
    assert get_pokemon_by_id(True) is None  # type: ignore[arg-type]


def test_execute_tool_calls() -> None:
    res_lookup, action_lookup = execute_tool_call("lookup_kanto_pokemon", {"query": "Gengar"})
    assert res_lookup["found"] is True
    assert res_lookup["pokemon"]["id"] == 94
    assert action_lookup is None

    res_reg, action_reg = execute_tool_call(
        "register_pokemon_state",
        {"pokemon_id": 6, "state": "caught"},
    )
    assert res_reg == {"ok": True, "pokemon_id": 6, "name": "Charizard", "state": "caught"}
    assert action_reg == {
        "type": "tool_action",
        "action": "register_pokemon_state",
        "args": {"pokemon_id": 6, "name": "Charizard", "state": "caught"},
    }

    res_nav, action_nav = execute_tool_call(
        "navigate_pokedex_ui",
        {"target": "entry_detail", "pokemon_id": 150, "filter_type": "Psychic"},
    )
    assert res_nav["ok"] is True
    assert action_nav == {
        "type": "tool_action",
        "action": "navigate_pokedex_ui",
        "args": {
            "target": "entry_detail",
            "pokemon_id": 150,
            "name": "Mewtwo",
            "filter_type": "Psychic",
        },
    }

    res_cry, action_cry = execute_tool_call("play_pokemon_cry", {"pokemon_id": 131})
    assert res_cry == {"ok": True, "pokemon_id": 131, "name": "Lapras", "playing": True}
    assert action_cry == {
        "type": "tool_action",
        "action": "play_pokemon_cry",
        "args": {"pokemon_id": 131, "name": "Lapras"},
    }

    # Reject Gen-2+ IDs cleanly
    res_bad, action_bad = execute_tool_call(
        "register_pokemon_state",
        {"pokemon_id": 152, "state": "caught"},
    )
    assert res_bad == {"ok": False, "error": OUT_OF_REGISTRY_MESSAGE}
    assert action_bad is None

    res_bool, action_bool = execute_tool_call("play_pokemon_cry", {"pokemon_id": True})
    assert res_bool == {"ok": False, "error": OUT_OF_REGISTRY_MESSAGE}
    assert action_bool is None

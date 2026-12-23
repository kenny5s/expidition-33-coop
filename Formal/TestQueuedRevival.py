"""Check when a native resurrection can stay queued past a damage notification."""
import hashlib
import json
from pathlib import Path
import sys

pins = {
    "ShouldQueueRevive": "fe12ecdfdbed559eb244c3f6dbdb6d099602d309566cb29ebcb381008d5b53bc",
    "RegisterPendingResurrect": "be2f593a554944f47996f21df8713ed7b96885b40699e11e3a9dacaa66ba7605",
    "OnPlayerCharacterKilled": "e54c76cd6bcb7bdd9441fbbc27a74677a97693c03da8e0dcb1562bec2a57b846",
    "ProcessNextPendingResurrect": "94eee5c62fb0bdb739a3dcaf59179f050c20ac6f275d523e6886d98a21085227",
    "ExecuteUbergraph_AC_jRPG_BattleManager": "98a2831158467e70ff9fe2731b6a5635935909dc365198f38e2fad13ee05a839",
    "Resurrect": "cec7cf1f74487b6228aa6a1f8b472978369927024cd1f04a08dcbf8200e75521",
    "HasPendingResurrect": "8fbd02767c0744f2d558581945f6bde0e8fd46f54c566a44a10ae351aaafedf8",
    "ResurrectInternal": "c8289182453fe493f5aa0d8cd8d053e41ef23b933ca3dbcfee7e5d85b4fed9e0",
}


def verify(funcs):
    def at(name, index):
        return funcs[name]["operands"][str(index)]

    bridge = (Path(__file__).resolve().parents[1] / "NativeCoop/Bridge/battle.lua").read_text(encoding="utf-8")
    for offset in [91, 111, 139]:
        field = at("Resurrect", offset)[1][1]
        if "params." + field not in bridge:
            raise ValueError("Changed resurrection parameter " + field)
    manager = "ExecuteUbergraph_AC_jRPG_BattleManager"
    if (at("Resurrect", 175)[1] != ["field", "NextResurrectParameters"] or
            at("Resurrect", 249)[2][2][1] != "ShouldQueueRevive" or
            at("Resurrect", 441)[1] != "ResurrectInternal" or
            at("Resurrect", 518)[2][1] != "RegisterPendingResurrect" or
            at("ShouldQueueRevive", 0)[2] != ["field", "IsProcessingKilledCharacter"] or
            at(manager, 67996)[2][2][:2] != [["field", "PendingResurrects"], ["int", 0]] or
            at(manager, 68070)[2] != ["call", "Array_Remove", [["field", "PendingResurrects"], ["int", 0]]] or
            at(manager, 10523)[2][1] != "ResurrectInternal"):
        raise ValueError("Unexpected queued or immediate revival dispatch")
    for name, expected in pins.items():
        f = funcs[name]
        raw = json.dumps([f["steps"], f["operands"]], sort_keys=True, separators=(",", ":")).encode()
        if hashlib.sha256(raw).hexdigest() != expected:
            raise ValueError("Review resurrection control flow " + name)


if __name__ == "__main__":
    with (Path(sys.argv[1]) / "engine.jsonl").open(encoding="utf-8-sig") as source:
        data = {f["name"]: f for p in map(json.loads, source)
                if p["path"].endswith(("/AC_jRPG_BattleManager", "/AC_jRPG_CharacterBattleStats"))
                for f in p["items"] if f["type"] == "Function" and f["name"] in pins}
    verify(data)
    for function in data.values():
        steps = function["steps"]
        function["steps"] = steps[1:]
        try:
            verify(data)
        except ValueError:
            function["steps"] = steps
            continue
        raise RuntimeError("Missing control flow was accepted")
    print("Checked eight native resurrection functions and eight omitted control-flow steps.")

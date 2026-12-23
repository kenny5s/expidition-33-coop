"""Verify the local Steam 23765773 Cruler selection and shield predicate."""
from copy import deepcopy
from pathlib import Path
import hashlib
import json
import sys


def functions(cache, group, path):
    with (cache / (group + ".jsonl")).open(encoding="utf-8-sig") as source:
        row, = [p for p in map(json.loads, source) if p["path"] == path]
    return {f["name"]: f for f in row["items"] if f["type"] == "Function"}


def signature(graph):
    payload = json.dumps([graph["steps"], graph["operands"]], sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode()).hexdigest()


def verify(entry, graph, others, shields):
    if entry["operands"]["0"] != ["call", graph["name"], [["int", 15983]]]:
        raise ValueError("Cruler AI entry changed")
    ops = graph["operands"]
    jumps = {s[0]: s[2] for s in graph["steps"]}
    for src, dest in [(16006, 16044), (14498, 14536), (14556, 14594)]:
        if jumps[src] != dest:
            raise ValueError("Cruler eligibility or fallback branch changed")
    for index in [14368, 14536]:
        if ops[str(index)][2] != ["call", "RandomBool", []]:
            raise ValueError("Different Cruler random draw")
    for index, key in [(14512, "SkillHandleShieldTeam"), (14570, "Skill Handle_Hammer2xCombo"),
                       (14594, "Skill Handle_JumpCombo"), (16020, "Skill Handle_JumpCombo")]:
        if ops[str(index)] != ["call", "ExecuteSkillEvent", [["field", key]]]:
            raise ValueError("Different Cruler skill handle")
    # Pin the execution stack and predicate inputs. The loop tests HP > 0
    # and GetCurrentShieldPoints == 0 on enemies other than the caster.
    if (signature(graph) != "862f09300a72bb63c567e2cf0cc48c90355f06a5f0fe344ea1353c335eaaeb47" or
            signature(others) != "95c527aa051aaf2aaa8d9cbb4cff0464a4f5bec77bf0b02a22e940edcc249964" or
            signature(shields) != "e1570f640d76f24e7d7cc1147ede108ea8ff92f2862b178810949508938df8a7"):
        raise ValueError("Review Cruler dispatch, enemy enumeration and delegated shield query")


if __name__ == "__main__":
    cache = Path(sys.argv[1])
    enemy = functions(cache, "actors", "/Game/Characters/Enemies/Goblu_Ennemies/Cruler/BP_EnemyBattle_Cruler")
    base = "/Game/jRPGTemplate/Blueprints/"
    actors = functions(cache, "engine", base + "Basics/BP_jRPG_Character_Battle_Base")
    stats = functions(cache, "engine", base + "Components/AC_jRPG_CharacterBattleStats")
    source = (enemy["PerformActionByAI"], enemy["ExecuteUbergraph_BP_EnemyBattle_Cruler"],
              actors["GetAllEnemiesExceptSelf"], stats["GetCurrentShieldPoints"])
    verify(*source)
    for which, index in [(0, 0), (1, 16006), (1, 14141), (1, 14368), (1, 14460),
                         (1, 14536), (1, 14594), (2, 297), (3, 43)]:
        broken = deepcopy(source)
        broken[which]["operands"][str(index)] = ["call", "Unexpected", []]
        try:
            verify(*broken)
        except ValueError:
            continue
        raise RuntimeError(f"Accepted mutated Cruler operation {which} at {index}")
    print("Checked Cruler tutorial, shield eligibility, both draws, skill handles and nine negative controls.")

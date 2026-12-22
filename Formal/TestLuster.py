"""Check the local Steam 23765773 Luster routing and latent timer projection."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import sys

SOURCE = "/Game/Characters/Enemies/Goblu_Ennemies/Luster/BP_EnemyBattle_Luster"
BASE = "/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base"
GRAPH = "ExecuteUbergraph_BP_EnemyBattle_Luster"
CALLER = "PerformActionByAI_Internal"


def require(value, reason):
    if not value:
        raise ValueError(reason)


def read(cache):
    with (cache / "actors.jsonl").open(encoding="utf-8-sig") as fp:
        row, = [entry for entry in map(json.loads, fp) if entry["path"] == SOURCE]
    funcs = {x["name"]: x for x in row["items"] if x["type"] == "Function"}
    with (cache / "paths/flows.jsonl").open(encoding="utf-8-sig") as fp:
        caller, = [entry["code"] for entry in map(json.loads, fp)
                   if entry["package"] == BASE and entry["function"] == CALLER]
    return caller, funcs["PerformActionByAI"], funcs[GRAPH]


def verify(caller, entry, graph):
    at = {node["StatementIndex"]: node for node in caller}
    require(at[5]["Function"] == "ClearActionEffectNumber" and
            at[5]["Parameters"][0]["Value"] == "PerformActionByAIInternal" and
            at[244]["Function"] == "PerformActionByAI", "different callback or dispatch")
    # Bind the inspected shipping branch, its execution stack and normal return.
    digest = hashlib.sha256(json.dumps(caller, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    require(digest == "907e0426e3a7ec321434aca2d515664c47c80dcc0908dbd33d34ea55c4d85a93",
            "review the AI caller")
    require(entry["operands"]["0"] == ["call", GRAPH, [["int", 28059]]], "wrong entry")
    ops = graph["operands"]
    path = [step[:3] for step in graph["steps"] if 28059 <= step[0] <= 28140]
    require(path == [[28059,"LetBool",None], [28079,"JumpIfNot",28117],
                     [28093,"LocalVirtualFunction",None], [28116,"PopExecutionFlow",None],
                     [28117,"LocalVirtualFunction",None], [28140,"PopExecutionFlow",None]],
            "branch layout changed")
    draw = ["local", "CallFunc_RandomBool_ReturnValue"]
    require(ops["28059"] == ["assign", draw, ["call", "RandomBool", []]] and
            ops["28079"] == ["guard", draw], "different selector")
    for offset, name in [(28093, "3HitCombo"), (28117, "UnleashFury")]:
        require(ops[str(offset)] == ["call", "ExecuteSkillEvent", [["field", "Skill Handle_" + name]]],
                "different routing handle")
    by_pc = {step[0]: step for step in graph["steps"]}
    for delay, resume in [(3784,3839), (8267,15100), (12693,12748)]:
        require(ops[str(delay)][:2] == ["call", "Delay"] and
                ops[str(delay)][2][1] == ["decimal", "1.42"] and
                by_pc[delay][3] == resume, "different world-time delay")


if __name__ == "__main__":
    source = read(Path(sys.argv[1]))
    verify(*source)
    for i in range(6):
        caller, entry, graph = deepcopy(source)
        ops = graph["operands"]
        if i == 0:
            caller[1]["Parameters"][0]["Value"] = "ExecuteSkillEvent"
        elif i == 1:
            entry["operands"]["0"][2][0][1] += 1
        elif i == 2:
            ops["28079"][1][1] = "Other"
        elif i == 3:
            ops["28117"] = ops["28093"]
        elif i == 4:
            ops["8267"][2][1][1] = "1.24"
        else:
            next(s for s in graph["steps"] if s[0] == 28079)[2] = 28116
        try:
            verify(caller, entry, graph)
        except ValueError:
            continue
        raise RuntimeError(f"Undetected Luster graph mutation {i}")
    print("Checked Luster AI caller, both random branches, three latent delays and six negative controls.")

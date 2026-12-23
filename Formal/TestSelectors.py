"""Compare the bridge allowlist to complete two-handle dispatches in the local build."""
from pathlib import Path
import json
import re
import sys


def selector(name, functions):
    wrapper = functions.get("PerformActionByAI")
    graph = functions.get("ExecuteUbergraph_" + name)
    if not wrapper or not graph or len(wrapper["steps"]) != 3:
        return
    entry = wrapper["steps"][0][3]
    if not isinstance(entry, int) or wrapper["operands"].get("0") != [
            "call", graph["name"], [["int", entry]]]:
        return
    nodes = {s[0]: s for s in graph["steps"]}
    if name == "BP_EnemyBattle_GaultT2":
        # This variant jumps backwards past a disjoint death callback.
        # Verify the two non-contiguous basic blocks independently.
        if entry != 147 or [s[:4] for s in graph["steps"] if 49 <= s[0] <= 72 or 147 <= s[0] <= 204] != [
                [49,"LocalVirtualFunction",None,None], [72,"PopExecutionFlow",None,None],
                [147,"LetBool",None,None], [167,"JumpIfNot",49,None],
                [181,"LocalVirtualFunction",None,None], [204,"PopExecutionFlow",None,None]]:
            return
        other = 49
    else:
        other = entry + 58
    # Reject an extra action or latent continuation on either path.
    path = [[s[0] - entry, s[1], s[2], s[3]] for s in graph["steps"] if entry <= s[0] <= entry+81]
    if other == entry+58 and path != [[0, "LetBool", None, None], [20, "JumpIfNot", entry+58, None],
                [34, "LocalVirtualFunction", None, None], [57, "PopExecutionFlow", None, None],
                [58, "LocalVirtualFunction", None, None], [81, "PopExecutionFlow", None, None]]:
        return
    ops = graph["operands"]
    draw = ops[str(entry)]
    if draw[0] != "assign" or draw[1][0] != "local" or draw[2] != ["call", "RandomBool", []] or (
            ops[str(entry+20)] != ["guard", draw[1]]):
        return
    keys = []
    for pc in [entry+34, other]:
        expression = ops[str(pc)]
        if expression[:2] != ["call", "ExecuteSkillEvent"] or nodes[pc][4] != ["ExecuteSkillEvent"]:
            return
        match expression[2]:
            case [["field", str(key)]]:
                keys.append(key)
            case _:
                return
    if len(set(keys)) == 2:
        return name.removeprefix("BP_EnemyBattle_").lower(), *keys


def alternating(fns):
    graph = fns["ExecuteUbergraph_BP_EnemyBattle_Ramasseur"]
    entry = fns["PerformActionByAI"]
    flag = ["field", "FlipFlopA"]
    coin = ["local", "CallFunc_RandomBool_ReturnValue"]
    ops = graph["operands"]
    return (len(entry["steps"]) == 3 and
            entry["operands"]["0"] == ["call", graph["name"], [["int", 7285]]] and
            [s[:4] for s in graph["steps"] if 7285 <= s[0] <= 7368] == [
                [7285,"JumpIfNot",7334,None], [7299,"LetBool",None,None],
                [7310,"LocalVirtualFunction",None,None], [7333,"PopExecutionFlow",None,None],
                [7334,"LetBool",None,None], [7345,"LocalVirtualFunction",None,None],
                [7368,"PopExecutionFlow",None,None]] and
            ops["1362"] == ["assign", coin, ["call", "RandomBool", []]] and
            {pc:value for pc,value in ops.items() if "FlipFlopA" in str(value)} == {
                "1382":["assign",flag,coin], "7285":["guard",flag],
                "7299":["assign",flag,["bool",False]], "7334":["assign",flag,["bool",True]]} and
            all("FlipFlopA" not in str(fn) for fn in fns.values() if fn is not graph) and
            ops["7310"] == ["call","ExecuteSkillEvent",[["field","Skill Handle_Combo1"]]] and
            ops["7345"] == ["call","ExecuteSkillEvent",[["field","Skill Handle_Combo2"]]])


if __name__ == "__main__":
    bridge = (Path(__file__).resolve().parents[1] / "NativeCoop/Bridge/battle.lua").read_text(encoding="utf-8")
    body = bridge.split("local selectors={\n", 1)[1].split("\n}", 1)[0]
    routes = {}
    for line in body.splitlines():
        m = re.fullmatch(r'    (BP_EnemyBattle_\w+)_C=\{"(\w+)","([^"]+)","([^"]+)"\},', line)
        if not m or m[1] in routes:
            raise ValueError("Unknown or duplicate enemy dispatch")
        routes[m[1]] = m.group(2, 3, 4)
    found = {}
    checked_toggle = False
    with (Path(sys.argv[1]) / "actors.jsonl").open(encoding="utf-8-sig") as fp:
        for package in map(json.loads, fp):
            name = package["path"].split("/")[-1]
            if not name.startswith("BP_EnemyBattle_"):
                continue
            functions = {i["name"]: i for i in package["items"] if i["type"] == "Function"}
            if name == "BP_EnemyBattle_Ramasseur":
                if checked_toggle or not alternating(functions):
                    raise ValueError("Unexpected Ramasseur alternating dispatch")
                checked_toggle = True
                ops = functions["ExecuteUbergraph_" + name]["operands"]
                for pc in ("1362","1382","7285","7299","7310","7334","7345"):
                    before = ops[pc]
                    ops[pc] = ["call", "Unexpected", []]
                    if alternating(functions):
                        raise ValueError("Accepted changed alternating selector at " + pc)
                    ops[pc] = before
            pair = selector(name, functions)
            if pair is None:
                continue
            if name in found:
                raise ValueError("Ambiguous enemy class")
            found[name] = pair
            graph = functions["ExecuteUbergraph_" + name]
            entry = functions["PerformActionByAI"]["steps"][0][3]
            for offset in [0, 20, 34, -98 if name == "BP_EnemyBattle_GaultT2" else 58]:
                key = str(entry + offset)
                original = graph["operands"][key]
                graph["operands"][key] = ["call", "Unexpected", []]
                if selector(name, functions) is not None:
                    raise ValueError(f"Accepted changed selector {name} at {offset}")
                graph["operands"][key] = original
    if not checked_toggle or 'class=="BP_EnemyBattle_Ramasseur_C" then return "ramasseur"' not in bridge:
        raise ValueError("Missing Ramasseur dispatch")
    if routes != found or len(found) != 12:
        raise ValueError(f"Review dispatches {set(routes.items()) ^ set(found.items())}")
    print("Checked 12 direct selectors, Ramasseur alternation, 26 skill handles and 55 changed operations.")

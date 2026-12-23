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
    # Reject an extra action or latent continuation on either path.
    path = [[s[0] - entry, s[1], s[2], s[3]] for s in graph["steps"] if entry <= s[0] <= entry+81]
    if path != [[0, "LetBool", None, None], [20, "JumpIfNot", entry+58, None],
                [34, "LocalVirtualFunction", None, None], [57, "PopExecutionFlow", None, None],
                [58, "LocalVirtualFunction", None, None], [81, "PopExecutionFlow", None, None]]:
        return
    ops = graph["operands"]
    draw = ops[str(entry)]
    if draw[0] != "assign" or draw[1][0] != "local" or draw[2] != ["call", "RandomBool", []] or (
            ops[str(entry+20)] != ["guard", draw[1]]):
        return
    keys = []
    for pc in [entry+34, entry+58]:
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
    with (Path(sys.argv[1]) / "actors.jsonl").open(encoding="utf-8-sig") as fp:
        for package in map(json.loads, fp):
            name = package["path"].split("/")[-1]
            if not name.startswith("BP_EnemyBattle_"):
                continue
            functions = {i["name"]: i for i in package["items"] if i["type"] == "Function"}
            pair = selector(name, functions)
            if pair is None:
                continue
            if name in found:
                raise ValueError("Ambiguous enemy class")
            found[name] = pair
            graph = functions["ExecuteUbergraph_" + name]
            entry = functions["PerformActionByAI"]["steps"][0][3]
            for offset in [0, 20, 34, 58]:
                key = str(entry + offset)
                original = graph["operands"][key]
                graph["operands"][key] = ["call", "Unexpected", []]
                if selector(name, functions) is not None:
                    raise ValueError(f"Accepted changed selector {name} at {offset}")
                graph["operands"][key] = original
    if routes != found or len(found) != 11:
        raise ValueError(f"Review dispatches {set(routes.items()) ^ set(found.items())}")
    print("Checked 11 complete two-way selectors, 22 skill handles and 44 changed operations.")

"""Walk the private Steam 23765773 teleport graph with every guard assignment."""
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
import sys


POINT = "BP_jRPG_MapTeleportPoint"
PINS = {
    (POINT, "OnPlayerBeginOverlapTeleportBox"): "4d645f2873421e361b2e60f82bbff5425ec928fa5d3e8758224799bd077cc82c",
    (POINT, "ExecuteUbergraph_" + POINT): "8cb6a0b453e96a418d483398438cb27a45d8eddcad386acfb6cc51573dfc752e",
    (POINT, "ProcessChangeMap"): "8fb06a95f7ee3ac3749283db426d60d89dd26c95ee921bc059a21ba074a3f6c2",
    (POINT, "UpdateReturnSpawnPointTag"): "ce145c6833bbf0bd7b48877f839ecf907a9403192d8ae7a5a7e584f065eada67",
    ("BP_FunctionLibrary_ConditionCheckerHelpers", "CheckOptionalCondition"):
        "d6018692ca76118d1f913501107e0c5560f0be50a73f5e6783eec8f62e6c615a",
    ("FL_GameActionHelpers", "IsValidGameActionWrapper"):
        "8864950a5ef2f47bdc2732b09f27332c5cb70bc6a1749d8bcd189885382a123c",
}


def read(cache):
    result = {}
    with (cache / "paths-focus" / "flows.jsonl").open(encoding="utf-8-sig") as stream:
        for line in stream:
            record = json.loads(line)
            key = (record["package"].split("/")[-1], record["function"])
            if key in result:
                raise ValueError(f"Ambiguous function {key}")
            result[key] = record["code"]
    for key, expected in PINS.items():
        raw = json.dumps(result[key], sort_keys=True, separators=(",", ":")).encode()
        if sha256(raw).hexdigest() != expected:
            raise ValueError(f"Review changed game operands or branches in {key}")
    return result


def walk(code, pc, answers):
    index = {n["StatementIndex"]: i for i, n in enumerate(code)}
    stack, sites = [], []
    for _ in range(len(code)):
        sites.append(pc)
        i = index[pc]
        ins = code[i]
        op = ins["Token"]
        if op == "EX_Return":
            return sites
        if op == "EX_PushExecutionFlow":
            stack.append(ins["PushingAddress"])
        if op == "EX_PopExecutionFlow" or (op == "EX_PopExecutionFlowIfNot" and not answers[pc]):
            pc = stack.pop()
        elif op == "EX_Jump" or (op == "EX_JumpIfNot" and not answers[pc]):
            pc = ins["CodeOffset"]
        else:
            pc = code[i + 1]["StatementIndex"]
    raise ValueError("Portal path did not terminate")


def check(data):
    parent = data[POINT, "ExecuteUbergraph_" + POINT]
    for player in (False, True):
        if (363 in walk(parent, 285, {349: player})) != player:
            raise ValueError("Overlap actor guard changed")
    # Each opcode and operand at these sites was reviewed on the pinned build.
    # Consume the real control-flow stack, even on the indirect return to 336.
    body = data[POINT, "ProcessChangeMap"]
    effects = {106, 128, 336, 491, 605, 751, 765, 830, 895, 942}
    for full, missing, allowed, row, wrapper in product((False, True), repeat=5):
        answers = {10: full, 96: missing, 391: allowed, 737: row, 885: wrapper}
        def route(branches):
            return [pc for pc in walk(body, 0, branches) if pc in effects]
        expected = ([106, 128] if full and missing else
                    [336, 491, 605] + ([751, 765] if row else [942]) if allowed else
                    [336, 830] + ([895] if wrapper else []))
        if route(answers) != expected:
            raise ValueError(f"Unexpected native path {answers}")
        if not (full and missing) and route({**answers, 391: False, 885: False}) != [336, 830]:
            raise ValueError("A held path can dispatch an effect")
    # Negative control. If the fallback ignored the second guard it would
    # dispatch the failure action while both clients were waiting.
    mutation = [{**s, "Token": "EX_Nothing"} if s["StatementIndex"] == 885 else s for s in body]
    if 895 not in walk(mutation, 0, {10: False, 391: False}):
        raise ValueError("Missing fallback counterexample")


if __name__ == "__main__":
    check(read(Path(sys.argv[1])))
    print("Verified player overlap, 32 teleport branch assignments and fallback counterexample.")

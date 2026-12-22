"""Check the private Steam 23765773 teleport graph and reviewed target queries."""
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
import sys


POINT = "BP_jRPG_MapTeleportPoint"
HEART = "BP_EnemyBattle_SireneHeart"
KILL = "BP_LU_Foretell_PropagationOnKill"
PINS = {
    ("BP_EventRoutingSystemComponent", "ExecuteEventFromHandle"):
        "e298ffa2042a67f6eee43d0e434d04151de3da380e5637d8fc9f67ebacfacb28",
    (HEART, "GetNotCharmedHero"): "790d1397cd60a66294de9d2c8484a4228a819677161307f8290684f7d408d8a3",
    (HEART, "AcquireTargetNotCharmed"): "e89d2a91dd1a5e90cacf473154e702a511e26b37b4f92942a5fb1ad8acb25dba",
    (KILL, "ExecuteUbergraph_" + KILL): "9791df71ebd71294c47a34562aedb8fb5cd7d54d0b1e3cafc623e09a10e14b3e",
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
    route_nodes = data["BP_EventRoutingSystemComponent", "ExecuteEventFromHandle"]
    by_pc = {n["StatementIndex"]: n for n in route_nodes}
    for offset in (755, 838):
        call = by_pc[offset]["Expression"]["ContextExpression"]
        key = call["Parameters"][1]
        if (call["Function"]["ObjectName"] != "Class'BlueprintMapLibrary:Map_Find'" or
                key["Variable"]["Property"]["Name"] != "EventHandle" or
                key["Variable"]["Property"]["Type"] != "StructProperty"):
            raise ValueError("Skill lookup no longer uses the complete event handle")
    # Retain the query order and check the native fallbacks. A changed
    # operand also fails the full-body pins above, even at the same offset.
    query = data[HEART, "GetNotCharmedHero"]
    result = next(x for x in query if x["StatementIndex"] == 767)["Expression"]
    cases = result["Cases"]
    if "EX_False" not in str(cases[0]) or "Temp_wildcard" not in str(cases[0]) or (
            "EX_True" not in str(cases[1]) or "GetAllAliveHeroes_Target_Heroes" not in str(cases[1])):
        raise ValueError("Review Sirene's all-charmed fallback")
    acquire = data[HEART, "AcquireTargetNotCharmed"]
    if walk(acquire, 0, {}) != [0, 23, 82, 102, 134, 161]:
        raise ValueError("Review the single draw before Acquire Targets")
    propagate = data[KILL, "ExecuteUbergraph_" + KILL]
    for ready in (False, True):
        reached = walk(propagate, 10, {454: ready})
        if [p for p in reached if p in {515,618,825,888,947,1027}] != (
                [515,618,825,888,947,1027] if ready else []):
            raise ValueError("Review the victim removal or foretell dispatch")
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
    print("Verified skill handle lookups, player overlap, 32 teleport branch assignments, fallback counterexample, Sirene and Foretell target queries.")

"""Check the synchronous jump-counter paths in the private Steam 23765773 cache."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import sys

ACTOR = "BP_jRPG_Character_Battle_Base"
GRAPH = "ExecuteUbergraph_" + ACTOR
MANAGER = "ExecuteUbergraph_AC_jRPG_BattleManager"
OPEN = "BeginJumpCounterAttackWindow"
TRY = "TryTriggerJumpCounterAttack"
STANDARD = "PerformStandardHitOnCharacter"
STATS = "AC_jRPG_CharacterBattleStats"
RECEIVE = "ReceiveDamageFromObject"
BASE = "/Game/jRPGTemplate/Blueprints/"
SOURCES = {k: BASE + "Basics/" + ACTOR for k in (GRAPH, OPEN, TRY, STANDARD)}
SOURCES[MANAGER] = BASE + "Components/AC_jRPG_BattleManager"


def read(cache):
    found = {}
    with (cache / "paths/flows.jsonl").open(encoding="utf-8-sig") as f:
        for row in map(json.loads, f):
            name = row["function"]
            if name in SOURCES and row["package"] == SOURCES[name]:
                if name in found:
                    raise ValueError(f"Duplicate function {name}")
                found[name] = row["code"]
    if found.keys() != SOURCES.keys():
        raise ValueError("Incomplete jump graph")
    with (cache / "engine.jsonl").open(encoding="utf-8-sig") as f:
        owner, = [p for p in map(json.loads, f) if p["path"] == BASE + "Components/" + STATS]
        found[RECEIVE], = [fn for fn in owner["items"] if fn["name"] == RECEIVE and fn["type"] == "Function"]
    return found


def digest(nodes):
    return hashlib.sha256(json.dumps(nodes, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

# Fingerprints bind the fields, helper bodies at call sites and branch layout
# to the inspected game version. They say nothing about native UE4SS callbacks.
PIN = {
    STANDARD: "c5bf0222439937013dc890cf1fa6aa01ba72bac8188be7299d1ece00152ad4d5",
    RECEIVE: "b5295375913d66871c0616c6993a178801b9e0ea28f8b5b52b54396d3b03f9a7",
    OPEN: "5e131886c469c0ae3734b72686019d890d14c2af98c8d477f41f0600cff7a213",
    GRAPH: "b506bc03c62b679c51c85299dd0767c62b351845fe3ae80ceef344fc45a1f885",
    TRY: "4269955bcccef2ce79b77f8303966f82980c2106b55506f3a8b7b91907eaddac",
    MANAGER: "374f608f8c9b76f79f51522f72695a389ed5cc5e1e0afb98ad1bbc344f15d151",
}
EVENTS = {58027:"enable", 58038:"bind", 58057:"successSound", 58150:"hint", 58264:"slow",
          58284:"testAuto", 58327:"attempt", 58371:"scheduleExpiry", 58430:"guardFlag",
          58440:"counterSound", 58486:"disable", 58497:"animate", 58556:"notify",
          59068:"damage", 7355:"clear", 7366:"restore", 7217:"disable"}


def require(cond, what):
    if not cond:
        raise ValueError(what)


def walk(nodes, start, switch):
    positions = {node["StatementIndex"]: i for i, node in enumerate(nodes)}
    pc, stack, events = start, [], []
    for _ in range(64):
        i = positions[pc]
        step = nodes[i]
        if pc in EVENTS:
            events.append(EVENTS[pc])
        op = step["Token"]
        if op == "EX_PushExecutionFlow":
            stack.append(step["PushingAddress"])
        elif op == "EX_Jump":
            pc = step["CodeOffset"]
            continue
        elif op in ("EX_PopExecutionFlow", "EX_PopExecutionFlowIfNot"):
            if op == "EX_PopExecutionFlowIfNot":
                require(pc == {58027:58317, 58430:58430}.get(start), "unexpected guard")
            if op == "EX_PopExecutionFlow" or not switch:
                if not stack:
                    return events
                pc = stack.pop()
                continue
        else:
            require(op in ("EX_Let", "EX_LetBool", "EX_LetObj", "EX_Context", "EX_CallMath",
                           "EX_LocalVirtualFunction", "EX_CallMulticastDelegate"), "unexpected operation")
        pc = nodes[i+1]["StatementIndex"]
    raise ValueError("jump graph did not terminate")


def projection(source):
    nodes = source[GRAPH]
    call = source[STANDARD]
    require([n["StatementIndex"] for n in call[:6]] == [0,19,60,106,125,161] and
            call[1]["Variable"]["ContextExpression"]["Variable"]["Property"]["Name"] == "IsCurrentAttackJumpable" and
            call[1]["Expression"]["Variable"]["Property"]["Name"] == "CanBeJumped" and
            call[5]["ContextExpression"]["Function"] == "ReceiveDamage", "jump eligibility moved")
    damage = source[RECEIVE]["operands"]
    require(damage["12926"] == ["guard", ["context",["local","local_DamageSourceCharacter"],
            ["field","IsCurrentAttackJumpable"]]] and damage["13181"][2][:2] == ["call", OPEN] and
            damage["13485"][2][1] == "Cancel" and damage["13485"][2][2][0] == ["int",3] and
            damage["13569"] == ["assign",["out","DodgeSuccess"],["bool",True]], "jump output changed")
    at = {n["StatementIndex"]: n for n in nodes}
    for fn, start in ((OPEN, 58027), (TRY, 58430)):
        require(source[fn][-3]["Parameters"][0]["Value"] == start, "wrong jump entry")
    manual, = [n for n in source[MANAGER] if n["StatementIndex"] == 13541]
    require(manual["ContextExpression"]["Function"] == TRY and at[58327]["Function"] == TRY,
            "counter path changed")
    guard = "CanDoJumpCounterAttack"
    require(at[58430]["BooleanExpression"]["Variable"]["Property"]["Name"] == guard and
            sorted(pc for pc,n in at.items() if guard in str(n)) == [7217,58027,58430,58486],
            "counter flag changed")
    sound = at[58057]["ContextExpression"]
    require(sound["Function"] == "PlaySoundEventRowHandle_UI" and
            sound["Parameters"][0]["Variable"]["Property"]["Name"] == "SD_JumpSuccess" and
            sound["Parameters"][1]["Token"] == "EX_Self", "wrong opening context")
    expiry = at[58371]["Parameters"][2]["Properties"][0]["Value"]
    require(expiry == 7217 and walk(nodes, expiry, False) == ["disable","clear","restore"], "wrong expiry")
    out = ["import Coop.JumpWindow", "open Coop.JumpWindow"]
    for start, name in [(58027, "beginEvents"), (58430, "tryEvents")]:
        for switch in (False, True):
            trace = walk(nodes, start, switch)
            events = ", ".join("." + tag for tag in trace)
            out.append(f"example : {name} {str(switch).lower()} = [{events}] := by decide")
    return out


def check(cache, output):
    source = read(cache)
    require({k:digest(v) for k,v in source.items()} == PIN, "review changed jump inputs")
    expected = projection(source)
    for pc, change in [
        (58230, lambda n: n.update(PushingAddress=58430)),
        (58430, lambda n: n.update(Token="EX_PopExecutionFlow")),
        (58327, lambda n: n.update(Function="Unknown")),
        (58057, lambda n: n["ContextExpression"]["Parameters"][1].update(Token="EX_NoObject")),
        (58371, lambda n: n["Parameters"][2]["Properties"][0].update(Value=7355)),
        (59249, lambda n: n.update(CodeOffset=7382)),
    ]:
        # Check adversarial changes independently of the digest.
        altered = list(source[GRAPH])
        i, = [i for i,n in enumerate(altered) if n["StatementIndex"] == pc]
        altered[i] = deepcopy(altered[i])
        change(altered[i])
        try:
            trace = projection({**source, GRAPH:altered})
        except ValueError:
            continue
        require(trace != expected, f"missed graph change at {pc}")
    for which in (STANDARD, RECEIVE):
        altered = deepcopy(source[which])
        if which == STANDARD:
            altered[1]["Expression"]["Variable"]["Property"]["Name"] = "Other"
        else:
            altered["operands"]["13569"][2][1] = False
        try:
            projection({**source, which:altered})
        except ValueError:
            continue
        raise ValueError("missed changed jump eligibility or outcome")
    output.write_text("\n".join(expected) + "\n", encoding="utf-8")
    print("Projected four jump paths, checked synchronous eligibility, dodge reporting, expiry and rejected eight mutations.")


if __name__ == "__main__":
    check(Path(sys.argv[1]), Path(sys.argv[2]))

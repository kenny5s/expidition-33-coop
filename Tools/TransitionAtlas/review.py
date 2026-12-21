"""Check the local static inventory and export a private call-site worklist."""
from collections import Counter
import csv
import json
from pathlib import Path
import sys

# Counts are name matches in the reviewed Steam build. A runtime handler can
# cover only a subset of the contexts calling a given function.
GROUPS = {
    "entry": dict(ActionStartBattle=53, StartBattleNEW=6, PlayBattleBeginTransition=3,
                  StartBattle=3, StartBattleTransition=1),
    "exit": dict(StartBattleEndFlow=3, ProcessVictoryEndFlow=1, OnBattleFinished=4),
    "victory": dict(PreStopBattleSystems=4, RollBattleRewards=1, ReceiveBattleRewards=1, OnBattleEndVictory=1),
    "interaction": dict(CanPlayerProcessInteraction=2, OnInteract=0, OnInteractionRequested=28, OnInteractEnd=0),
    "cutscene": dict(TriggerCinematic=25, StartLevelSequence=1),
    "travel": {"Change Map Internal": 2, "ChangeMapByName": 12, "ChangeMapByAssetName": 6,
               "ProcessChangeMap": 2, "ChangeMap": 1, "OpenLevelWithLoadingScreen": 1,
               "OpenLevel": 4, "ClientTravel": 0, "ServerTravel": 0},
    "dispatch": dict(ExecuteGameActionInternal=2, ExecuteGameActionWrapperFromTriggerZone=2,
                     ExecuteGameActionWrapper=150, ExecuteGameAction=5),
    "menu": dict(OpenMainMenu=0),
    "zone": dict(TryExecuteGameActionOnOverlap=2, ExecuteGameActionOnInteract=2,
                 ShouldExecuteGameActionOnInteract=2, ShouldExecuteGameActionOnOverlap=1),
    "camp": dict(ExecuteGameActionOnLevelStart=1, ExecuteGameActionOnGoingToSleep=1),
    "arena": dict(ChangeBattleMap=3),
    "area": dict(ChangeAreaName=1),
    "other": dict(ExecuteGameActionWrapperController=1),
    "debug": dict(SANDFALL_ChangeLevelWithSave=1, SANDFALL_StartBattle=1,
                  StartBattle_FirstStrike=2, StartBattle_Regular=2),
}


def read(path, columns):
    with path.open(encoding="utf-8-sig", newline="") as f:
        for i, row in enumerate(csv.reader(f, delimiter="\t", quoting=csv.QUOTE_NONE), 1):
            if len(row) != columns:
                raise ValueError(f"Malformed {path.name} record {i}")
            yield row


def check_branches(path):
    """Reject a changed call site even when aggregate call counts still match."""
    with path.open(encoding="utf-8-sig") as f:
        code = {(row["package"].split("/")[-1], row["function"]):
                {s["StatementIndex"]: s for s in row["code"]} for row in map(json.loads, f)}
    manager = "AC_jRPG_BattleManager"
    zone = "BP_GameActionTriggerZone"

    def expect(ok, what):
        if not ok:
            raise ValueError(f"Recheck scripted transition boundary {what}")

    def call(script, offset, name):
        node = script[offset]
        target = node.get("ContextExpression", node)["Function"]
        if isinstance(target, dict):
            target = target["ObjectName"].rstrip("'").split(":")[-1]
        expect(target == name, f"{offset} {name}")

    ending = code[manager, "CheckBattleEnd"]
    expect('"PendingResurrects"' in json.dumps(ending[67]) and ending[118]["CodeOffset"] == 265,
           "revivals before empty team checks")
    for offset, result in [(365, 2), (498, 1)]:
        call(ending, offset, "StartBattleEndFlow")
        expect(ending[offset]["Parameters"][0]["Value"] == result, "defeat and victory enums")
    graph = code[manager, "ExecuteUbergraph_" + manager]
    call(graph, 62807, "PreStopBattleSystems")
    expect(graph[62885]["Token"] == "EX_JumpIfNot" and graph[62885]["CodeOffset"] == 62913
           and "DisableCameraEndMovement_" in json.dumps(graph[62885])
           and graph[62908]["CodeOffset"] == 8464, "direct victory bypass")
    for site, duration, resume in [(63182, 0.15, 8495), (8511, 0.2, 8464)]:
        call(graph, site, "Delay")
        args = graph[site]["Parameters"]
        expect(args[1]["Value"] == duration and args[2]["Properties"][0]["Value"] == resume,
               f"victory camera continuation {site}")
    call(graph, 8495, "SetGlobalTimeDilation")
    call(graph, 8464, "OnBattleEndVictory")
    call(graph, 54488, "ProcessVictoryEndFlow")
    rewards = code[manager, "ProcessVictoryEndFlow"]
    for site, name in [(1038, "CreateBattleEndVictoryScreen"), (1061, "RollBattleRewards"),
                       (1111, "ReceiveBattleRewards"), (1134, "TryFlushBattleStateToGameState"),
                       (1148, "UpdateBattleEndVictoryScreen")]:
        call(rewards, site, name)
    for parent, skip, effect, name in [
            ("TryRegisterInteract", 157, 112, "RegisterInteractiveObject"),
            ("ExecuteGameActionOnInteract", 486, 410, "ExecuteGameActionWrapperFromTriggerZone")]:
        body = code[zone, parent]
        call(body, 0, "ShouldExecuteGameActionOnInteract")
        expect(list(body)[:2] == [0, 23] and body[23]["Token"] == "EX_JumpIfNot"
               and body[23]["CodeOffset"] == skip and body[skip]["Token"] == "EX_Return",
               f"{parent} false branch")
        call(body, effect, name)
    request = code[zone, "ExecuteUbergraph_" + zone]
    call(request, 369, "ExecuteGameActionOnInteract")
    expect(request[383]["CodeOffset"] == 184, "interaction audio after inner action")
    call(request, 319, "UnregisterInteractiveObject")
    tower = "BP_Dialog_Frame_CleasTower"
    dialogue = code[tower, "ExecuteUbergraph_" + tower]
    for site, name in [(968, "StartChoice"), (1574, "ComputeBattleParametersByIndex"),
                       (1727, "ActionStartBattle"), (1855, "RefillConsumables"), (2127, "OnBattleVictory"),
                       (2878, "StartRichDialogueLines"), (80, "Action_EndDialogue")]:
        call(dialogue, site, name)
    expect(dialogue[1968]["CodeOffset"] == 2194 and dialogue[2271]["CodeOffset"] == 3807
           and all("WasLastBattleVictory" in json.dumps(dialogue[i]) for i in (1968, 2271))
           and dialogue[2969]["CodeOffset"] == 40, "tower victory line and exit")
    print("Checked prompt, action, resurrection, ordinary and direct victory paths and tower exit")


def review(cache, output):
    check_branches(cache / "paths/flows.jsonl")
    totals = list(read(cache / "paths/totals.tsv", 5))
    packages = {p for p, _, _, bad, status in totals if status == "ok" and bad == "0"}
    sizes = len(totals), len(packages), sum(int(t[2]) for t in totals), sum(t[1] == "True" for t in totals)
    if sizes != (19039, 19039, 59978, 11953):
        raise ValueError(f"Incomplete or changed build. Check package and function totals {sizes}")
    categories = {name: group for group, calls in GROUPS.items() for name in calls}
    rows = []
    counts = Counter()
    for package, fn, offset, target, path, opcode in read(cache / "paths/hits.tsv", 6):
        if package not in packages:
            raise ValueError("Call outside scanned package set")
        if target == "ShouldExecuteGameActionOnOverlap" and (
                not package.endswith("/BP_GameActionTriggerZone") or fn != "TryExecuteGameActionOnOverlap"
                or offset != "0"):
            raise ValueError("Overlap gate used outside reviewed parent. Recheck output handling.")
        if target == "ShouldExecuteGameActionOnInteract" and fn not in (
                "TryRegisterInteract", "ExecuteGameActionOnInteract"):
            raise ValueError("New interaction eligibility caller")
        counts[target] += 1
        if target in categories:
            rows.append((categories[target], target, package, fn, int(offset), opcode, path))
    for group, calls in GROUPS.items():
        for name, expected in calls.items():
            if counts[name] != expected:
                raise ValueError(f"Review changed {name} count {counts[name]} (expected {expected})")
        print(group, sum(calls.values()))
    output.mkdir(parents=True, exist_ok=True)
    with (output / "sites.csv").open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["Group", "Target", "Caller", "Function", "Statement", "Instruction", "Owner"])
        for row in sorted(rows):
            writer.writerow(["'" + str(v) if str(v).startswith(("=", "+", "-", "@")) else v for v in row])
    print(f"{len(rows)} selected static calls in {len(packages)} scanned packages")
    print(f"{len(counts.keys() - categories.keys())} other candidate names remain in hits.tsv")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Expected private cache and report output directories")
    review(Path(sys.argv[1]), Path(sys.argv[2]))

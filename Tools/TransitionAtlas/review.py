"""Check the local static inventory and export a private call-site worklist."""
from collections import Counter
import csv
from pathlib import Path
import sys

# Counts are name matches in the reviewed Steam build. A runtime handler can
# cover only a subset of the contexts calling a given function.
GROUPS = {
    "entry": dict(ActionStartBattle=53, StartBattleNEW=6, PlayBattleBeginTransition=3,
                  StartBattle=3, StartBattleTransition=1),
    "exit": dict(StartBattleEndFlow=3, ProcessVictoryEndFlow=1, OnBattleFinished=4),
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


def review(cache, output):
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

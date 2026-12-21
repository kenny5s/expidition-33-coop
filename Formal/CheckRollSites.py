"""Check the Blueprint assumptions of the critical-roll bridge against local exports."""
import json
from pathlib import Path
import sys


def require(ok, message):
    if not ok:
        raise ValueError("Review critical roll bridge. " + message)


def export(folder, asset):
    data = json.loads((folder / (asset + ".json")).read_text(encoding="utf-8-sig"))
    props = {p["Name"]: p["Type"] for c in data if c["Type"] == "BlueprintGeneratedClass"
             and c["Name"] == asset + "_C" for p in c["ChildProperties"]}
    expected = ({"IsAbsorbedByShield": "BoolProperty"} if asset == "BP_BattleDamages" else
                {"CurrentHP": "DoubleProperty", "CurrentShieldPoints": "IntProperty"})
    for name, kind in expected.items():
        require(props.get(name) == kind, f"Changed hit observation {asset}.{name}")
    return {f["Name"]: {s["StatementIndex"]: s for s in f["ScriptBytecode"]}
            for f in data if f.get("Type") == "Function" and f.get("ScriptBytecode")}


def prop(node):
    return node["Variable"]["Property"]["Name"]


def check(damage, stats):
    receive = stats["ReceiveDamageFromObject"]
    for pc, call in ((6809, "Init"), (6962, "ProcessDealtDamageCriticalHitChance"),
                     (7029, "RollCriticalHit"), (10558, "ApplyActiveModifiers"),
                     (10630, "ApplyCriticalHitModifiers")):
        require(receive[pc]["ContextExpression"]["Function"] == call, f"Changed call at {pc}")
    roll = damage["RollCriticalHit"]
    for stmt, state in ((damage["Init"][865], 2), (roll[665], 3)):
        require(prop(stmt["Variable"]) == "ValueState_CriticalHitRoll" and
                stmt["Expression"] == {"Token": "EX_ByteConst", "Value": state},
                f"Missing value state {state}")
    rng = roll[406]["Expression"]
    require(rng["Function"]["ObjectName"] == "Class'KismetMathLibrary:RandomFloatInRange'" and
            [p["Value"] for p in rng["Parameters"]] == [0, 100] and
            prop(roll[452]["Expression"]) == prop(roll[406]["Variable"]), "Changed native draw")
    for pc in (452, 499, 719):
        v = roll[pc]["Variable"]
        require(v["Token"] == "EX_InstanceVariable" and prop(v) == "CriticalRoll" and
                v["Variable"]["Property"]["Type"] == "DoubleProperty", "Roll storage changed")
    require([roll[pc]["Expression"]["Value"] for pc in (499, 719)] == [0, 100],
            "Forced roll endpoints changed")
    require(roll[527]["Expression"]["Function"]["ObjectName"] == "Class'KismetMathLibrary:Not_PreBool'" and
            prop(roll[527]["Expression"]["Parameters"][0]) == "IsCriticalHit" and
            prop(roll[556]["BooleanExpression"]) == prop(roll[527]["Variable"]) and
            roll[556]["Token"] == "EX_JumpIfNot" and roll[556]["CodeOffset"] == 665,
            "Preset critical bypass changed")
    sites = {(name, pc) for name, body in damage.items() for pc, stmt in body.items()
             if stmt.get("Function") == "GetCriticalRollToBeat"}
    require(sites == {("RollCriticalHit", 570), ("ApplyCriticalHitModifiers", 376),
                      ("ApplyCriticalHitModifiers", 1553)}, "Threshold getter call sites changed")
    require([pc for pc in roll if 556 <= pc <= 665] == [556, 570, 593, 631, 665],
            "Unexpected operation around comparison")
    expr = roll[593]["Expression"]
    draw, threshold = expr["Parameters"]
    require(expr["Function"]["ObjectName"] == "Class'KismetMathLibrary:LessEqual_DoubleDouble'" and
            draw["Token"] == "EX_InstanceVariable" and prop(draw) == "CriticalRoll" and
            prop(threshold) == prop(roll[570]["Parameters"][0]) and
            roll[631]["Function"] == "SetIsCriticalHit" and
            prop(roll[631]["Parameters"][0]) == prop(roll[593]["Variable"]),
            "Engine no longer compares the live property with the getter output")


if __name__ == "__main__":
    root = Path(sys.argv[1])
    check(export(root, "BP_BattleDamages"), export(root, "AC_jRPG_CharacterBattleStats"))
    print("Verified critical roll storage, forced endpoints, getter sites, comparison, lock and hit fields.")

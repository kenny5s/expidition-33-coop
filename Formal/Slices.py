"""Lower selected local Blueprint expressions into small data-only operand slices.

Never walk backward across a block boundary, a graph entry or an unknown
side effect. Unknown inputs are explicit. A parameter is evidence of a value
at a call site, not evidence that the call is reached or succeeds.
"""
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path
import sys

PURE = {
    "Not_PreBool": ("neg", 1), "BooleanAND": ("both", 2), "BooleanOR": ("either", 2),
    "EqualEqual_BoolBool": ("eqBool", 2), "NotEqual_BoolBool": ("neBool", 2),
    "EqualEqual_IntInt": ("eqInt", 2), "NotEqual_IntInt": ("neInt", 2),
    "Less_IntInt": ("ltInt", 2), "LessEqual_IntInt": ("leInt", 2),
    "Greater_IntInt": ("gtInt", 2), "GreaterEqual_IntInt": ("geInt", 2),
    "Add_IntInt": ("add", 2), "Subtract_IntInt": ("sub", 2), "Multiply_IntInt": ("mul", 2),
    "Array_Length": ("length", 1), "Array_IsEmpty": ("empty", 1),
    "Array_IsNotEmpty": ("nonempty", 1), "FTrunc": ("trunc", 1),
}
TABLES = {"DT_Balancing_" + family: family for family in
          ("Luminas", "MainCharacterSkills", "EnemySkills", "BattleDifficultySettings")}
# Each operand retains its argument position, including symbolic or opaque
# values. Do not assume that the first argument always means damage.
EFFECTS = frozenset("""
GainAP RecoverHP AddShieldPoints TryConsumeShieldPoints AddBreakBarDamagePercentage
ChangeGradientGauge Resurrect SetDead SetHP ReceiveDamage DealDamages AddMeterFromSkill
SetPreventDeath AddDamageModifier AddFinalDamageMultiplier AddStraightDamageAsMaxHPPercent
AddStraightDamageFlat SetCurrentBreakBarDamage ApplyStandardStatusEffect ApplyStandardStatusEffectOnTarget
StartCounterableMove PerformStandardHit PerformStandardHitOnCharacter TryPerformBreakStun
AddBuff ActivateBuff ApplyBuff SetAsDeathtouch SetIgnoreShields SetBreakBarDamagePercentage
ChangeCharge SwitchStance AddSunCharges AddMoonCharges
""".split())
LIMIT = 128


def atom(op, pc, data=""):
    return dict(op=op, data=str(data), pc=pc)


def call_of(expr):
    while expr[0] == "context":
        expr = expr[2]
    return expr if expr[0] == "call" else None


def compile_value(expr, pc, env):
    tag, *args = expr
    if tag == "local" and args[0] in env:
        return env[args[0]]
    if tag in {"local", "out", "field"} and args[0]:
        return [atom("input", pc, tag + ":" + args[0])]
    if tag == "bool":
        return [atom("flag", pc, str(args[0]).lower())]
    if tag in ("int", "decimal"):
        return [atom("integer" if tag == "int" else "decimal", pc, args[0])]
    if (tag == "member" and args[0].startswith("FloatValue_") and args[1][0] == "local"):
        row = env.get(("row", args[1][1]))
        if row is not None:
            return row
    # Kismet array helpers are emitted as calls through the class object.
    # Never unwrap a dynamic receiver or any other context.
    if (tag == "context" and args[0] == ["unknown", "EX_ObjectConst"]
            and args[1][0] == "call" and args[1][1] in ("Array_IsEmpty", "Array_IsNotEmpty", "Array_Length")):
        return compile_value(args[1], pc, env)
    if tag == "call" and args[0] in PURE:
        name, values = args
        op, arity = PURE[name]
        if len(values) == arity:
            code = [a for value in values for a in compile_value(value, pc, env)]
            if len(code) < LIMIT:
                return code + [atom(op, pc)]
    return [atom("unknown", pc, str(args[0]) if tag == "call" else tag)]


def read_row(call, settings):
    if call and call[1] == "GetDataTableRowFromName" and len(call[2]) == 3:
        table, name, dest = call[2]
        if table[0] == "table" and name[0] == "name" and dest[0] == "local" and dest[1]:
            key = TABLES.get(table[1]), name[1]
            if key in settings:
                return dest[1], settings[key]
    return None


def sites(fn, script, entries, settings):
    env = {}
    operands = script["operands"]
    starts = set(entries) | {s[2] for s in script["steps"] if s[2] is not None}
    for pc, op, _, _, calls, _, _ in script["steps"]:
        if pc in starts:
            env.clear()
        x = operands.get(str(pc), ["unknown"])
        if op in ("JumpIfNot", "PopExecutionFlowIfNot"):
            if x[0] != "guard":
                raise ValueError("Missing guard expression, regenerate scanner data")
            yield dict(fn=fn, pc=pc, name="guard", position=0, code=compile_value(x[1], pc, env))
        call = call_of(x[2] if x[0] == "assign" else x)
        if call and call[1] in EFFECTS:
            for pos, arg in enumerate(call[2]):
                yield dict(fn=fn, pc=pc, name=call[1], position=pos, code=compile_value(arg, pc, env))
        row = read_row(call, settings)
        if row is not None:
            env.clear()
            env["row", row[0]] = [atom("setting", pc, row[1])]
        elif x[0] == "assign" and x[1][0] == "local" and x[1][1]:
            slot = x[1][1]
            code = compile_value(x[2], pc, env)
            if any(name not in PURE for name in calls):
                env.clear()
            env.pop(("row", slot), None)
            env[slot] = code
        else:
            env.clear()


def export(raw, flow, catalog, output, report):
    library = json.loads(flow.read_text(encoding="utf-8"))
    rows = json.loads(catalog.read_text(encoding="utf-8"))["settings"]
    settings = {(r["family"], r["key"]): i for i, r in enumerate(rows)}
    indexes = {(f["owner"], f["name"]): i for i, f in enumerate(library)}
    if len(indexes) != len(library) or len(settings) != len(rows):
        raise ValueError("Ambiguous function or setting reference")
    entries = defaultdict(set)
    for f in library:
        for s in f["body"]:
            if e := s["graph"]:
                entries[e["fn"]].add(library[e["fn"]]["body"][e["index"]]["pc"])
    result, seen = [], set()
    for group in ("actors", "engine", "actions", "passives"):
        with (raw / (group + ".jsonl")).open(encoding="utf-8-sig") as stream:
            for line in stream:
                obj = json.loads(line)
                owner = obj["path"].rsplit("/", 1)[-1]
                for f in obj["items"]:
                    if f["type"] != "Function":
                        continue
                    idx = indexes[owner, f["name"]]
                    if idx in seen or "operands" not in f:
                        raise ValueError("Duplicate function or missing operands, rerun Mine.ps1")
                    seen.add(idx)
                    result.extend(sites(idx, f, entries[idx], settings))
    counts = Counter(s["name"] for s in result)
    if len(seen) != len(library) or counts["guard"] != 12666:
        raise ValueError("Function or guard coverage changed, review the build")
    output.write_text(json.dumps(result, separators=(",", ":")), encoding="utf-8")
    report.parent.mkdir(exist_ok=True, parents=True)
    with report.open("w", encoding="utf-8", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["owner", "function", "pc", "consumer", "position", "source", "expression"])
        for s in result:
            f = library[s["fn"]]
            ops = {a["op"] for a in s["code"]}
            source = "opaque" if "unknown" in ops else "host input" if "input" in ops else "static"
            formula = []
            for a in s["code"]:
                value = a["data"]
                if a["op"] == "setting":
                    row = rows[int(value)]
                    value = row["family"] + "/" + row["key"] + "=" + row["decimal"]
                formula.append(a["op"] + ("(" + value + ")" if value else ""))
            writer.writerow([f["owner"], f["name"], s["pc"], s["name"], s["position"], source, " ".join(formula)])
    print(f"Collected {counts['guard']} conditions and {len(result)-counts['guard']} effect arguments")


if __name__ == "__main__":
    export(*map(Path, sys.argv[1:]))

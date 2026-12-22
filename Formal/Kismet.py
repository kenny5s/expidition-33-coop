"""Extract private Kismet control-flow slices and produce Lean certificates.

Only fixed identifiers from the reviewed projection, natural numbers and
closed enum tags enter the generated file. Never emit source from a game
string. All exports and generated programs stay in the local cache.
"""
import hashlib
import json
from pathlib import Path
import sys
from collections import deque

CONFIRM = "ConfirmTarget"
REQUEST = "RequestActionExecution"
PARENT = "Try Activate Skill Combo"
ACTIVATE = "TryActivate"
EFFECT = "OnSkillEffectReached"
TURN = "OnPlayerCharacterTurnStart"
FORCED = "TryProcessForcedSkill"
COMPONENT = "/Game/jRPGTemplate/Blueprints/Components/"
ENGINE = {
    TURN: (COMPONENT + "AC_jRPG_BattleManager", "bf16c36760da5acbdbb7a071777907b2ebf871de743b7497587c943f3a14edd0"),
    FORCED: (COMPONENT + "AC_jRPG_CharacterBattleStats", "41881987dd76e6bba5d870d641718269df3c8ef349b25f13865fdd48ba158692"),
}
SOURCES = {
    EFFECT: ("/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline",
             "79ce0689b4531727f86798e304bec960ef72c07be8d70f50490ce6431fbc2b71"),
    CONFIRM: (COMPONENT + "AC_jRPG_TargetingManager", "589c63da72b32c8a4aecc8c3aa7958096260b742c7be9dee85903a3eb4c32d99"),
    REQUEST: (COMPONENT + "AC_jRPG_BattleManager", "a10c7f16f752cfe93e044fd4bff758848bf3d7df62d6339134f1ab4cd4320637"),
    PARENT: ("/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base",
             "b96138f5c00de9ae28f9e37719a15ec8aac23b802564a6b4c03e558ef8e4eed1"),
    ACTIVATE: ("/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline",
               "d38833e17cc32e7e77c79bc84398da934c62a3a88d3092724748830971e53a70"),
}

# Steam 23765773. These are effect sites, never a list of control edges.
# In particular ConfirmTarget pops backwards into RequestActionExecution.
EFFECTS = {
    TURN: {10: "checkAuto", 352: "choose", 413: "randomHero", 511: "targets", 646: "autoAttack", 733: "randomEnemy"},
    FORCED: {538: "targets", 727: "forceSkill"},
    CONFIRM: {2015: "validate", 1863: "confirmed"},
    REQUEST: {387: "targets", 656: "execute"},
    PARENT: {103: "readTimeline", 1017: "remember", 1136: "notify", 1348: "interrupt"},
    EFFECT: {2025: "diagnostic", 2046: "activate"},
    ACTIVATE: {848: "setSuccess", 859: "askPerfect", 917: "setPerfect",
               954: "successFalse", 965: "perfectFalse", 981: "closeWindow",
               992: "successFalse", 1003: "perfectFalse", 1019: "successTrue", 1030: "perfectFromTest"},
}
CALLS = {(CONFIRM, 1743): ("request", REQUEST), (PARENT, 245): ("attempt", ACTIVATE),
         (TURN, 246): ("checkForced", FORCED)}
TESTS = {
    (TURN, 78): "auto", (TURN, 186): "otherThanTeamOne", (TURN, 231): "otherThanTeamTwo",
    (TURN, 342): "allowChoice", (FORCED, 40): "forced",
    (EFFECT, 420): "windowOpen",
    # Output of Not_PreBool(Validated). CanGetInput reads the very same
    # timeline selected by Array_Get(..., 0) for TryActivate.
    (CONFIRM, 2085): "rejected", (PARENT, 158): "input", (PARENT, 1221): "successful",
    (ACTIVATE, 753): "fresh", (ACTIVATE, 834): "successful", (ACTIVATE, 907): "perfect",
}
# A direct jump into the middle of an expression slice would invalidate
# the branch interpretation. Only accept the reviewed block boundaries.
DESTINATIONS = {
    TURN: {246, 367, 491, 687, 816},
    FORCED: {825, 836},
    EFFECT: {420, 2046, 2083, 2095},
    CONFIRM: {154, 1323, 1379, 1672, 1789, 1863, 1883, 2206, 2290, 2364},
    REQUEST: {51, 387, 620, 711, 785},
    PARENT: {1017, 1348, 1475},
    ACTIVATE: {954, 981, 1019, 1049},
}
PLAIN = {"EX_Let", "EX_LetBool", "EX_LetObj", "EX_Context", "EX_CallMath", "EX_SetArray",
         "EX_LocalVirtualFunction", "EX_CallMulticastDelegate"}


def fingerprint(nodes):
    # Ignore direct control destinations here. These are decoded and verified
    # independently, including every push target, even for backwards jumps.
    image = [{k:v for k,v in n.items() if k not in ("CodeOffset", "PushingAddress", "ObjectPath")}
             for n in nodes]
    return hashlib.sha256(json.dumps(image, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def load(cache):
    result = {}
    with (cache / "paths/flows.jsonl").open(encoding="utf-8-sig") as f:
        for row in map(json.loads, f):
            fn = row["function"]
            if fn in SOURCES and row["package"] == SOURCES[fn][0]:
                if fn in result:
                    raise ValueError(f"Duplicate export {fn}")
                result[fn] = row["code"]
    if result.keys() != SOURCES.keys():
        raise ValueError("Refresh the private TransitionAtlas cache before checking Kismet")
    # CombatAtlas retains the manager's turn-start and stats component
    # as compact statement lists. Pin the full operands before conversion.
    with (cache / "engine.jsonl").open(encoding="utf-8-sig") as f:
        for package in map(json.loads, f):
            for fn, (name, digest) in ENGINE.items():
                if package["path"] != name:
                    continue
                [body] = [v for v in package["items"] if v.get("name") == fn and v.get("type") == "Function"]
                actual = hashlib.sha256(json.dumps(body, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
                if fn in result or actual != digest:
                    raise ValueError(f"Changed turn script {fn}")
                result[fn] = [{"StatementIndex": pc, "Token": "EX_"+t,
                               "PushingAddress" if t=="PushExecutionFlow" else "CodeOffset": dest}
                              for pc, t, dest, *_ in body["steps"]]
    if result.keys() != SOURCES.keys() | ENGINE.keys():
        raise ValueError("Incomplete CombatAtlas cache")
    return result


def project(functions, pair):
    """Collapse unobserved straight-line operations. Preserve every control token."""
    positions, blocks = {}, []
    for fn in pair:
        nodes = functions[fn]
        if fn in SOURCES and fingerprint(nodes) != SOURCES[fn][1]:
            raise ValueError(f"Changed instruction or operand in {fn}. Review before projecting.")
        for n in nodes:
            pc, op = n["StatementIndex"], n["Token"]
            positions[fn, pc] = len(blocks)
            if op in PLAIN and pc not in EFFECTS[fn] and (fn, pc) not in CALLS:
                continue
            if op != "EX_EndOfScript":
                blocks.append((fn, pc, n))

    program = []
    for i, (fn, pc, n) in enumerate(blocks):
        def destination(field):
            offset = n[field]
            if type(offset) is not int or offset not in DESTINATIONS[fn]:
                raise ValueError(f"Unreviewed block destination at {fn}/{pc}")
            return positions[fn, offset]

        token = n["Token"]
        if pc in EFFECTS[fn]:
            op = ("emit", EFFECTS[fn][pc], i+1)
        elif (fn, pc) in CALLS:
            event, body = CALLS[fn, pc]
            op = ("invoke", event, positions[body, 0], i+1)
        elif token == "EX_Jump":
            op = ("jump", destination("CodeOffset"))
        elif token == "EX_JumpIfNot":
            op = ("branch", TESTS.get((fn, pc), "either"), i+1, destination("CodeOffset"))
        elif token == "EX_PushExecutionFlow":
            op = ("push", destination("PushingAddress"), i+1)
        elif token == "EX_PopExecutionFlow":
            op = ("pop",)
        elif token == "EX_PopExecutionFlowIfNot":
            op = ("popUnless", TESTS.get((fn, pc), "either"), i+1)
        elif token == "EX_Return":
            op = ("ret",)
        else:
            raise ValueError(f"Unknown opcode at {fn}/{pc}")
        program.append(op)
    return program, [(fn, pc) for fn, pc, _ in blocks]


CASES = {
    "regular": ("turn .regular", "checkAuto checkForced choose"),
    "heroes": ("turn .heroes", "checkAuto randomHero targets autoAttack"),
    "enemies": ("turn .enemies", "checkAuto randomEnemy targets autoAttack"),
    "forcedOnly": ("turn .forcedOnly", "checkAuto checkForced targets forceSkill"),
    "forcedThenChoose": ("turn .forcedThenChoose", "checkAuto checkForced targets forceSkill choose"),
    "denied": ("pick false", "validate"),
    "allowed": ("pick true", "validate request targets execute confirmed"),
    "quiet": ("attack .expired", "readTimeline"),
    "miss": ("attack .failedPress", "readTimeline attempt closeWindow successFalse perfectFalse remember notify interrupt"),
    "ordinary": ("attack .success", "readTimeline attempt setSuccess askPerfect successTrue perfectFromTest remember notify"),
    "perfect": ("attack .perfect", "readTimeline attempt setSuccess askPerfect setPerfect successTrue perfectFromTest remember notify"),
    "openWindow": ("effect true", "diagnostic activate"),
    "shutWindow": ("effect false", "activate"),
}


def successors(op, point, case):
    _, stack, caller, trace = point
    kind, *args = op
    if kind == "emit":
        yield args[1], stack, caller, trace+(args[0],)
    elif kind == "invoke":
        if caller is not None:
            raise ValueError("Unreviewed recursive dispatch")
        yield args[1], (), (args[2], stack), trace+(args[0],)
    elif kind == "ret":
        if caller:
            yield caller[0], caller[1], None, trace
    elif kind == "push":
        yield args[1], (args[0],)+stack, caller, trace
    elif kind == "jump":
        yield args[0], stack, caller, trace
    elif kind in ("pop", "popUnless", "branch"):
        cond = False if kind == "pop" else {
            "either": None, "rejected": case == "denied", "input": case != "quiet", "fresh": True,
            "successful": case in ("ordinary", "perfect"), "perfect": case == "perfect",
            "windowOpen": case == "openWindow", "auto": case in ("heroes","enemies"),
            "otherThanTeamOne": case != "heroes", "otherThanTeamTwo": case != "enemies",
            "forced": case in ("forcedOnly", "forcedThenChoose"), "allowChoice": case != "forcedOnly"
        }[args[0]]
        if cond is not False:
            yield args[1], stack, caller, trace
        if cond is not True:
            if kind == "branch":
                yield args[2], stack, caller, trace
            elif stack:
                yield stack[0], stack[1:], caller, trace
            else:
                raise ValueError("Flow stack underflow")
    else:
        raise ValueError("Unreviewed instruction")


def explore(program, locations, case):
    """Produce an untrusted inductive cover and one non-vacuous return path."""
    want = tuple(CASES[case][1].split())
    start = (0, (), None, ())
    previous, queue, witness = {start: None}, deque([start]), None
    while queue:
        point = queue.popleft()
        pc, stack, caller, trace = point
        if len(previous) > 2048 or len(stack) > 32:
            raise ValueError("Projection exceeds the reviewed stack or state limit")
        op = program[pc]
        end = op == ("ret",) and caller is None
        if trace != want[:len(trace)] or end and trace and trace != want:
            path, p = [], point
            while p is not None:
                path.append(str(locations[p[0]][1]))
                p = previous[p]
            raise ValueError(f"{case}: unexpected effects {trace} via {' -> '.join(reversed(path))}")
        if end and trace == want and witness is None:
            witness, p = [], point
            while p != start:
                witness.append(p)
                p = previous[p]
            witness.reverse()
        for q in successors(op, point, case):
            if q not in previous:
                previous[q] = point
                queue.append(q)
    if witness is None:
        raise ValueError(f"{case}: no complete execution")
    return list(previous), witness


def items(values):
    return "[" + ",".join(values) + "]"


def point_literal(point):
    pc, stack, saved, events = point
    caller = "none" if saved is None else f"some ({saved[0]}, {list(saved[1])})"
    return f"⟨{pc}, {list(stack)}, {caller}, {items('.'+e for e in events)}⟩"


def operations(program):
    return items("." + " ".join(str(a) if isinstance(a, int) else ("." if i else "")+a
                               for i,a in enumerate(op)) for op in program)


def emit(functions, output):
    lines = ["import Coop.Kismet", "open Coop.Kismet", "set_option maxRecDepth 8192",
             "set_option maxHeartbeats 5000000"]
    for tag, pair, cases in [("pickCode", (CONFIRM, REQUEST), ("denied", "allowed")),
                             ("comboCode", (PARENT, ACTIVATE), ("quiet", "miss", "ordinary", "perfect")),
                             ("effectCode", (EFFECT,), ("openWindow", "shutWindow")),
                             ("turnCode", (TURN, FORCED),
                              ("regular", "heroes", "enemies", "forcedOnly", "forcedThenChoose"))]:
        program, locations = project(functions, pair)
        lines.append(f"def {tag} : List Op := {operations(program)}")
        for case in cases:
            cover, path = explore(program, locations, case)
            print(f"{case}: {len(cover)} states, complete path of {len(path)} transitions")
            scene = "(."+CASES[case][0]+")"
            points = items(point_literal(p) for p in cover)
            steps = items(point_literal(p) for p in path)
            lines.extend([f"def {case}Cover : List Point := {points}",
                          f"def {case}Path : List Point := {steps}",
                          f"theorem {case}Closed : closed {tag} {scene} {case}Cover = true := by decide +kernel",
                          f"theorem {case}Runs : follows {tag} {scene} start {case}Path = true := by decide +kernel"])
            if tag == "turnCode" and case != "regular":
                lines.append(f"""theorem {case}Bypass :
    ∃ s, Reach turnCode {scene} s ∧ returns turnCode s = true ∧ .validate ∉ s.trace ∧
      (.autoAttack ∈ s.trace ∨ .forceSkill ∈ s.trace) :=
  bypasses_confirmation (kind := .{case}) (by decide) {case}Runs""")
        if tag == "pickCode":
            # The kernel must reject a refused target redirected to the
            # original request, an incomplete cover and a truncated path.
            refusal = locations.index((CONFIRM, 2201))
            request = locations.index((CONFIRM, 1743))
            lines.extend([
                f"example : closed (pickCode.set {refusal} (.jump {request})) (.pick false) deniedCover = false := by decide +kernel",
                "example : closed pickCode (.pick true) (allowedCover.take 2) = false := by decide +kernel",
                "example : follows pickCode (.pick true) start (allowedPath.take 2) = false := by decide +kernel"])
        if tag == "comboCode":
            gate = locations.index((PARENT, 158))
            attempt = locations.index((PARENT, 245))
            lines.append(f"example : closed (comboCode.set {gate} (.jump {attempt})) (.attack .expired) quietCover = false := by decide +kernel")
    lines.append("""open Coop

theorem extractedSelection (side fresh same eligible : Bool) (a b : Transitions.Report)
    (serial first now stamp : Nat) (s : Point)
    (run : Reach pickCode (selection side fresh same eligible a b serial first now stamp) s)
    (effect : .execute ∈ s.trace ∨ .request ∈ s.trace ∨ .targets ∈ s.trace ∨ .confirmed ∈ s.trace) :
    eligible = true ∧ same = true ∧ a.serial = serial ∧ Transitions.current first now stamp = true ∧
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    ((side = true ∧ a.phase = .committed ∧ b.phase = .applied) ∨
     (side = false ∧ a.phase = .applied ∧ b.phase = .verified)) := by
  have checked : ∃ cover,
      closed pickCode (selection side fresh same eligible a b serial first now stamp) cover = true := by
    unfold selection
    cases eligible && CombatChoice.fire side fresh same a b serial first now stamp with
    | false => exact ⟨deniedCover, deniedClosed⟩
    | true => exact ⟨allowedCover, allowedClosed⟩
  obtain ⟨cover, cert⟩ := checked
  exact execute_requires_verification side fresh same eligible a b serial first now stamp
    pickCode cover s cert run effect

theorem extractedBlocked (s : Point) (run : Reach comboCode (.attack .expired) s) :
    .attempt ∉ s.trace ∧ .notify ∉ s.trace ∧ .interrupt ∉ s.trace :=
  no_follower_press comboCode quietCover s quietClosed run

theorem extractedGrade (g : CombatChoice.Grade) (s : Point)
    (run : Reach comboCode (.attack g) s)
    (done : returns comboCode s = true) (seen : .notify ∈ s.trace) :
    (.setPerfect ∈ s.trace ↔ g = .perfect) ∧
    (.interrupt ∈ s.trace ↔ g = .failedPress) ∧ s.trace.count .notify = 1 := by
  cases g with
  | perfect => exact returned_grade perfectClosed run done seen
  | success => exact returned_grade ordinaryClosed run done seen
  | failedPress => exact returned_grade missClosed run done seen
  | expired => exact returned_grade quietClosed run done seen

theorem windowCounterexample :
    ∃ t, Reach effectCode (.effect true) t ∧ returns effectCode t = true ∧
        t.trace = [.diagnostic, .activate] := open_window_can_activate openWindowRuns
""")
    output.write_text("\n".join(lines)+"\n", encoding="utf-8")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Expected private atlas cache and output .lean path")
    emit(load(Path(sys.argv[1])), Path(sys.argv[2]))

"""Adversarial checks on in-memory copies of the two private atlas slices."""
from copy import deepcopy
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import sys

spec = spec_from_file_location("kismet_slice", Path(__file__).with_name("Kismet.py"))
k = module_from_spec(spec)
sys.dont_write_bytecode = True
spec.loader.exec_module(k)


def check(cache):
    source = k.load(cache)
    target = (k.CONFIRM, k.REQUEST)
    combo = (k.PARENT, k.ACTIVATE)
    turn = (k.TURN, k.FORCED)
    count = 0

    def reject(pair, case, function, pc, change, reason):
        nonlocal count
        altered = {**source, function: deepcopy(source[function])}
        [node] = [item for item in altered[function] if item["StatementIndex"] == pc]
        change(node)
        try:
            k.explore(*k.project(altered, pair), case)
        except ValueError as error:
            if reason not in str(error):
                raise
            count += 1
        else:
            raise ValueError(f"Undetected bypass {case} at {function}/{pc}")

    # Changes to destinations use real instruction boundaries, so these
    # failures must come from the control proof and not an operand pin.
    for pair, case, fn, pc, dst in [
        (target, "denied", k.CONFIRM, 2201, 1672),        # jump on refusal
        (target, "denied", k.CONFIRM, 1476, 1672),        # bypass validation
        (target, "allowed", k.CONFIRM, 1328, 1863),       # notify before dispatch
        (target, "allowed", k.CONFIRM, 1323, 1672),       # repeat execution
        (target, "allowed", k.REQUEST, 458, 785),         # drop actual execution
        (target, "allowed", k.CONFIRM, 2085, 2364),       # never execute
        (combo, "quiet", k.PARENT, 0, 1348),             # failed callback on expiry
        (combo, "miss", k.ACTIVATE, 834, 1019),           # promote failure
        (combo, "ordinary", k.ACTIVATE, 902, 954),        # reject ordinary success
        (combo, "perfect", k.PARENT, 726, 1348),          # skip feedback
        (turn, "regular", k.TURN, 5, 367),                # redirect normal turn
        (turn, "regular", k.TURN, 0, 687),                # attack after menu
        (turn, "holdAuto", k.TURN, 5, 367),              # attack after team veto
        (turn, "holdSkill", k.TURN, 0, 687),             # attack after queue veto
        ((k.TICK,), "holdClock", k.TICK, 0, 4261),       # remove a held key
        ((k.TICK,), "dueClock", k.TICK, 550, 4336),      # skip removal after dispatch
        ((k.EFFECT,), "openWindow", k.EFFECT, 10, 2095)  # hide effect after warning
    ]:
        def redirect(node):
            node["PushingAddress" if node["Token"] == "EX_PushExecutionFlow" else "CodeOffset"] = dst
        reject(pair, case, fn, pc, redirect, "unexpected effects")

    def jump_into_operand(n):
        n["CodeOffset"] = 2056
    reject(target, "denied", k.CONFIRM, 2201, jump_into_operand, "Unreviewed block")
    for pair, case, fn, pc, key in [
        (target, "denied", k.CONFIRM, 2085, "BooleanExpression"),
        (target, "allowed", k.REQUEST, 656, "ContextExpression"),
        (combo, "quiet", k.PARENT, 158, "BooleanExpression"),
        (combo, "perfect", k.ACTIVATE, 1030, "Expression"),
        (combo, "perfect", k.PARENT, 1136, "ContextExpression"),
        ((k.TICK,), "holdClock", k.TICK, 381, "Expression"),
        ((k.TICK,), "holdClock", k.TICK, 457, "BooleanExpression"),
    ]:
        reject(pair, case, fn, pc, lambda n: n.update({key: {"Token": "EX_True"}}), "Changed instruction")

    # No permissive fallback on an absent timeline, missing stack or bad call.
    try:
        k.explore([("pop",)], [("bad", 0)], "quiet")
    except ValueError as error:
        if "underflow" not in str(error):
            raise
        count += 1
    else:
        raise ValueError("Undetected stack underflow")
    print(f"Rejected {count} altered Kismet paths, operands and stack errors")


if __name__ == "__main__":
    check(Path(sys.argv[1]))

"""Check the effect return edge on build 23765773 using private Kismet exports."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import sys

ACTOR = "/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base"
NAME = "ActivateActionEffect"


def check(fn):
    steps = [s[:3] for s in fn["steps"] if 1313 <= s[0] <= 1536]
    op = fn["operands"]
    counter = ["field", "CurrentActionEffectNumber"]
    previous = ["local", "CallFunc_Add_IntInt_ReturnValue"]
    tmp = ["local", "Temp_int_Variable"]
    if not (op["1261"][2][:2] == ["call", "EqualEqual_ObjectObject"] and
            op["1261"][2][2] == [["self"], ["context", ["local", "CallFunc_GetComponentByClass_ReturnValue"],
                                     ["field", "CurrentCharacter"]]] and
            op["1313"] == ["guard", op["1261"][1]] and
            steps == [[1313,"JumpIfNot",1541], [1327,"LetObj",None], [1353,"LetObj",None],
                      [1404,"Context",None], [1440,"Let",None], [1482,"Let",None],
                      [1509,"Let",None], [1536,"Jump",2365]] and
            op["1404"] == ["context", ["local", "CallFunc_GetComponentByClass_ReturnValue_1"],
                           ["call", NAME, []]] and
            op["1440"] == ["assign", previous, ["call", "Add_IntInt", [counter, ["int", 1]]]] and
            op["1482"] == ["assign", tmp, previous] and op["1509"] == ["assign", counter, tmp]):
        raise ValueError("Unexpected action dispatch or effect increment")


def main(root):
    with (root / "engine.jsonl").open(encoding="utf-8-sig") as fp:
        pkg, = [row for row in map(json.loads, fp) if row["path"] == ACTOR]
    fn, = [item for item in pkg["items"] if item["type"] == "Function" and item["name"] == NAME]
    digest = hashlib.sha256(json.dumps(fn, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    if digest != "3efcb4661581943cb1cb045a91cbde4d721a64a57035a3b0d0c371e99e6b7443":
        raise ValueError("Review the updated ActivateActionEffect graph")
    check(fn)
    for pc in ("1261", "1313", "1404", "1440", "1482", "1509"):
        bad = deepcopy(fn)
        bad["operands"][pc][-1] = ["int", 2]
        try:
            check(bad)
        except ValueError:
            continue
        raise ValueError("Undetected mutation at " + pc)
    print("Checked owner, synchronous action dispatch, one post-return increment and six negative controls.")


if __name__ == "__main__":
    main(Path(sys.argv[1]))

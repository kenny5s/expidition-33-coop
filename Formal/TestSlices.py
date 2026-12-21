"""Synthetic checks for data-flow boundaries. Requires no game or atlas."""
from decimal import Decimal
from pathlib import Path
import runpy
import unittest

decoder = runpy.run_path(str(Path(__file__).with_name("Slices.py")))
encoder = runpy.run_path(str(Path(__file__).with_name("Encode.py")))
sites = decoder["sites"]
compile_value = decoder["compile_value"]


def local(name):
    return ["local", name]


def call(name, *args):
    return ["call", name, list(args)]


def collect(rows, entries=()):
    script = {"steps": [], "operands": {}}
    for pc, op, dest, expr, calls in rows:
        script["steps"].append([pc, op, dest, None, calls, [], []])
        script["operands"][str(pc)] = expr
    return list(sites(0, script, entries, {("Luminas", "Example"): 23}))


class Slices(unittest.TestCase):
    def test_compare_and_combine(self):
        rows = [
            (0, "LetBool", None, ["assign", local("x"), call("Less_IntInt", local("turn"), ["int", 3])],
             ["Less_IntInt"]),
            (4, "LetBool", None, ["assign", local("y"), call("BooleanOR", local("x"), ["bool", False])],
             ["BooleanOR"]),
            (9, "JumpIfNot", 21, ["guard", local("y")], []),
        ]
        result, = collect(rows)
        self.assertEqual([a["op"] for a in result["code"]], ["input", "integer", "ltInt", "flag", "either"])
        self.assertEqual(result["code"][0]["pc"], 0)
        self.assertEqual(collect(rows, [4])[0]["code"][0]["data"], "local:x")
        self.assertEqual(collect(rows, [9])[0]["code"][0]["data"], "local:y")

    def test_no_stale_expression(self):
        bind = (5, "Let", None, ["assign", local("x"), ["int", 4]], [])
        hit = (20, "Context", None, call("GainAP", local("x")), ["GainAP"])
        for barrier in [(7, "Jump", 20, ["unknown"], []),
                        (7, "Context", None, call("ExternalWrite"), ["ExternalWrite"]),
                        (7, "Let", None, ["assign", local("y"), call("Opaque")], ["Opaque"])]:
            output, = collect([bind, barrier, hit])
            self.assertEqual(output["code"][0]["op"], "input")
        branch = (0, "JumpIfNot", 20, ["guard", local("test")], [])
        self.assertEqual(collect([branch, bind, hit])[1]["code"][0]["op"], "input")

    def test_balancing_table(self):
        row = call("GetDataTableRowFromName", ["table", "DT_Balancing_Luminas"], ["name", "Example"], local("r"))
        field = ["member", "FloatValue_3_X", local("r")]
        rows = [
            (1, "Context", None, ["context", ["self"], row], ["GetDataTableRowFromName"]),
            (2, "Let", None, ["assign", local("amount"), call("FTrunc", field)], ["FTrunc"]),
            (3, "Context", None, call("GainAP", local("amount"), ["int", 9]), ["GainAP"]),
        ]
        first, second = collect(rows)
        self.assertEqual(first["code"], [{"op": "setting", "pc": 1, "data": "23"},
                                         {"op": "trunc", "pc": 2, "data": ""}])
        self.assertEqual(second["position"], 1)
        row[2][0][1] = "DT_Balancing_EnemySkills"
        self.assertEqual(collect(rows)[0]["code"][0]["op"], "unknown")

    def test_unsupported_expression_and_arity(self):
        for expr in [call("UnknownFunction"), call("BooleanAND", ["bool", True]), ["unknown"],
                     ["context", local("other"), ["field", "hp"]]]:
            self.assertEqual(compile_value(expr, 1, {})[0]["op"], "unknown")


class ActionEvidence(unittest.TestCase):
    def test_status_shot_requires_exact_cutoff(self):
        test = "LessEqual_DoubleDouble"
        steps = [[pc, "", None, None, [name], [], []] for pc, name in [(113, test), (616, "ActivateBuff")]]
        threshold = ["decimal", "0.25"]
        expr = ["assign", local("ok"), call(test, local("draw"), threshold)]
        package = {"items": [{"type": "Function", "steps": steps, "operands": {"113": expr}}]}
        encoder["check_hit_handler"]("BP_LU_StatusShotParent", package)
        threshold[1] = "0.5"
        with self.assertRaises(ValueError):
            encoder["check_hit_handler"]("BP_LU_StatusShotParent", package)

    def test_low_hp_listener_needs_inclusive_comparison(self):
        name = "BP_LU_FreezeOnLowHP"
        steps = [[pc, "", None, None, [call], [], []] for pc, call in
                 [(339, "SetIntPropertyByName"), (508, "ActivateBuff"), (1205, "LessEqual_DoubleDouble")]]
        package = {"items": [{"type": "Function", "steps": steps}]}
        encoder["check_hit_handler"](name, package)
        steps[-1][4] = ["Less_DoubleDouble"]
        with self.assertRaises(ValueError):
            encoder["check_hit_handler"](name, package)

    def test_rank_down_requires_default_and_inheritance(self):
        name = "BP_LU_Perfection_HealHighOnRankDown"
        item = {"type": "Default", "name": "Default__" + name, "fields": {"HPRecoveredPercentage": 0.4},
                "parent": "/BP_LU_Perfection_HealMediumOnRankDown.0"}
        encoder["check_hit_handler"](name, {"items": [item]})
        for change in ({"fields": {"HPRecoveredPercentage": 0.25}}, {"parent": "/Other.0"}):
            with self.assertRaises(ValueError):
                encoder["check_hit_handler"](name, {"items": [item | change]})

    def test_parry_specialist_uses_two_units(self):
        verify = encoder["verify_adjustments"]
        verify("ParrySpecialist", ["damage", "window"], {"damage": 2, "window": Decimal("-0.25")})
        with self.assertRaises(ValueError):
            verify("ParrySpecialist", ["damage", "window"], {"damage": 2, "window": Decimal("0.25")})

    def test_rank_cost_override(self):
        skill = "FollowUp"
        value = ["int", 2]
        package = {"items": [{"name": "GetSkillCostOverride", "operands": {
            "0": ["assign", ["out", "Override"], ["context", ["field", "SkillState"], ["field", "IsOvercharged"]]],
            "1": ["assign", ["out", "NewValue"], value]}}]}
        action = {"operands": {}, "steps": [[0, "Context", None, None, ["DealDamages"]]]}
        encoder["check_verso"](skill, package, action)
        value[1] = 3
        with self.assertRaises(ValueError):
            encoder["check_verso"](skill, package, action)

    def test_critical_gain_guard(self):
        critical = ["field", "IsCriticalHit"]
        both = call("BooleanAND", local("CallFunc_DealDamages_HasHit"),
                    ["context", local("damage"), critical])
        action = {"steps": [[0, "Context", None, None, ["DealDamages"]],
                            [1, "Context", None, None, ["AddPerfection"]]],
                  "operands": {"1506": ["assign", local("ok"), both],
                               "1566": ["guard", local("ok")],
                               "1": ["context", local("meter"), call("AddPerfection", ["int", 1])]}}
        encoder["check_verso"]("Combo1", {}, action)
        critical[1] = "OtherCondition"
        with self.assertRaises(ValueError):
            encoder["check_verso"]("Combo1", {}, action)

    def test_action_number_and_hit_guard(self):
        check = encoder["check_action"]
        index = ["int", 2]
        eq = call("EqualEqual_IntInt",
                  ["context", ["field", "CurrentCharacter"], ["field", "CurrentActionEffectNumber"]], index)
        both = call("BooleanAND", local("CallFunc_DealDamages_HasHit"), local("eq"))
        steps = [[n, "PopExecutionFlowIfNot" if n == 3 else "Let", None, None, [op]]
                 for n, op in enumerate(["DealDamages", "EqualEqual_IntInt", "BooleanAND", "", "ActivateBuff"])]
        operands = {"1": ["assign", local("eq"), eq], "2": ["assign", local("both"), both],
                    "3": ["guard", local("both")]}
        script = {"steps": steps, "operands": operands}
        self.assertEqual(check("ChapelierAxeSlash", script), 2)
        index[1] = 1
        with self.assertRaises(ValueError):
            check("ChapelierAxeSlash", script)
        index[1] = 2
        operands["3"] = ["guard", local("eq")]
        with self.assertRaises(ValueError):
            check("ChapelierAxeSlash", script)

    def test_protected_foretell_switch(self):
        key = "BP_LU_TwilightForetellNotConsumed"
        operands = {pc: ["context", local("component"), call("UpdateCanConsumeForetell", ["bool", value])]
                    for pc, value in [("103", True), ("600", False)]}
        pkg = {"items": [{"name": "ExecuteUbergraph_" + key, "type": "Function",
                          "steps": [], "operands": operands}]}
        encoder["check_fate_handler"](key, pkg)
        operands["600"] = operands["103"]
        with self.assertRaisesRegex(ValueError, "Foretell handler"):
            encoder["check_fate_handler"](key, pkg)

    def test_shadow_bringer_needs_independent_draw(self):
        rows = [[pc, "Context", None, None, [name], [], []] for pc, name in [
            (780, "Array_Random"), (1024, "DealDamages"), (1101, "Array_Random"),
            (1579, "Array_Random"), (1610, "ApplyForetell")]]
        action = {"steps": rows, "operands": {"1317": ["guard", local("CallFunc_DealDamages_HasHit")]}}
        encoder["check_sciel"]("ShadowBringer", {}, action)
        del rows[3]
        with self.assertRaisesRegex(ValueError, "Foretell script"):
            encoder["check_sciel"]("ShadowBringer", {}, action)

    def test_lune_element_operand_beats_identifier(self):
        key = "BP_LU_Stains_IncreaseCritChancePerFireStain"
        operand = ["int", 3]
        fn = {"type": "Function", "steps": [[138, "Context", None, None, ["GetStainCountOfType"], [], []]],
              "operands": {"138": ["context", local("holder"), call("GetStainCountOfType", operand)]}}
        encoder["check_lune_handler"](key, {"items": [fn]})
        operand[1] = 2
        with self.assertRaisesRegex(ValueError, "Lune handler"):
            encoder["check_lune_handler"](key, {"items": [fn]})

    def test_lightning_needs_both_contact_and_critical(self):
        check = local("check")
        args = [local("HasHit"), ["field", "IsCriticalHit"]]
        action = {"steps": [[pc, "Local", None, None, ["DealDamageAndFeedback"], [], []]
                            for pc in (1027, 1147)],
                  "operands": {"1077": ["assign", check, ["call", "BooleanAND", args]],
                               "1137": ["guard", check]}}
        encoder["check_lune"]("LightningDance", {"items": []}, action)
        args.pop()
        with self.assertRaisesRegex(ValueError, "Lune script"):
            encoder["check_lune"]("LightningDance", {"items": []}, action)

    def test_maelle_forced_stance(self):
        toggle = ["bool", False]
        switch = call("SwitchStance", ["int", 3], toggle, ["bool", True], local("next"))
        action = {"steps": [[541, "Context", None, None, ["SwitchStance"], [], []]],
                  "operands": {"541": ["context", local("component"), switch]}}
        encoder["check_maelle"]("LastChance", {"items": []}, action)
        toggle[1] = True
        with self.assertRaisesRegex(ValueError, "Maelle script"):
            encoder["check_maelle"]("LastChance", {"items": []}, action)

    def test_payback_requires_last_turn_count_and_cap(self):
        counter = ["field", "Parry Count from Last Turn"]
        cap = ["int", 9]
        price = {"type": "Function", "name": "GetSkillCostOverride", "operands": {
            "268": ["assign", local("difference"), call("Subtract_IntInt", local("price"), counter)],
            "314": ["assign", local("cost"), call("Clamp", local("difference"), ["int", 0], cap)]}}
        switch = call("SwitchStance", ["int", 2], ["bool", True], ["bool", True], local("next"))
        action = {"steps": [[565, "Context", None, None, ["SwitchStance"], [], []]],
                  "operands": {"565": ["context", local("component"), switch],
                               "1517": ["guard", local("CallFunc_DealDamages_HasHit")]}}
        package = {"items": [price]}
        encoder["check_maelle"]("Payback", package, action)
        for field, bad in [(counter, "ParryCountFromBattleStart"), (cap, 10)]:
            old = field[1]
            field[1] = bad
            with self.assertRaisesRegex(ValueError, "Maelle script"):
                encoder["check_maelle"]("Payback", package, action)
            field[1] = old

    def test_monoco_final_hit_gate_needs_both_inputs(self):
        last = ["int", 2]
        expr = {"1628": ["assign", local("final"), call("EqualEqual_IntInt",
            ["context", ["field", "CurrentCharacter"], ["field", "CurrentActionEffectNumber"]], last)],
            "1684": ["assign", local("qualified"),
                     call("BooleanAND", local("CallFunc_DealDamages_HasHit"), local("final"))],
            "1722": ["guard", local("qualified")]}
        check = encoder["check_monoco"]
        action = {"steps": [], "operands": expr}
        check("MoissonneuseVendange", action)
        last[1] = 1
        with self.assertRaisesRegex(ValueError, "Monoco script"):
            check("MoissonneuseVendange", action)
        last[1] = 2
        expr["1722"] = ["guard", local("final")]
        with self.assertRaisesRegex(ValueError, "Monoco script"):
            check("MoissonneuseVendange", action)

    def test_creation_target_and_credit_draws_are_independent(self):
        action = {"steps": [[pc, "Context", None, None, [call_name]] for pc, call_name in [
            (626, "Array_Random"), (901, "Map_Find"), (1817, "Array_Random"), (2051, "Map_Add")]],
                  "operands": {}}
        encoder["check_monoco"]("CreationFromTheVoid", action)
        action["steps"].pop(2)
        with self.assertRaisesRegex(ValueError, "Monoco script"):
            encoder["check_monoco"]("CreationFromTheVoid", action)

    def test_units(self):
        check = encoder["verify_adjustments"]
        for key, good, bad in [("DoubleThird", "2", "1"), ("APDiscount", "-1", "1"),
                               ("AntiBurn", "100", "1"), ("BurnAffinity", "0.25", "1.25")]:
            with self.subTest(key=key):
                check(key, ["field"], {"field": Decimal(good)})
                with self.assertRaises(ValueError):
                    check(key, ["field"], {"field": Decimal(bad)})


class PassiveOrderTests(unittest.TestCase):
    api = runpy.run_path(str(Path(__file__).with_name("PassivePaths.py")))

    def test_same_pc_different_stack(self):
        body = [(0, "JumpIfNot", 30), (10, "PushExecutionFlow", 60), (20, "Jump", 50),
                (30, "PushExecutionFlow", 70), (40, "Jump", 50),
                (50, "PopExecutionFlow", None), (60, "Return", None), (70, "Return", None)]
        self.assertCountEqual(list(self.api["paths"](body, 0)), [
            ([0, 10, 20, 50, 60], [(0, True)]), ([0, 30, 40, 50, 70], [(0, False)])])

    def test_back_edge_requires_ordered_guard_answers(self):
        body = [(0, "JumpIfNot", 20), (10, "Jump", 0), (20, "Return", None)]
        self.assertIn(([0, 10, 0, 20], [(0, True), (0, False)]), list(self.api["paths"](body, 0)))

    def test_pop_if_not_does_not_fall_through(self):
        body = [(0, "PushExecutionFlow", 30), (10, "PopExecutionFlowIfNot", None),
                (20, "Return", None), (30, "Return", None)]
        self.assertIn(([0, 10, 30], [(10, False)]), list(self.api["paths"](body, 0)))

    def test_latent_and_direct_entries(self):
        body = [(10, "CallMath", None, 80, ["Delay"], None, None),
                (20, "Context", None, 70, [], None, None)]
        self.assertEqual(self.api["requests"](body, {}, [20, 10]),
                         [(20, ("dispatch", "70")), (10, ("scheduling", "Delay")), (10, ("delayed", "80"))])

    def test_nested_native_order_needs_review(self):
        body = [(0, "Context", None, None, ["GainAP", "ReduceAP"], None, None)]
        with self.assertRaisesRegex(ValueError, "within-statement order"):
            self.api["requests"](body, {}, [0])


if __name__ == "__main__":
    unittest.main()

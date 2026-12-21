"""Validate operands behind the ordered witnesses in SkillPaths.lean."""


def review(assets, owners, rules):
    def check(value, label):
        if not value:
            raise ValueError("Review skill listener " + label)

    by_rule = {kind: owners[key] for key, kind in rules.items()}
    check(len(by_rule) == len(rules) == 18, "coverage")

    def fn(kind, name=None):
        owner = by_rule[kind]
        name = name or "ExecuteUbergraph_" + owner
        return next(x for x in assets[owner] if x["name"] == name)

    def raw(kind):
        return fn(kind, "ProcessDealtRawDamages")

    def step(f, pc):
        return next(s for s in f["steps"] if s[0] == pc)

    def op(f, pc):
        return f["operands"][str(pc)]

    def call(f, pc, name):
        node = op(f, pc)
        while node[0] in ("assign", "context"):
            node = node[2]
        check(node[:2] == ["call", name] and name in step(f, pc)[4], f"{f['name']} {name} at {pc}")
        return node[2]

    def setting(f, pc, key):
        check(key in step(f, pc)[5], key)

    def branch(f, pc, result):
        check(op(f, pc) == ["guard", op(f, result)[1]], f"{f['name']} predicate at {pc}")

    def constant(f, pc, name, n):
        check(call(f, pc, name)[-1] == ["int", n], f"{f['name']} {name} {n}")

    def writes(f, pc, field, value):
        check(op(f, pc) == ["assign", ["field", field], value], f"{f['name']} {field}")

    def linked(f, pc, cls):
        check(cls in {path.split("/")[-1] for path in step(f, pc)[6]}, f"{f['name']} {cls}")

    for kind, bind, add, delegate, entry in [
        ("maskBurn", 706, 729, "OnSkillPreExecution", 771),
        ("almightyFire", 1292, 1315, "OnSetMask", 1357),
        ("cheapMark", 504, 527, "OnSkillPreExecution", 569),
        ("darkCast", 10, 33, "OnSkillPreExecution", 208),
        ("extraFire", 541, 657, "OnStainChange", 53),
        ("drawDark", 119, 142, "OnStainConsummed", 188),
        ("drawEither", 103, 126, "OnStainConsummed", 484),
        ("drawLight", 103, 126, "OnStainConsummed", 215),
    ]:
        f = fn(kind)
        callback = f["facts"][str(bind)]["callback"]
        check(callback and delegate in f["facts"][str(add)]["fields"] and
              [s[3] for s in fn(kind, callback)["steps"] if s[3] is not None] == [entry], kind + " binding")

    for kind, pc, name, slot, mode, apply in [
        ("maskBurn", 759, "AlmightyConsumeBurn_DamageMultiplierPerBurn", 877, 3, 1012),
        ("almightyFire", 48, "AlmightyDoubleBurn_DamageIncreasePerAlmighty", 203, 3, 337),
        ("thunderBurn", 950, "Stains_ThunderSkillConsumeBurn_DamagePerBurnConsume", 1068, 3, 1207),
        ("alternate", 304, "DMG+OnAlternatingPhysicalLight_DamageMultiplier", 367, 3, 522),
        ("darkBonus", 506, "Stains_DamageBonusDarkStains_Damagebonus", 569, 2, 714),
        ("darkCast", 430, "Stains_ConsumeFourDarkStainsDMG+OnSkills_DamageMultiplier", 493, 2, 649),
        ("overcharge", 14, "GradientOvercharge_DamageMultiplier", 77, 2, 221),
        ("selfFire", 325, "SelfBurnButDmg+_DamageIncreasePerBurnStack", 443, 3, 581),
        ("fateShot", 1081, "ShotApplyAttackConsumeForetell_DamageMultiplierPerFortell", 1245, 2, 1391),
        ("drawDark", 464, "Stains_GenerateDarkStainRandom_DamageIncreasePerDarkStain", 628, 2, 767),
        ("drawEither", 355, "Stains_GenerateDarkStainRandom_DamageIncreasePerDarkStain", 519, 2, 658),
        ("cycling", None, None, 414, 3, 564),
    ]:
        f = raw(kind)
        if pc is not None:
            setting(f, pc, name)
        t = op(f, slot)
        check(t[1][1].startswith("Type_") and t[2] == ["int", mode]
              and call(f, apply, "AddDamageModifier") == [t[1][2]], kind + " modifier type")

    # The skill and base-attack predicates are evaluated per raw callback.
    for kind, pc, reason in [
        ("alternate", 5, 1), ("darkBonus", 276, 1), ("darkBonus", 329, 4),
        ("darkCast", 34, 1), ("cycling", 0, 1), ("drawDark", 109, 1), ("drawEither", 109, 1)
    ]:
        args = call(raw(kind), pc, "EqualEqual_ByteByte")
        check(args[0][-1] == ["field", "DamageReason"] and args[1] == ["int", reason], kind + " damage reason")
    for kind, pc, field, value in [
        ("maskBurn", 655, "HitCount", 0), ("maskBurn", 678, "BurnStackConsumed", 0),
        ("maskBurn", 15, "IsAlmighty", False), ("thunderBurn", 38, "HitCount", 0),
        ("thunderBurn", 10, "BurnStackConsumed", 0), ("spreadBurn", 10, "Can Propagate", True),
        ("toDark", 333, "BaseAttackHitCount", 0), ("alternate", 10, "PhysicalDamageIsIncreased", True),
        ("alternate", 86, "LightDamageIsIncreased", True), ("fateShot", 10, "CanApplySunCharge", True),
        ("fateShot", 26, "HitCounter", 0), ("cycling", 10, "IsFirstHit", True),
        ("cycling", 276, "ShouldIncreaseMultiplier", False),
    ]:
        writes(fn(kind), pc, field, ["bool" if isinstance(value, bool) else "int", value])

    # Cache the output of TryRemoveBuffStacks, not its bounded input.
    for kind, offset in [("maskBurn", 0), ("thunderBurn", 191)]:
        f = raw(kind)
        constant(f, 0, "EqualEqual_ByteByte", 1)
        constant(f, 201+offset, "EqualEqual_IntInt", 1)
        branch(f, 235+offset, 201+offset)
        linked(f, 562+offset, "BP_BattleBuff_Burn")
        args = call(f, 515+offset, "Clamp")
        check(args[1:] == [["int", 0], ["int", 100]], kind + " burn limit")
        removal = call(f, 562+offset, "TryRemoveBuffStacks")
        check(removal[1] == op(f, 515+offset)[1], kind + " bounded debit")
        writes(f, 647+offset, "BurnStackConsumed", removal[2])
        check(call(f, 674+offset, "Greater_IntInt") == [["field", "BurnStackConsumed"], ["int", 0]],
              kind + " actual credit")
        branch(f, 708+offset, 674+offset)
    f = raw("thunderBurn")
    check(call(f, 175, "EqualEqual_ByteByte") == [call(f, 98, "GetFinalBaseElement")[0], ["int", 4]],
          "final Lightning element")
    constant(fn("maskBurn"), 291, "EqualEqual_IntInt", 1)
    writes(fn("maskBurn"), 335, "IsAlmighty", ["bool", True])
    f = fn("almightyFire")
    constant(f, 1357, "EqualEqual_ByteByte", 5)
    constant(f, 330, "Multiply_IntInt", 2)
    check(call(f, 372, "ChangeStackCount") == [op(f, 330)[1]], "double each burn instance")
    linked(f, 797, "BP_BattleBuff_Burn")
    f = raw("spreadBurn")
    constant(f, 0, "EqualEqual_ByteByte", 4)
    linked(f, 150, "BP_BattleBuff_BurnAggregator")
    check(call(f, 721, "Clamp")[1:] == [["int", 0], ["int", 100]]
          and call(f, 768, "ChangeStackCount") == [op(f, 721)[1]]
          and call(f, 858, "Array_Random")[0] == call(f, 577, "Array_RemoveItem")[0]
          and op(f, 1004) == ["guard", call(f, 917, "ActivateBuff")[-1]], "random propagation")
    writes(f, 1056, "Can Propagate", ["bool", False])
    f = fn("selfFire")
    linked(f, 99, "BP_BattleBuff_Burn")
    setting(f, 159, "SelfBurnButDmg+_BurnSelfDamageMultiplier")
    setting(f, 272, "SelfBurnButDmg+_Duration")
    check(call(f, 222, "SetDoublePropertyByName")[1] == ["name", "BurnMultiplier"]
          and call(f, 381, "SetIntPropertyByName")[1] == ["name", "TurnDuration"], "self Burn overrides")
    constant(raw("selfFire"), 0, "NotEqual_ByteByte", 6)
    constant(raw("selfFire"), 53, "NotEqual_ByteByte", 2)

    f = fn("cheapMark")
    constant(f, 623, "EqualEqual_ByteByte", 1)
    constant(f, 698, "LessEqual_IntInt", 3)
    check(call(f, 732, "BooleanAND") == [op(f, 698)[1], op(f, 623)[1]], "skill cost and type")
    branch(f, 770, 732)
    linked(f, 20, "BP_BattleBuff_Marked")
    f = fn("overcharge")
    constant(f, 268, "GreaterEqual_IntInt", 3)
    constant(f, 434, "ConsumeCharge", 3)
    check(call(f, 1619, "Delay")[1] == ["decimal", "1.0"] and step(f, 1619)[3] == 15, "overcharge delay")
    writes(f, 102, "GradientOvercharge", ["bool", False])
    writes(f, 15, "GradientOvercharge", ["bool", True])
    f = raw("fateShot")
    constant(f, 91, "EqualEqual_ByteByte", 3)
    constant(f, 417, "EqualEqual_ByteByte", 4)
    check(call(f, 227, "ApplyForetell")[1] == ["int", 1] and call(f, 368, "AddSunCharges")[0] == ["int", 1]
          and call(f, 1000, "AddMoonCharges")[0] == ["int", 1]
          and call(f, 910, "ConsumeForetell")[1] == call(f, 1044, "Conv_IntToDouble")[0] == ["field", "ForetellCount"],
          "Foretell before consumption")
    f = fn("physical", "ProcessAttackElement")
    constant(f, 45, "NotEqual_ByteByte", 1)
    check(call(f, 205, "ModifyBaseDamageElement")[0] == ["int", 1], "physical conversion")
    f = raw("alternate")
    constant(f, 118, "EqualEqual_ByteByte", 1)
    constant(f, 149, "EqualEqual_ByteByte", 7)
    writes(f, 696, "PhysicalDamageShouldIncrease", ["bool", True])
    writes(f, 824, "LightDamageShouldIncrease", ["bool", True])
    setting(fn("cycling"), 35, "Stains_ElementalCyclingDMG+_DamageIncreasePerDifferentElementalDamage")
    f = raw("cycling")
    check(call(f, 211, "Array_Clear") == [call(f, 760, "Array_Add")[0]]
          and call(f, 137, "Array_Contains")[1] == call(f, 92, "GetInputBaseElement")[0], "cycle history")
    writes(f, 263, "DamageMultiplier", ["decimal", "0.0"])
    f = raw("toDark")
    constant(f, 92, "EqualEqual_ByteByte", 4)
    constant(f, 251, "EqualEqual_IntInt", 1)
    check(call(f, 1153, "ConsumeStainAtIndex")[0] == call(f, 846, "Array_Get")[1], "queue index")
    constant(f, 905, "NotEqual_ByteByte", 6)
    constant(f, 936, "NotEqual_ByteByte", 0)
    snapshot = fn("darkCast")
    count = call(snapshot, 301, "GetStainCountOfType")
    check(count[0] == call(raw("darkBonus"), 229, "GetStainCountOfType")[0] == ["int", 6], "Dark enum")
    writes(snapshot, 348, "Dark Stain Count", count[1])
    constant(raw("darkBonus"), 420, "EqualEqual_IntInt", 4)
    check(call(raw("darkCast"), 0, "EqualEqual_IntInt") == [["field", "Dark Stain Count"], ["int", 4]],
          "cast snapshot")
    for kind, spend in [("darkCast", 392), ("darkBonus", 897)]:
        constant(raw(kind), spend, "ConsumeAllStains", 2)
    for kind, pc, test, stain in [("extraFire", 280, 104, 2), ("drawDark", 707, 357, 6),
                                  ("drawLight", 411, 235, 7), ("drawEither", 387, 484, None),
                                  ("toDark", 1338, None, 6)]:
        f = fn(kind) if test else raw(kind)
        if test:
            constant(f, test, "EqualEqual_ByteByte", 1)
        arm = ["int", stain] if stain else ["unknown", "EX_SwitchValue"]
        check(call(f, pc, "CreateStainByType") == [arm, ["bool", True], ["int", 2]], kind + " created stain")
    writes(fn("drawDark"), 603, "HasGeneratedDarkStainsThisTurn", ["bool", True])
    writes(fn("drawDark"), 10, "HasGeneratedDarkStainsThisTurn", ["bool", False])
    constant(raw("drawDark"), 32, "EqualEqual_IntInt", 4)
    check([op(fn("drawEither"), pc)[2] for pc in (254, 274)] == [["int", 7], ["int", 6]],
          "random Light and Dark candidates")

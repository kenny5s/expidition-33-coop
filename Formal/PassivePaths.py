"""Independent control-flow witnesses for the passive review batch.

These are structural paths, not a claim that every combination of predicates
is feasible.  The scanner uses bytecode offsets. Lean replays the same guards
against its separately linked statement indices and continuation stack.
"""
from collections import defaultdict, deque

D = "ProcessDealtRawDamages"
R = "ProcessReceivedRawDamages"

# Passive, handler, graph entry PC (zero for a direct body), ordered guards,
# and milestones in execution order. Shared graphs must be dispatched by the
# named event. Never sort these offsets or treat a bag of calls as a path.
REVIEW = [
    ("AlternatingCritical", D, 0, [(0, False), (52, True)],
     [(66, "LetBool"), (284, "AddDamageModifier")]),
    ("AlternatingCritical", D, 0, [(0, True)],
     [(36, "LetBool")]),
    ("AttackConsumeShieldForExtraDMG", D, 0, [(53, True), (191, True)],
     [(567, "TryConsumeShieldPoints"), (799, "AddDamageModifier")]),
    ("Augmented1stStrike", D, 0, [(153, True)],
     [(375, "AddDamageModifier"), (458, "MarkBuffForRemoval")]),
    ("BurningMark", D, 0, [(82, True), (450, True)],
     [(610, "SetDoublePropertyByName"), (769, "SetIntPropertyByName"), (900, "ActivateBuff")]),
    ("CanStealShield", D, 0, [],
     [(45, "GetCurrentShieldPoints"), (90, "Let")]),
    ("CanStealShield", "OnCharacterReceivedDamages", 10, [(42, True), (181, True)],
     [(286, "AddShieldPoints")]),
    ("Cheater", "OnCharacterTurnStart", 160, [(192, True), (130, True)],
     [(83, "Force Play Again"), (144, "LetBool")]),
    ("ConsumingAttack", D, 0, [(442, True)],
     [(788, "AddDamageModifier"), (916, "TryRemoveBuffStacks")]),
    ("DamageBonusPerHit", D, 0, [(259, True), (307, False), (543, True), (623, True)],
     [(477, "GetFrameCount"), (706, "Let"), (733, "Subtract_IntInt"), (875, "MultiplyMultiply_FloatFloat"),
      (1052, "AddDamageModifier"), (1135, "GetFrameCount")]),
    ("DefensiveMode", R, 0, [(77, True), (244, True), (335, True)],
     [(303, "TryConsumeAP"), (568, "AddDamageModifier")]),
    ("DefensiveMode", "TryConsumeAP", 0, [(137, True), (281, True)],
     [(151, "ReduceAP"), (198, "GetCurrentAP")]),
    ("FasterThanStrong", "OnCharacterTurnStart", 160, [(192, True), (130, True)],
     [(83, "Force Play Again"), (144, "LetBool")]),
    ("FasterThanStrong", D, 0, [(77, True)],
     [(314, "AddDamageModifier")]),
    ("FirstOffensive", D, 0, [(144, True)],
     [(389, "AddDamageModifier")]),
    ("FirstOffensive", R, 0, [(144, True)],
     [(389, "AddDamageModifier")]),
    ("FirstStrike", "ActivateBuff", 10, [],
     [(73, "AddInitiative")]),
    ("Frenzy", D, 0, [(168, True), (216, False), (452, True), (532, True)],
     [(386, "GetFrameCount"), (615, "Let"), (705, "Subtract_IntInt"), (784, "MultiplyMultiply_FloatFloat"),
      (961, "AddDamageModifier"), (1044, "GetFrameCount")]),
    ("FrenzyAttack", D, 0, [(168, True), (216, False), (452, True), (906, True)],
     [(566, "Multiply_DoubleDouble"), (621, "Add_DoubleDouble"),
      (795, "AddDamageModifier"), (840, "GetFrameCount"), (1027, "Let")]),
    ("FullEnergyAttack", D, 0, [(270, True)],
     [(392, "ReduceAP"), (671, "AddDamageModifier")]),
    ("GradientAttackAndCounterDMG+", D, 0, [(182, True)],
     [(412, "AddDamageModifier")]),
    ("GradientAttackAndCounterDMG+", "GradientAttackAndCounterDMG", 95, [(240, True)],
     [(254, "LetBool")]),
    ("InstantReplayOnHittingStunEnemy", D, 0, [(419, True), (525, True)],
     [(478, "Force Play Again")]),
    ("LightDMGBurnOnCrit", D, 0, [(251, True)],
     [(498, "ActivateBuff")]),
    ("LightDamageBurn", D, 0, [(139, True)],
     [(45, "RandomBoolWithWeight"), (228, "ActivateBuff")]),
    ("LightSkillsRegenHP", D, 0, [(167, True)],
     [(389, "RecoverHP")]),
    ("ManOfParry", R, 0, [],
     [(147, "AddDamageModifier")]),
    ("ManOfParry", "ProcessAPChange", 0, [(31, True)],
     [(192, "Add_IntInt")]),
    ("MarkBreakShields", D, 0, [(239, True)],
     [(343, "TryConsumeShieldPoints")]),
    ("More4ApDamageBonus", "OnCharacterTurnStart", 42, [(195, True)],
     [(327, "ReduceAP")]),
    ("More4ApDamageBonus", D, 0, [(77, True), (129, True)],
     [(450, "AddDamageModifier")]),
    ("MoreGradientDamageLessCharge", D, 0, [(77, True), (91, True)],
     [(265, "AddDamageModifier")]),
    ("PowerOfPain", R, 0, [(168, True)],
     [(336, "GainAP")]),
    ("PowerOfPain", "ProcessAPChange", 0, [(86, True)],
     [(149, "Let")]),
    ("RandomDefense", R, 0, [(77, True)],
     [(91, "RandomBool"), (285, "RandomIntegerInRange"), (647, "AddDamageModifier")]),
    ("ReinforcementParade", D, 0, [(149, True)],
     [(471, "AddDamageModifier")]),
    ("ReinforcementParade", R, 0, [(77, True)],
     [(91, "Let")]),
    ("ReinforcementParade", "OnParrySuccess", 172, [(226, True)],
     [(282, "Let")]),
    ("ReinforcementParade", "ApplyOnTurnEnd", 352, [(384, True)],
     [(398, "Let")]),
    ("Roulette", D, 0, [(77, True)],
     [(91, "RandomBool"), (237, "SelectFloat"), (451, "AddDamageModifier")]),
    ("SecondHitDontConsumeMark", D, 0, [(168, True), (216, False), (452, True), (568, True)],
     [(466, "SetIgnoreMarkedRemoval"), (502, "GetFrameCount"), (689, "Let")]),
    ("ShieldAffinity", "OnCharacterReceivedDamages", 10, [(159, True)],
     [(218, "TryConsumeShieldPoints")]),
    ("ShieldAffinity", D, 0, [(194, True)],
     [(429, "AddDamageModifier")]),
    ("Sniper", D, 0, [(206, True)],
     [(431, "AddDamageModifier"), (566, "TryPerformBreakStun"), (622, "LetBool")]),
    ("TriggerHappy", D, 0, [(53, True), (792, True), (991, True)],
     [(600, "AddDamageModifier"), (1114, "GainAP")]),
    ("Versatile", D, 0, [(77, True), (211, False), (417, True)],
     [(645, "AddDamageModifier")]),
    ("WeakeningMark", R, 0, [(237, True)],
     [(470, "AddDamageModifier")]),
]

# Calls are requests, not evidence of success. A native call may re-enter
# another listener. Preserve its position without inlining the callee.
KINDS = {
    "damage": ["ReceiveDamage", "DealDamages", "TryPerformBreakStun", "HitFeedback"],
    "modifier": ["AddDamageModifier", "AddStraightDamageFlat", "ModifyBaseDamageElement",
                 "SetIsCriticalHit", "SetIgnoreMarkedRemoval", "UpdatePerfectionFinalDamageMultipliers"],
    "hp": ["SetHP", "RecoverHP"],
    "ap": ["GainAP", "ReduceAP", "TryConsumeAP"],
    "shields": ["AddShieldPoints", "TryConsumeShieldPoints"],
    "turn": ["AddInitiative", "Force Play Again"],
    "status": ["ActivateBuff", "PreventAddBuff", "TryRemoveBuffStacks", "MarkBuffForRemoval",
               "RemoveBuffInstance", "ChangeStackCount", "DispellAllSlowBuffs", "DispellAllSpeedBuffs",
               "DispellBuffList", "SetHitCountToRemoveMark", "SetPermanent", "SetTurnDuration",
               "Deactivate", "SpawnSlowBuff", "SpawnSpeedBuff", "SpawnTrackedBuff"],
    "setup": ["SetDoublePropertyByName", "SetIntPropertyByName", "SetMapPropertyByName",
              "SetObjectPropertyByName", "SpawnObject"],
    "perfection": ["AddPerfection", "OverridePerfectionGainReasons", "OverridePerfectionLossReasons",
                   "RemoveXPerfection", "SetSpecificRank", "UpdatePerfectionRank"],
    "fate": ["AddMoonCharges", "AddSunCharges", "ApplyForetell", "ConsumeCharge", "ConsumeForetell",
             "ClearOverrideCardMap", "OverrideCardMap", "OverrideNextTurnCard"],
    "stain": ["ConsumeAllStains", "ConsumeStainAtIndex", "CreateStainByType",
              "SetIsOverchargedWithDarkStains"],
    "gradient": ["ChangeGradientGauge"],
    "item": ["ConsumeBattleItem", "OnActionEffect"],
    "rng": ["RandomBool", "RandomBoolWithWeight", "RandomFloatInRange", "RandomIntegerInRange",
            "Array_Random"],
    "scheduling": ["Delay", "DelayUntilNextTick", "K2_SetTimerForNextTickDelegate",
              "K2_ClearAndInvalidateTimerHandle", "Register Dependency", "SolveDependency"],
    "memory": ["Array_Add", "Array_Clear", "Array_RemoveItem", "Map_Add", "AddReference",
               "RemoveReference", "RemoveFromTrackedLists"],
    "invoke": ["ProcessAPChange", "ProcessAttackElement", "ProcessDealtRawDamages",
               "ProcessReceivedFinalDamages", "ProcessReceivedRawDamages", "LastStandEfffect",
               "EventSecondHitOnDamageDealt", "LightningOnCrit", "IfFifthHit",
               "BeginDeferredActorSpawnFromClass", "FinishSpawningActor", "SpawnFollowingSword"],
    "notify": ["NotifyLuminaPassiveEffectBuff"],
}
CALLS = {name: kind for kind, names in KINDS.items() for name in names}


def requests(body, writes, pcs):
    result = []
    index = {s[0]: s for s in body}
    for pc in pcs:
        _, opcode, _, graph, calls, _, _ = index[pc]
        if sum(name in CALLS for name in calls) > 1:
            raise ValueError(f"Resolve within-statement order at {pc}")
        for name in calls:
            if name in CALLS:
                result.append([pc, CALLS[name], name])
        if pc in writes:
            result.append([pc, "field", writes[pc]])
        if graph is not None:
            result.append([pc, "delayed" if opcode == "CallMath" else "dispatch", str(graph)])
    return [(pc, (kind, label)) for pc, kind, label in result]


GUARDS = {"JumpIfNot", "PopExecutionFlowIfNot"}


def transitions(steps, state):
    pc, stack = state
    nxt, op, dest = steps[pc]
    if op in {"Return", "EndOfScript"}:
        return [(None, None)]
    if op == "ComputedJump":
        raise ValueError("Graph needs a real entry point")
    if op == "Jump":
        return [(None, (dest, stack))]
    if op == "PushExecutionFlow":
        return [(None, (nxt, stack + (dest,)))]
    pop = (stack[-1], stack[:-1]) if stack else None
    if op == "PopExecutionFlow":
        return [(None, pop)]
    if op in GUARDS:
        return [(True, (nxt, stack)), (False, pop if op == "PopExecutionFlowIfNot" else (dest, stack))]
    return [(None, (nxt, stack))]


def paths(body, start):
    """Reachable edges with the full continuation stack. Share one shortest
    prefix and one terminating suffix per state, even in foreach loops."""
    steps = {s[0]: (body[i+1][0] if i+1 < len(body) else None, s[1], s[2]) for i, s in enumerate(body)}
    root = (start, ())
    prior = {root: None}
    todo = deque([root])
    incoming = defaultdict(list)
    edges = []
    while todo:
        state = todo.popleft()
        for answer, target in transitions(steps, state):
            edge = (state, answer, target)
            edges.append(edge)
            incoming[target].append(edge)
            if target is not None and target not in prior:
                if len(prior) > 10000:
                    raise ValueError("Review unbounded continuation growth")
                prior[target] = edge
                todo.append(target)
    tail = {None: None}
    todo.append(None)
    while todo:
        for edge in incoming[todo.popleft()]:
            if edge[0] not in tail:
                tail[edge[0]] = edge
                todo.append(edge[0])
    covered = set()
    for edge in edges:
        if edge in covered:
            continue
        before = []
        link = prior[edge[0]]
        while link:
            before.append(link)
            link = prior[link[0]]
        route = before[::-1] + [edge]
        while route[-1][2] is not None:
            route.append(tail[route[-1][2]])
        covered.update(route)
        yield [s[0] for s, _, _ in route], [(s[0], b) for s, b, _ in route if b is not None]


# FDamageModifier.Type has distinct native codes for additive bonuses (3)
# and factors (2). Test the actual struct assignment, not just the call label.
BONUSES = {"AlternatingCritical", "AttackConsumeShieldForExtraDMG", "Augmented1stStrike",
           "FullEnergyAttack", "ReinforcementParade", "ShieldAffinity", "Sniper", "Versatile"}


def check_modifier(key, operands):
    types = [e[2] for e in operands.values()
             if e[0] == "assign" and e[1][0] == "member" and e[1][1].startswith("Type_")
             and "FDamageModifier" in str(e[1][2])]
    if types != [["int", 3 if key in BONUSES else 2]]:
        raise ValueError("Review damage modifier kind for " + key)

    # A power and a linear formula agree on the second hit. Check data flow
    # through the exponent, the table row and the value assigned to the struct.
    series = {
        "DamageBonusPerHit": ("Stance_DamageBonusPerHit_DamageMultiplier", 812, 733, 775, 875, 959),
        "Frenzy": ("Frenzy_DamageMultiplierPerHit", 642, 705, 747, 784, 868),
        "FrenzyAttack": ("FrenzyAttack_DamageMultiplierIncreasePerHit", 503, None, 466, 566, 696),
    }
    if key not in series:
        return
    row, read, sub, conv, op, dest = series[key]
    d = {int(pc): value for pc, value in operands.items()}
    table = d[read][2]
    field = d[op][2][2][0]
    counter = ["field", "HitCounter"]
    if sub is not None:
        if d[sub][2] != ["call", "Subtract_IntInt", [counter, ["int", 1]]]:
            raise ValueError("Review exponent for " + key)
        counter = d[sub][1]
    label = "MultiplyMultiply_FloatFloat" if sub is not None else "Multiply_DoubleDouble"
    result = d[op][1]
    if sub is None:
        if d[621][2] != ["call", "Add_DoubleDouble", [result, ["decimal", "1.0"]]]:
            raise ValueError("Review base attack factor")
        result = d[621][1]
    if (table[:2] != ["call", "GetDataTableRowFromName"]
            or table[2][:2] != [["table", "DT_Balancing_Luminas"], ["name", row]]
            or field[0] != "member" or not field[1].startswith("FloatValue_") or field[2] != table[2][2]
            or d[conv][2] != ["call", "Conv_IntToDouble", [counter]]
            or d[op][2] != ["call", label, [field, d[conv][1]]]
            or not d[dest][1][1].startswith("Value_") or d[dest][2] != result):
        raise ValueError("Review frame scaling for " + key)


def review(packages, owners, batch, modeled):
    by_owner = {}
    fields = {}
    modifiers = {(owners[key], name): key for key, name, _, _, sites in REVIEW
                 if any(label == "AddDamageModifier" for _, label in sites)}
    parents = {}
    for owner, items in packages:
        by_owner[owner] = {f["name"]: f["steps"] for f in items if f["type"] == "Function"}
        for f in items:
            if f["type"] == "Function":
                if (owner, f["name"]) in modifiers:
                    check_modifier(modifiers[owner, f["name"]], f["operands"])
                writes = fields[owner, f["name"]] = {}
                for pc, expr in f["operands"].items():
                    if expr[0] != "assign":
                        continue
                    dst = expr[1]
                    if dst[0] == "context":
                        dst = dst[2]
                    if dst[0] == "field":
                        writes[int(pc)] = dst[1]
        parents[owner] = next((f["parent"].split("/")[-1].split(".")[0]
                               for f in items if f.get("parent")), None)
    if {p[0] for p in REVIEW} != modeled:
        raise ValueError("Incomplete hit-rule review")
    pinned = defaultdict(list)
    for key, name, start, guards, sites in REVIEW:
        owner = owners[key]
        fs = by_owner[owner]
        if start:
            if not any(s[3] == start for s in fs[name]):
                raise ValueError(f"Missing dispatch {key}.{name} at {start}")
            name = "ExecuteUbergraph_" + owner
        index = {s[0]: s for s in fs[name]}
        for pc, label in sites:
            s = index[pc]
            if label not in s[4] and label != s[1]:
                raise ValueError(f"Review {key}.{name} at {pc}, expected {label}")
        pinned[owner, name, start].append((guards, [pc for pc, _ in sites]))

    # Keep overridden parent methods out of the automatic entry list.
    # A script with no linked implementation stays an explicit gap.
    handlers = defaultdict(set)
    evidence = {}
    for key in sorted(batch):
        owner = owners[key]
        chain = set()
        seen = set()
        while owner and owner != "BP_BattleBuffInstance" and owner in by_owner:
            if owner in chain:
                raise ValueError("Inheritance cycle " + owner)
            chain.add(owner)
            for name in by_owner[owner]:
                if name.startswith("ExecuteUbergraph_") or name in seen:
                    continue
                seen.add(name)
                handlers[owner, name, 0].add(key)
                evidence.setdefault(key, "direct" if owner == owners[key] else "inherited")
            owner = parents[owner]
        evidence.setdefault(key, "no linked handler")
    # Graphs are separate invocations. Only follow entry PCs from reachable
    # statements. A latent continuation is not an immediate side effect.
    todo = deque(handlers)
    result = []
    while todo:
        entry = todo.popleft()
        owner, name, start = entry
        body = by_owner[owner][name]
        routes = list(paths(body, start))
        reached = {pc for pcs, _ in routes for pc in pcs}
        for pc, _, _, target, calls, _, _ in body:
            if pc in reached and target is not None:
                graph, = [n for n in calls if n.startswith("ExecuteUbergraph_")]
                dest = (owner, graph, target)
                if dest not in handlers:
                    todo.append(dest)
                handlers[dest].update(handlers[entry])
        writes = fields[owner, name]
        expected = [requests(body, writes, pcs) for pcs, _ in routes]
        result.append(dict(owner=owner, name=name, start=start, keys=sorted(handlers[entry]),
                           writes=sorted(writes.items()), routes=routes, expected=expected,
                           pins=pinned.pop(entry, [])))
    if pinned:
        raise ValueError(f"Unreachable passive event {list(pinned)}")
    return dict(entries=result, evidence=evidence, batch=sorted(batch), tags=sorted(CALLS.items()))

"""Export local catalog data for Lean. No asset strings are ever compiled."""
import csv
import json
import re
import sqlite3
import sys
from collections import defaultdict
from decimal import Decimal, ROUND_CEILING
from pathlib import Path

BUILD = "23765773"
# A reviewed rule describes one callback, not a claim that all native listeners
# or their ordering are known. Do not infer effects from localized prose.
RULES = {}


def add(keys, trigger, op, amount, scope="owner", limit="always"):
    for key in keys.split():
        if key in RULES:
            raise ValueError("Duplicate rule " + key)
        RULES[key] = dict(trigger=trigger, scope=scope, op=op, amount=amount, limit=limit)


add("AutoDeath", "battle", "suicide", 1)
add("Auto1HP", "battle", "setOne", 1)
add("Survivor", "battle", "survivor", 1, limit="battle")
add("SecondChance", "death", "revive", 100, limit="battle")
add("HealingDeath", "death", "heal", 100, "others")
add("ShieldingDeath", "death", "shield", 3, "others")
add("EnergyDeath", "death", "ap", 4, "others")
add("ProtectingDeath", "death", "shell", 3, "others")
add("BurningDeath", "death", "burn", 3, "enemies")
add("BreakingDeath", "death", "recharge", 1, "enemies")
add("DeathBombPhysical", "death", "bomb", 1, "enemies")
add("ReviveParadox", "revived", "play", 1)
add("AegisRevival", "revived", "shield", 1)
add("ReviveCheer", "revived", "ap", 3, "others")
add("ReviveWithPower", "revived", "powerful", 3)
add("ReviveWithRush", "revived", "rush", 3)
add("ReviveWithShell", "revived", "shell", 3)
for tag in ("Shell", "Regen", "Rush", "Powerful"):
    add("Auto" + tag, "battle", tag.lower(), 3)
add("InitialAp+1A InitialAp+1B InitialAp+1C InitialAp+1D", "battle", "ap", 1)
add("DeadEnergy DeadEnergyII BootyHunter", "kill", "ap", 3)
add("SweetKill", "kill", "heal", 50)
add("AP+1Attack Energy", "base", "ap", 1)
add("AP+1Parry", "parry", "ap", 1)
add("AP+1TurnStart", "turn", "ap", 1)
add("APOnCounter", "counter", "ap", 2)
add("APonBreak", "breakEnemy", "ap", 9)
add("EnergyBreak", "breakEnemy", "ap", 3)
add("BurningBreak", "breakEnemy", "burn", 3, "target")
add("APOnCrit", "skillCritical", "ap", 2, limit="turn")
add("APOnBurn", "appliedBurn", "ap", 1, limit="turn")
add("APOnShield", "appliedShield", "ap", 1, "target")
for tag in ("Shell", "Rush", "Powerful"):
    add("APOn" + tag, "applied" + tag, "ap", 2, "target")
add("AttackBurn", "base", "burn", 2, "target")
add("AttackLifesteal AttackLifesteal_Weapon", "base", "heal", 15)
add("AttackShield", "base", "shield", 1, limit="turn")
add("Dodger", "perfectDodge", "ap", 1, limit="turn")
add("HealingCounter", "counter", "heal", 25)
add("HealingParry", "parry", "heal", 3)
add("HealOnCrit", "critical", "heal", 2)
add("JumpRecovery", "jumpCounter", "ap", 1)
add("Recovery", "turn", "heal", 10)
add("Masks_GainAPOnMaskSwitch", "maskChange", "ap", 1)
add("ShellStrike", "base", "shell", 1)
add("PowerfulStrike", "base", "powerful", 1)
add("DefenslessStrike", "base", "defenseless", 1, "target")
add("MarkOnBaseAttack", "base", "mark", 1, "target")
add("CounterBurn", "counter", "burn", 5, "target")
add("ShieldOnCounter", "counter", "shield", 1)
add("EnergizingHeal", "healingAlly", "ap", 2, "target")
add("AcceleratorHeal", "healingAlly", "rush", 1, "target")
add("VersatileHealer", "healingAlly", "ap", 2, limit="turn")
add("EffectivSupport", "item", "ap", 2)
add("PatientFighter", "skip", "ap", 2)
add("BloodyBullet", "weakPoint", "ap", 1)
for suffix, trigger, n in [
    ("OnAttack", "base", 3), ("OnCounter", "counter", 2),
    ("OnParry", "parry", 1), ("OnFreeAimShot", "aim", 1),
    ("ForetellOnCrit", "critical", 1), ("ForetellOnApplyMark", "appliedMark", 3)
]:
    add("Foretell_Apply" + suffix, trigger, "foretell", n, "target")
add("Foretell_ApplyOnTurnStart", "turn", "foretell", 1, "enemies")

for mask in ("Agile", "Balanced", "Caster", "Heavy", "Almighty"):
    add("Masks_Start" + mask, "battle", mask.lower(), 1)
add("Masks_PowerfulOnBalanced", "balanced", "powerful", 3)
add("Masks_RegenOnCaster", "caster", "regen", 3)
add("Masks_RushOnAgile", "agile", "rush", 3)
add("Masks_ShellOnHeavy", "heavy", "shell", 3)
add("Masks_GainAPAllAlliesOnAlmightySwitch", "almighty", "ap", 2, "others")
add("Masks_Overcharge+APOnAllies", "upgraded", "ap", 1, "others")
add("Stance_StartOnVStance", "battle", "virtuose", 1)
add("Stance_CounterSwitchToVStance", "counter", "virtuose", 1)
add("Stance_AttackOffensive", "base", "offensiveIfNone", 1)
add("Stance_AttackDefensive", "base", "defensiveIfNone", 1)
add("Stance_StancelessSwitchToOStance", "turn", "offensiveIfNone", 1)
add("Stance_StancelessSwitchToDStance", "turn", "defensiveIfNone", 1)
add("Stance_CleanseVirtuose", "virtuose", "cleanse", 1)
add("Stance_APOnSwitch", "stanceChange", "ap", 1)
add("Stance_HealOnSwitch", "stanceChange", "heal", 5)
for element in ("Fire", "Earth", "Ice", "Lightning", "Light"):
    op = element.lower() + "Stain"
    add("Stains_Attack" + element + "+", "base", op, 1)
    if element != "Light":
        add("Stains_" + element + "Start", "battle", op, 1)
    if element in ("Fire", "Earth", "Ice"):
        add("Stains_" + element + "StainOnTurnStart", "turn", op, 1)
add("Stains_APOnConsumption", "stainUse", "ap", 1)
add("Stains_EarthAppliesShield", "earthUse", "shield", 1)
add("Stains_GainAPOnLightStainConsumption", "lightUse", "ap", 1)
add("Stains_ApplyBurnStackPerFireStainOnAttack", "base", "burnPerFire", 2, "target")
add("Foretell_AttackGainMoonCharge", "base", "moon", 1)
add("Foretell_GivesAPOnConsumingCharge", "chargeUse", "ap", 1)
add("Foretell_GainAPPerMoonChargeOnTurnStart", "turn", "apPerMoon", 1)
add("Foretell_GivesSunChargesOnCounterAttack", "counter", "sun", 2)
add("Foretell_ApplyBurnPerSunChargeOnCounterAttack", "counter", "burnPerSun", 1, "target")
add("Foretell_AttackApplyBurnPerSunCharge", "base", "burnPerSun", 1, "target")
add("Foretell_InstantReplayOnTwilight", "twilight", "play", 1)
add("Foretell_SunSkillsCharge+", "sunSkill", "sun", 1)
add("Foretell_MoonSkillsCharge+", "moonSkill", "moon", 1)
add("Perfection_+APRankUp Perfection_GainAPOnRankUp", "rankUp", "ap", 1)
add("Perfection_-APRankDown", "rankDown", "loseAP", 1)
add("Perfection_APOnPerfectionLoss", "perfectionLoss", "ap", 1)

# The combat gauge uses hundredths of a charge. Read the balance value
# again at export time and reject unexplained drift rather than rounding.
PERCENT_SETTINGS = {
    "GradientBreak": ("GradientBreak_GradientCharges", 50),
    "GradientStacker": ("GradientStacker_BaseAttackGradientCharges", 15),
    "GradientChargesOnParry": ("GradientChargesOnParry_Charges", 5),
    "GradientParry": ("GradientParry_GradientAmount", 5),
    "GradientOnCrit": ("GradientOnCrit_GradientChargeOnCrit", 20),
    "GradientOnBurn": ("GradientOnBurn_GradientChargeOnBurn", 20),
    "GradientWeakness": ("GradientWeakness_GradientChargeOnWeakness", 15),
    "GradientMark": ("GradientMark_GradientChargeOnMark", 20),
    "GradientOnStun": ("GradientOnStun_GradientChargeOnStun", 5),
    "Stains_GainGradientChargeOnStainConsumption":
        ("Stains_GainGradientChargeOnStainConsumption_GradientChargeGainAmount", 5),
    "GradientHeal": ("GradientHeal_PercentHealPerPoint", 10),
}
for name, event, limit in [
    ("GradientBreak", "breakEnemy", "always"), ("GradientStacker", "base", "always"),
    ("GradientChargesOnParry", "parry", "always"), ("GradientParry", "parry", "always"),
    ("GradientOnCrit", "critical", "turn"), ("GradientOnBurn", "appliedBurn", "turn"),
    ("GradientWeakness", "weakness", "turn"), ("GradientMark", "hitMarked", "turn"),
    ("GradientOnStun", "hitStunned", "always"),
    ("Stains_GainGradientChargeOnStainConsumption", "stainSpent", "always")
]:
    add(name, event, "grantGradient", PERCENT_SETTINGS[name][1], limit=limit)
add("GradientHeal", "gradientSpent", "heal", PERCENT_SETTINGS["GradientHeal"][1])
add("GradientEnergy", "gradientSpent", "ap", 1)
add("GradientPointOnCrit", "critical", "grantGradient", 5)
add("GradientTint", "item", "grantGradient", 5)
add("BaseShield", "turn", "shieldIfEmpty", 1)
add("Solidifying", "belowHalf", "shield", 2, limit="battle")
add("SolidifyingMeditation", "skip", "shield", 1)
add("Stance_ShieldDStance", "defensive", "shield", 1)
add("Stance_ShieldOnOSstance", "offensive", "shield", 1)
add("Stance_VirtuoseDoubleShields", "virtuose", "doubleShields", 1, "others")
add("ShieldAllHeroesOnHeavy", "heavy", "shield", 1, "others")
add("ShieldOnShell", "appliedShell", "shield", 1, "target")
add("Foretell_ShieldOnTurnStartWhenSunCharge", "turn", "shieldIfSun", 1)
add("Foretell_ApplyForetellOnShieldBreakPerSunCharge", "shieldLost", "foretell", 5, "target")

# Value is percentage, AP amount, or number of final damage inputs per target.
SKILLS = {
    "HealingLight": ("light", 30), "Revitalization": ("revitalize", 40),
    "Rebirth": ("rebirth", 30), "PhoenixFlame": ("phoenix", 50),
    "MarkingShot_Gustave": ("shot", 1), "Sabotage": ("shot", 1),
    "CripplingTsunami": ("tsunami", 1), "ParadigmShift": ("shift", 3),
    "FromFire_Gustave": ("fire", 3), "GuardDown": ("guardDown", 3),
    "Intervention": ("intervention", 4), "SpeedUp": ("speedUp", 3),
    "Sanctuary": ("sanctuary", 2), "TreeOfLife": ("tree", 50),
    "VirtuoseStrike": ("damageOnly", 5), "Combo1_Julie": ("damageOnly", 2),
    "RadiantStrike": ("damageOnly", 1),
    "Combo1_Gustave": ("criticalCharge", 5), "StrikeStorm_Gustave": ("criticalCharge", 6),
    "PerfectBreak_Gustave": ("lightningBreak", 1), "PerfectRecovery_Gustave": ("recovery", 50),
    "Powerful_Gustave": ("powerful", 3), "MezzoForte": ("mezzo", 2)
}
for level, amount in enumerate((3, 5, 7)):
    SKILLS[f"Consumable_Energy_Level{level}"] = ("energy", amount)
# Six Health/Revive rows have a conflicting raw enemy selector. Withhold them.
CONFLICTS = {
    "ReviveWithRegen": "Regen duration: tooltip 3 turns vs setting 2",
    "GradientCounterCharge": "Counter gain: tooltip 10 percent vs setting 5 percent",
}
TARGETS = {"SingleEnemyAlive": "oneFoe", "AllEnemies": "foes", "AllEnemiesAlive": "foes",
           "SingleAllyAlive": "oneAlly", "SingleAllyDead": "fallen", "AllAllies": "allies",
           "": "unspecified"}
DOMAINS = {"Resources": "resource", "Targeting": "targeting", "Damage / status": "damageStatus",
           "Lifecycle": "life", "Defense": "defense", "Timing": "timing"}


def parts(s):
    return s.split(" | ") if s else []


def unique(values):
    return list(dict.fromkeys(values))


def index(rows, key):
    result = {r[key]: i for i, r in enumerate(rows)}
    if len(result) != len(rows):
        raise ValueError("Ambiguous index " + key)
    return result


def group(rows, key):
    result = defaultdict(list)
    for row in rows:
        result[row[key]].append(row)
    return result


def scaled(value, factor):
    return int((Decimal(str(value)) * factor).to_integral_value(rounding=ROUND_CEILING))


def charge_bonuses(raw):
    """Read the immediate charge gain at the reviewed per-hit call site."""
    wanted = {"BP_Battle_SkillScript_Gustave_Combo1": 1627,
              "BP_Battle_SkillScript_Gustave_StrikeStorm": 1642,
              "BP_Battle_SkillScript_Gustave_PerfectBreak": 1482}
    bonuses = {}
    with (raw / "actions.jsonl").open(encoding="utf-8-sig") as stream:
        for line in stream:
            pkg = json.loads(line)
            owner = pkg["path"].rsplit("/", 1)[-1]
            if owner not in wanted:
                continue
            (script,) = [f for f in pkg["items"] if f.get("name") == "OnActionEffect"]
            expr = script["operands"][str(wanted[owner])]
            if expr[0] != "context" or expr[2][:2] != ["call", "ChangeCharge"]:
                raise ValueError("Review charge call for " + owner)
            (arg,) = expr[2][2]
            if arg[0] != "int" or not 0 < arg[1] <= 10 or owner in bonuses:
                raise ValueError("Ambiguous charge value for " + owner)
            bonuses[owner] = arg[1]
    if bonuses.keys() != wanted.keys():
        raise ValueError("Missing charge source")
    return bonuses


def encode(db, raw):
    bonuses = charge_bonuses(raw)
    db.row_factory = sqlite3.Row

    def rows(table, order="rowid"):
        return list(db.execute(f'SELECT * FROM "{table}" ORDER BY {order}'))

    build = rows("provenance")[0]["steam_build"]
    if str(build) != BUILD:
        raise ValueError("Review mechanic mappings for the new build before importing")
    seq = rows("sequences", "asset")
    seq_id = index(seq, "sequence")
    index(seq, "asset")
    settings = rows("balance", "[group], setting")
    luminas = {r["setting"]: Decimal(str(r["value"])) for r in settings if r["group"] == "Luminas"}
    for name, (key, expected) in PERCENT_SETTINGS.items():
        if luminas[key] * 100 != expected or RULES[name]["amount"] != expected:
            raise ValueError("Review balance evidence for " + name)
    skills_balance = {r["setting"]: Decimal(str(r["value"])) for r in settings
                      if r["group"] == "MainCharacterSkills"}
    for key, expected in {"PerfectRecovery_Gustave_BaseHeal": "0.5", "PerfectRecovery_Gustave_PerfectionPerQte": "1",
                          "Powerful_PerfectionPerQte": "1", "MezzoForte_BaseAPGain": "2",
                          "MezzoForte_APGainPerQTE": "1"}.items():
        if skills_balance[key] != Decimal(expected):
            raise ValueError("Review QTE parameters for " + key)
    by_setting = defaultdict(list)
    for i, r in enumerate(settings):
        by_setting[r["setting"]].append(i)
    handlers = rows("functions", "asset, handler")
    by_owner = defaultdict(list)
    by_asset = defaultdict(list)
    for i, f in enumerate(handlers):
        by_owner[f["blueprint"]].append(i)
        by_asset[f["asset"]].append(i)

    def refs(r, family=None):
        names, keys = parts(r["sequences"]) if "sequences" in r.keys() else [], parts(r["balance_keys"])
        resolved = [i for k in keys for i in by_setting[k] if not family or settings[i]["group"] == family]
        missing = [k for k in keys if not any(i in resolved for i in by_setting[k])]
        missing += [n for n in names if n not in seq_id]
        return [seq_id[n] for n in names if n in seq_id], resolved, missing

    functions = []
    for f in handlers:
        ss, balance, _ = refs(f)
        functions.append(dict(owner=f["blueprint"], name=f["handler"], calls=parts(f["calls"]),
                              sequences=ss, settings=balance))

    def evidence(r, family, ids):
        ss, balance, missing = refs(r, family)
        sig = parts(r["signals"]) if "signals" in r.keys() else []
        sig.extend(s for i in ids for s in parts(handlers[i]["signals"]))
        calls = parts(r["effects"] if "effects" in r.keys() else r["effect_calls"])
        return dict(functions=ids, sequences=ss, settings=balance, calls=calls, missing=missing,
                    domains=unique(DOMAINS.get(s, "other") for s in sig))

    passive_rows = rows("passives", "id")
    pids = index(passive_rows, "id")
    if missing := (RULES.keys() | CONFLICTS.keys()) - pids.keys():
        raise ValueError(f"Missing passives: {sorted(missing)}")
    passives = [dict(key=p["id"], rule=RULES.get(p["id"]), conflict=p["id"] in CONFLICTS,
                     triggers=parts(p["event_folders"]) + parts(p["handlers"]),
                     evidence=evidence(p, "Luminas", by_asset[p["asset"]])) for p in passive_rows]
    pictos = [dict(key=p["id"], cost=p["cost"], passive=pids[p["passive_id"]]
                   if p["link"] == "explicit" else None) for p in rows("pictos", "id")]
    weapons = [dict(key=key, slots=[[w["slot"], pids[w["passive_id"]]] for w in effects])
               for key, effects in group(rows("weapon_effects", "id, slot"), "id").items()]
    skills = []
    skill_rows = rows("skills", "id")
    if missing := SKILLS.keys() - index(skill_rows, "id").keys():
        raise ValueError(f"Missing skills: {sorted(missing)}")
    for r in skill_rows:
        program, value = SKILLS.get(r["id"], ("native", 0))
        conflict = r["id"].startswith(("Consumable_Health_", "Consumable_Revive_"))
        cost = {"Skill": "ap", "Item": "item", "GradientAttack": "gradient"}[r["type"]]
        hits = re.findall(r"\b(\d+) hits?\b", r["description"] or "", re.I)
        ev = evidence(r, "MainCharacterSkills", by_owner[r["script"]])
        if program in {"criticalCharge", "lightningBreak"} and r["script"] not in bonuses:
            raise ValueError("Missing skill charge bonus")
        skills.append(dict(key=r["id"], bonus=bonuses.get(r["script"]), character=r["character"], cost=cost, price=r["ap"],
                           target=TARGETS[r["target"]], program=program, value=value,
                           conflict=conflict, hitHint=int(hits[0]) if len(hits) == 1 else None,
                           qte="GetLastSkillComboInfo" in ev["calls"], evidence=ev))

    actions = rows("enemy_actions", "asset, handler")
    by_actor = defaultdict(list)
    moves = []
    for i, r in enumerate(actions):
        by_actor[r["blueprint"]].append(i)
        ids = [j for j in by_asset[r["asset"]] if handlers[j]["handler"] == r["handler"]]
        moves.append(dict(owner=r["blueprint"], name=r["handler"], allHeroes=bool(r["all_heroes"]),
                          cues=parts(r["cue_keys"]), evidence=evidence(r, "EnemySkills", ids)))
    enemies = []
    for r in rows("enemies", "id"):
        owners = [r["actor"]] + parts(r["ancestors"])
        enemies.append(dict(key=r["id"], boss=bool(r["boss"]), flying=bool(r["flying"]),
                            level=r["level"], hpScale=str(r["hp_scale"]), speedScale=str(r["speed_scale"]),
                            affinity=r["affinities"] or "", actions=unique(i for o in owners for i in by_actor[o]),
                            sequences=[seq_id[n] for n in parts(r["sequences"]) if n in seq_id]))

    notifies = group(rows("notifies", "asset, link_value"), "asset")
    clips = []
    clip_id = {}
    for table in ("animations", "montages"):
        for r in rows(table, "asset"):
            path = r["asset"]
            if path in clip_id:
                raise ValueError("Ambiguous animation asset")
            clip_id[path] = len(clips)
            notes = [dict(key=n["notify"] or "", position=str(n["link_value"]), offset=str(n["offset"]),
                          duration=str(n["duration"])) for n in notifies[path]]
            clips.append(dict(key=r["animation" if table == "animations" else "montage"],
                              montage=table == "montages", duration=str(r["length_s"]), rate=str(r["rate_scale"]),
                              sections=str(r["sections"]) if table == "montages" else "", notifies=notes))

    tracks = {t: group(rows(t, order), "asset") for t, order in [
        ("animation_links", "start_ms"), ("time_scaling", "tick"), ("events", "tick"),
        ("decision_points", "tick"), ("plans", "from_tick"), ("deadlines", "from_tick")]}
    party = {p["asset"] for p in rows("party_attacks")}
    sequences = []
    for s in seq:
        path = s["asset"]
        hz = int(s["ticks_per_second"])
        if hz != s["ticks_per_second"]:
            raise ValueError("Non-integral sequence rate")
        sections = [dict(clip=clip_id.get(a["animation_path"]), startUs=scaled(a["start_ms"], 1000),
                         stopUs=scaled(a["end_ms"], 1000), reversed=bool(a["reversed"]),
                         active=bool(a["active"]), rate=str(a["rate"])) for a in tracks["animation_links"][path]]
        speeds = [dict(tick=k["tick"], ppm=scaled(k["speed"], 1000000), interpolation=k["interpolation"],
                       active=bool(k["active"])) for k in tracks["time_scaling"][path]]
        markers = [dict(tick=e["tick"], state={"outside playback": "outside"}.get(e["state"], e["state"]),
                        category=e["category"], handlers=parts(e["handlers"]), calls=parts(e["calls"]))
                   for e in tracks["events"][path]]
        points = [dict(tick=p["tick"], handler=p["handler"] or "", uses=parts(p["signals"]),
                       calls=parts(p["calls"]), evidence=p["evidence"], channel=p["channel"],
                       actionIndex=p["action_index"]) for p in tracks["decision_points"][path]]
        edges = group(tracks["deadlines"][path], "from_tick")
        beats = []
        for p in tracks["plans"][path]:
            deps = edges.pop(p["from_tick"])
            if any(d["ticks_per_second"] != hz for d in deps):
                raise ValueError("Clock mismatch")
            beats.append(dict(tick=p["from_tick"], baseline=p["baseline"],
                              edges=[dict(kind=d["consumer"], afterTick=d["to_tick"]) for d in deps]))
        if edges:
            raise ValueError("Unassigned dependency")
        sequences.append(dict(key=s["sequence"], startTick=s["start_tick"], endTick=s["end_tick"],
                              hz=hz, groupAttack=path in party, sections=sections, speeds=speeds,
                              markers=markers, points=points, beats=beats))
    return dict(build=str(build), handlers=functions, skills=skills, passives=passives, pictos=pictos,
                weapons=weapons, moves=moves, enemies=enemies, clips=clips, sequences=sequences,
                settings=[dict(family=r["group"], key=r["setting"], decimal=str(r["value"])) for r in settings])


def export_flow(raw, db, output):
    """Map scanner PCs to indices. Resolve graph entries in the same asset only."""
    functions = {}
    for family in ("actors", "engine", "actions", "passives"):
        with (raw / (family + ".jsonl")).open(encoding="utf-8-sig") as f:
            for line in f:
                asset = json.loads(line)
                for item in asset["items"]:
                    if item["type"] != "Function":
                        continue
                    key = (asset["path"], item["name"])
                    if key in functions:
                        raise ValueError("Duplicate function")
                    functions[key] = item["steps"]
    # The catalog excludes shared event graphs. Append those after the handlers.
    keys = [tuple(row) for row in db.execute("SELECT asset, handler FROM functions ORDER BY asset, handler")]
    keys.extend(sorted(functions.keys() - set(keys)))
    ids = {key: n for n, key in enumerate(keys)}
    addresses = {key: {s[0]: i for i, s in enumerate(body)} for key, body in functions.items()}
    with output.open("w", encoding="utf-8") as f:
        f.write("[")
        for k, (asset, name) in enumerate(keys):
            body = []
            for pc, op, dest, entry, calls, _, _ in functions[asset, name]:
                target = addresses[asset, name][dest] if dest is not None else None
                graph = None
                if entry is not None:
                    (fn,) = [n for n in calls if n.startswith("ExecuteUbergraph_")]
                    graph = dict(fn=ids[asset, fn], index=addresses[asset, fn][entry])
                body.append(dict(pc=pc, op=op, dest=target, graph=graph, calls=calls))
            if k:
                f.write(",")
            json.dump(dict(owner=asset.rsplit("/", 1)[-1], name=name, body=body), f, separators=(",", ":"))
        f.write("]")


def report(c, path):
    path.parent.mkdir(exist_ok=True, parents=True)
    with path.open("w", encoding="utf-8", newline="") as f:
        out = csv.writer(f)
        out.writerow(["kind", "id", "model", "evidence or blocker"])
        for p in c["passives"]:
            r = p["rule"]
            note = CONFLICTS.get(p["key"], " / ".join(p["triggers"]))
            out.writerow(["passive", p["key"], "callback" if r else "needs host",
                          str(r) if r else note])
        for s in c["skills"]:
            out.writerow(["skill", s["key"], s["program"],
                          "target conflict" if s["conflict"] else s["target"]])
        for p in c["pictos"]:
            out.writerow(["picto", p["key"], "link" if p["passive"] is not None else "unresolved",
                          c["passives"][p["passive"]]["key"] if p["passive"] is not None else ""])
        for w in c["weapons"]:
            for slot, idx in w["slots"]:
                p = c["passives"][idx]
                out.writerow(["weapon", f"{w['key']} / {slot}", "callback" if p["rule"] else "needs host", p["key"]])
        for e in c["enemies"]:
            out.writerow(["boss" if e["boss"] else "enemy", e["key"], "candidate moves",
                          f"{len(e['actions'])} handlers / {len(e['sequences'])} sequences"])
        for m in c["moves"]:
            out.writerow(["handler", m["owner"] + "." + m["name"], "needs host", " / ".join(m["evidence"]["calls"])])
        for t in c["sequences"]:
            out.writerow(["sequence", t["key"], "timing", f"{len(t['beats'])} beats / {len(t['points'])} decisions"])
        for a in c["clips"]:
            out.writerow(["montage" if a["montage"] else "animation", a["key"], "metadata",
                          f"{len(a['notifies'])} notifies"])


if __name__ == "__main__":
    directory, output, coverage, raw, flow = map(Path, sys.argv[1:])
    with sqlite3.connect((directory / "catalog.sqlite").resolve().as_uri() + "?mode=ro", uri=True) as db:
        data = encode(db, raw)
        export_flow(raw, db, flow)
    output.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")
    report(data, coverage)
    print(f"Exported build {data['build']}: {len(RULES)} callback and {len(SKILLS)} skill programs")

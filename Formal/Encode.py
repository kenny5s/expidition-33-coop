"""Export local catalog data for Lean. No asset strings are ever compiled."""
import csv
import json
import re
import runpy
import sqlite3
import sys
from collections import defaultdict
from decimal import Decimal, ROUND_CEILING
from pathlib import Path

BUILD = "23765773"
# A reviewed rule describes one callback, not a claim that all native listeners
# or their ordering are known. Do not infer effects from localized prose.
RULES = {}


def add(keys, trigger, op, amount, scope="owner", limit="always", *, draw=None):
    for key in keys.split():
        if key in RULES:
            raise ValueError("Duplicate rule " + key)
        RULES[key] = dict(trigger=trigger, scope=scope, op=op, amount=amount, limit=limit, modifiers=[], perk=None, talent=None, technique=None, draw=draw, hitRule=None, intercept=None, reaction=None, skillRule=None)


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

# Incoming effects, conditional hits and support reactions. The conditions
# are applied to the pre-hit target, before a status can be removed.
add("PowerfulHeal", "healingAlly", "powerful", 1, "target")
add("ProtectingHeal", "healingAlly", "shell", 1, "target")
add("HealingMark", "hitMarked", "heal", 25, limit="turn")
add("HealingFire", "hitBurning", "heal", 25, limit="turn")
add("HealOnBurn", "hitBurning", "heal", 2)
add("HealOnHitIfFrozen", "hitFrozen", "heal", 20)
add("HealOnWeakness", "weakness", "heal", 2)
add("HealingStun", "hitStunned", "heal", 5)
add("StunEnergy", "hitSkillStunned", "ap", 1)
add("DefreezeAndHealOnTurnStart", "turn", "thaw", 60)
add("SlowingAttack", "base", "slow", 1, "target")
add("PowerlessStrike", "base", "powerless", 1, "target")
add("BurnOnCrit", "critical", "burn", 1, "target")
add("WeakSpotMark", "weakPoint", "mark", 1, "target")
add("BreakMomentum", "breakEnemy", "play", 1)
add("AttackPlayAgain", "base", "play", 1)
add("BaseAttackToHeavy", "base", "heavy", 1)
add("Masks_GainAPOnDMGTakenOnHeavy", "damaged", "heavyAP", 1)
add("Masks_SwitchToAlmightyOnBreak", "breakEnemy", "almighty", 1)
add("Stance_VirtuoseHealAllies", "virtuose", "heal", 20, "others")
add("Stance_VirtuoseOnShieldBreak", "brokeShield", "virtuose", 1)
add("Stance_StancelessPowerful", "turn", "stancelessPower", 3)
add("Stains_GenerateStainsOnGradientAttack", "gradientCast", "lightStain", 1)
add("Stains_+RandomStainOnHeal", "healingSkill", "lightStain", 1)


# Perfection gain/loss policies, dealt and received modifiers, and lethal
# guards are evaluated by the meter reducer instead of signal callbacks.
for key, perk in {
    "PerfectDefense": "defense", "PerfectDefenseB": "defense",
    "Perfection_IncreasedDamageOnRankD": "onlyD", "Perfection_AlwaysCritOnRankS": "critS",
    "Perfection_BurnDamagePerRank": "burnPower", "Perfection_SurvivorRankA": "surviveA",
    "Perfection_ImmortalRankS": "surviveS", "Perfection_MinC": "minC",
    "Perfection_NoPerfectionLossButNoDamageIncrease": "noLoss",
    "Perfection_RankLossOneByOne": "oneLost", "Perfection_HalfLostOnHit": "halfLost",
    "Perfection_NoPerfectionLossOnPowerlessEnemy": "powerlessGuard",
    "Perfection_CountersPerfection+": "counter", "Perfection_Attackx2": "base",
    "Perfection_DoubleOnFreeAimShots": "aim", "Perfection_Parryx2": "parry",
    "Perfection_Dodgex2": "dodge", "Perfection_OnTurnStart": "turn", "Perfection_x2": "twice",
    "Perfection_DoublePerfectionVSBurn": "perBurn", "Perfection_Perfection+1OnCrit": "critical",
    "Perfection_Perfection+1OnBurn": "burning", "Perfection_Perfection+1OnPowerful": "powerful",
    "Perfection_Perfection+1OnPowerlessEnemy": "powerless",
}.items():
    add(key, "other", "rankRule", 0)
    RULES[key]["perk"] = perk

for rank, code in zip("CBAS", range(2, 6), strict=True):
    add("Perfection_StartRank" + rank, "battle", "setRank", code)
add("Perfection_StartRankSButNoHeal", "battle", "setRank", 5)
RULES["Perfection_StartRankSButNoHeal"]["perk"] = "sealed"
add("AureoleRankSToD", "rankUp", "aureoleOnS", 1)
add("StartD", "turn", "setRank", 1)
add("Perfection_RankUpOnCounter", "counter", "raiseRank", 1)
add("Perfection_RankUpOnMark", "appliedMark", "raiseRank", 1)
add("Perfection_SwitchRankSOnBreak", "breakEnemy", "setRank", 5)
add("Perfection_BurnOnBaseAtkPerRank", "base", "rankBurn", 2, "target")
add("Perfection_AttackLifestealOnD", "base", "healAtD", 20)


# Foretell passives with a persistent policy or a stack-dependent callback.
FATE = {
    "HealOnApply": "healApply", "ApplyBurnEveryXForetell": "burnThird",
    "ApplyBurnPerSunChargeOnConsume": "burnOnSpend", "MarkOnConsume": "markOnSpend",
    "DoubleChargeGain": "doubleCharge", "ExtendTwilight": "extend",
    "ExtendOrIncreaseTwilight": "extendOrPower", "SunSkillsDMG+PerForetell": "stopMoon",
    "ChangeTwilightAlwaysCrit": "twilightCrit", "TwilightFreeAimDMG+": "twilightAim",
    "OnTwilightBurnDMG+": "twilightBurn", "DarkConversionOnTwilight": "dark",
    "DontRemoveMarkOnTwilight": "keepMark", "MoonSkillsAlwaysCritOnMoon": "moonCrit",
    "ApplyMaxForetellOnSunSkills": "sunMax", "HealEfficiencyPerMoonCharge": "healMoon",
    "CurseSelfButDMG+": "curse", "TowerFreeAimDMG+": "tower",
    "OnlyDeathEmpress": "deathEmpress", "OnlyJusticeChariot": "justiceChariot",
    "OnlyFoolTower": "foolTower", "SunAPIncrease": "extraSunAP",
    "ConsumeOnBaseAttack": "baseSpend", "FreeAimShotsConsumeForDMG+": "aimSpend",
    "AttackConsumeToApplyBurn": "burnInstead", "AttackConsumeToApplyBurnMoonCharge": "moonBurn",
    "AttackConsumeSunCharge": "sunAttack", "AttackConsumeBurnToApplyForetell": "rawSunDebit",
    "ConsumeChargesOnFreeAim": "aimCharges", "BaseAttackConsumeAllAPOnTwilight": "consumeAP",
    "ApplyBurnOnHitTakenOnSun": "sunHit", "HealOnTurnStartConsumeMoonCharge": "healTurn",
}
FATE = {"Foretell_" + suffix: kind for suffix, kind in FATE.items()}
FATE.update(TwilightForetellNotConsumed="keepStacks", ChargesBalance="balance", FourthHitForetell="onFourth")
for key, talent in FATE.items():
    add(key, "other", "fateRule", 0)
    RULES[key]["talent"] = talent
add("Foretell_Justice+AP", "drawJustice", "ap", 1)
add("Foretell_ChariotPlayTwice", "drawChariot", "play", 1)
add("Foretell_OnTwilightSwitchApplyMarkAOE", "twilight", "mark", 1, "enemies")
add("Foretell_ResetCurseOnTwilight", "twilight", "resetCurse", 6)
add("RandomChargeTurnStart", "turn", "randomCharge", 1)

SCIEL = {
    "AllSet": ("allSet", 3), "FortunesFury": ("fortunefury", 1), "DarkCleansing": ("cleanDark", 3),
    "Doom": ("doom", 3), "EndSlice": ("endSlice", 1), "CardWeaver": ("weaver", 1),
    "Harvest": ("harvest", 1), "PlentifulHarvest": ("plentiful", 2), "SealedFate": ("sealedFate", 5),
    "SearingBond": ("searing", 1), "ShadowBringer": ("bringer", 10), "SpectralSweep": ("sweep", 2),
    "TwilightDance": ("dance", 4), "Postponed": ("delayed", 2), "Foretelling2": ("focus", 1),
    "GrimPrediction": ("grim", 1), "ShadowDrop": ("drop", 1), "DarkAbsorption": ("absorption", 1),
    "OurSacrifice": ("sacrifice", 1),
}


def verify_foretell(luminas, skills):
    for table, expected in [(luminas, {
        "Foretell_HealOnApply_HealPerForetell": "0.05",
        "Foretell_ApplyBurnPerSunChargeOnConsume_BurnStackPerSunCharge": 2,
        "Foretell_ApplyBurnEveryXForetell_BurnStackInterval": 3,
        "Foretell_ConsumeOnBaseAttack_DamageMultiplier": "1.3", "Foretell_Justice+AP_APGain": 1,
        "Foretell_CurseSelfButDMG+_CurseDuration": 4, "Foretell_FreeAimShotsConsumeForDMG+_DamageMultiplier": 2,
        "Foretell_SunSkillsDMG+PerForetell_DamageIncreasePerForetell": "0.1",
        "Foretell_AttackConsumeSunCharges_ForetellAmount": 5, "Foretell_HealEfficiencyPerMoonCharge_HealIncrease": "0.3",
        "Foretell_ConsumeChargesOnFreeAim_MoonChargeDamageMultiplier": 5,
        "Foretell_ConsumeChargesOnFreeAim_SunChargeForetellAmount": 5, "Foretell_ResetCurseOnTwilight_CurseDuration": 6,
        "Foretell_ApplyMaxForetellOnSunSkills_MaxForetell": 10, "Foretell_OnTwilightBurnDMG+_BurnDamageMultiplier": 2,
        "Foretell_HealOnTurnStartConsumeMoonCharge_HealPercent": "0.2",
        "Foretell_ApplyBurnOnHitTakenOnSun_BurnStackAmount": 1, "_TwilightDamageIncreaseOnSunSkill": "0.5",
        "Foretell_ExtendTwilight_TwilightDurationExtend": 1, "Foretell_BaseAttackConsumeAllAPOnTwilight_DamageIncreasePerAP": "0.5",
        "Foretell_TwilightFreeAimDMG+_TwilightFreeAimDamageMultiplier": 2, "ChargesBalance_DamageMultiplier": 2,
    }), (skills, {
        "Generic_MaxForetell": 20, "Sciel_Foretell_TwilightDamageBonusPerCharge": "0.25",
        "FocusedForetell_BaseForetell": 2, "FocusedForetell_ForetellIfTarfet0": 3,
        "DarkAbsorption_BaseHeal": "0.3", "DarkAbsorption_HealPercentPerForetell": "0.05",
        "Harvest_BaseHeal": "0.4", "Harvest_HealPercentPerForetell": "0.05",
        "SpectralSweep_ForetellPerHit": 1, "SpectralSweep_ForetellPerCrit": 2,
        "SearingBond_Foretell": 5, "ShadowBringer_BaseForetell": 1, "Postponed_InitiativeReductionPerForetell": 100,
        "EndSlice_BaseDamage": 10, "EndSlice_DamageIncreasePerForetell": "0.2",
    })]:
        for key, amount in expected.items():
            if table.get(key) != Decimal(amount):
                raise ValueError("Review Foretell evidence for " + key)


def check_sciel(key, package, action):
    """Pin selected branches, including independent draws and delayed payouts."""
    steps, expr = action["steps"], action["operands"]

    def require(ok):
        if not ok:
            raise ValueError("Review Foretell script for " + key)

    calls = {name for row in steps for name in row[4]}
    if key not in {"AllSet", "FortunesFury", "DarkCleansing"}:
        require("DealDamages" in calls)
    if key in {"DarkAbsorption", "Harvest", "ShadowDrop", "GrimPrediction", "OurSacrifice",
               "SealedFate", "PlentifulHarvest", "Postponed", "TwilightDance"}:
        require("ConsumeForetell" in calls)
    if key == "Doom":
        for pc, tag in zip((1830, 1971, 2112), ("Powerless", "Defenseless", "Slow"), strict=True):
            row, = (r for r in steps if r[0] == pc)
            require(any(ref.endswith("BP_BattleBuff_" + tag) for ref in row[6]))
        require([expr[str(pc)][2][2][1] for pc in (1393, 1463, 1533)] == [["int", i] for i in range(3)])
    elif key == "ShadowBringer":
        require([r[0] for r in steps if "Array_Random" in r[4]] == [780, 1101, 1579])
        require(expr["1317"] == ["guard", ["local", "CallFunc_DealDamages_HasHit"]] and "ApplyForetell" in calls)
    elif key == "SealedFate":
        require(expr["1679"][2][1] == "Not_PreBool" and expr["1679"][2][2][0][-1] == ["field", "IsCriticalHit"]
                and expr["1730"][2][2] == [["local", "CallFunc_DealDamages_HasHit"], expr["1679"][1]]
                and expr["1768"] == ["guard", expr["1730"][1]] and expr["1959"][2][2][1] == ["int", 1])
    elif key == "SpectralSweep":
        require(expr["2129"][2][-1] == ["field", "IsCriticalHit"] and "ApplyForetell" in calls)
    elif key == "PlentifulHarvest":
        require(expr["3697"][2][2] == [["local", "Local_ForetellToConsume"], ["field", "ForetellConsumed"]])
        require({"Divide_IntInt", "Percent_IntInt", "Array_Shuffle", "GainAP"} <= calls and
                expr["864"][2][2][0] == expr["1284"][2][2][0] == ["field", "ForetellConsumed"])
    elif key in {"TwilightDance", "Postponed"}:
        guard = expr["1790" if key == "TwilightDance" else "1848"][2]
        require(guard[1] == "BooleanAND" and guard[2][0] == ["field", "HasHitAtLeastOnce"])
        if key == "TwilightDance":
            require(expr["2605"][2][2] == [["int", 1]] and "IsInTwilightMode" in calls)
        else:
            require("RemoveInitiative" in calls and expr["2285"][2][2][0] == expr["2052"][2][2][-1])
    elif key == "CardWeaver":
        helper, = [f for f in package["items"] if f.get("name") == "PropagateForetell"]
        require({"ApplyForetell", "Force Play Again", "GetAllEnemies"} <= {y for s in helper["steps"] for y in s[4]})
    elif key == "OurSacrifice":
        require(expr["740"][2][2][0] == ["decimal", "1.0"] and "NotEqual_ObjectObject" in calls)
    elif key in {"AllSet", "DarkCleansing"}:
        require(expr["610" if key == "AllSet" else "2537"][2][1:] == [["name", "TurnDuration"], ["int", 3]])
    elif key == "FortunesFury":
        require(any(ref.endswith("BP_Buff_FortunesFuryDMGBuff") for r in steps for ref in r[6]))
    elif key in {"Harvest", "DarkAbsorption"}:
        require("RecoverHP" in calls)
        if key == "DarkAbsorption":
            require(expr["502"] == ["guard", ["field", "HasHit"]] and
                    expr["3201"][1:] == [["field", "HasHit"], ["local", "CallFunc_DealDamages_HasHit"]] and
                    not any(e[0] == "guard" for pc, e in expr.items() if 3147 < int(pc) < 3622) and
                    expr["887"][2][2][0] == expr["3622"][2][2][1] == ["field", "ForetellToConsume"])
        else:
            require(expr["2149"][2][2] == [["local", "Local_ForetellToConsume"], ["field", "ForetellConsumed"]])
    elif key == "SearingBond":
        require(sum("ApplyForetell" in r[4] for r in steps) == 2 and "HasBuffOfClass" in calls)
    elif key == "Foretelling2":
        require("ApplyForetell" in calls and "GetForetellCountOnCharacter" in calls)


def verify_ranks(luminas, skills):
    def require(table, key, expected):
        if table.get(key) != Decimal(str(expected)):
            raise ValueError("Review rank balance for " + key)

    for i, rank in enumerate("DCBAS"):
        require(skills, "Verso_Perfection_Rank" + rank + "Multiplier", [1, 1.25, 1.5, 2, 3][i])
        require(luminas, "Perfection_BurnOnBaseAtkPerRank_BurnAmountOnRank" + rank, 2 * (i + 1))
        require(luminas, "Perfection_BurnDamagePerRank_BurnDamageMultiplierOnRank" + rank, 1 + i / 2)
        for variant in ("PerfectDefense", "PerfectDefenseB"):
            require(luminas, "Perfection_" + variant + "_RankDefense" + rank, Decimal(5-i) / 5)
    for key, expected in {
        "AttackLifestealOnD_PercentHeal": "0.2", "AttackPerfection+_NewPerfection": 4,
        "CountersPerfection+_CounterPerfectionMultiplier": 2, "Dodgex2_NewPerfection": 2,
        "DoubleOnFreeAimShots_NewPerfection": 2, "Parryx2_newPerfection": 2,
        "OnTurnStart_NewPerfectionOnTurnStart": 2, "StartRankSButNoHeal_HealNewAmount": 0,
        "IncreasedDamageOnRankD_RankDMultiplier": "1.5", "DoublePerfectionVSBurn_BurnPerfectionIncrease": 1,
        "NoPerfectionLossButNoDamageIncrease_RankDamageMultiplier": 1,
        "PerfectDefense_RankDamageDealtMultiplier": 1, "PerfectDefenseB_RankDamageDealtMultiplier": 1,
    }.items():
        require(luminas, "Perfection_" + key, expected)
    for tag in ("Crit", "Burn", "Powerful", "PowerlessEnemy"):
        require(luminas, "Perfection_Perfection+1On" + tag + "_PerfectionBonus", 1)
    require(luminas, "Survivor_SetHpValue", 1)
    for key, expected in {
        "Leadership_BaseApGain": 2, "Leadership_ApGainPerQTE": 1, "Leadership_OverchargeApGain": 1,
        "Leadership_RankLossAmount": -1, "PerfectRecovery_BaseHeal": "0.5",
        "PerfectRecovery_OverchargeHealMultiplier": 2, "PerfectRecovery_PerfectionPerQte": 1,
        "Powerful_BasePowerfuLDuration": 3, "Powerful_IncreasedPowerfulDuration": 5,
        "Powerful_PerfectionPerQte": 1, "QuickStrike_PerfectionBonus": 10,
        "FromFire_HealPercentage": "0.2", "LightHolder_OverchargeAPGain": 2, "Overcharge_NewHpValue": 1, "DefiantStrike_HpPercentLoss": "0.3",
    }.items():
        require(skills, key, expected)


def adjust(keys, axis, delta, gate="always", units="one", *, status=None, element=None):
    """Signed percentages, or flat points for cost, shield and resource channels."""
    for key in keys.split():
        if key not in RULES:
            add(key, "other", "modifier", 0)
        mods = RULES[key]["modifiers"]
        if any(m["axis"] == axis and m["gate"] == gate for m in mods):
            raise ValueError("Duplicate adjustment " + key)
        mods.append(dict(axis=axis, gate=gate, units=units, delta=delta, status=status, element=element))


for suffix, tag in {"Burn": "burning", "Stun": "stunned", "Blight": "blight", "Bound": "bound",
                    "Charm": "charm", "Curse": "curse", "Dizzy": "dizzy", "Exhaust": "exhaust",
                    "Frozen": "frozen", "Inverted": "inverted", "Silenced": "silenced"}.items():
    adjust("Anti" + suffix, "immunity", 1, status=tag)

adjust("DoubleAP", "extraAP", 1)
adjust("EffectiveHeal", "healReceived", 100)
adjust("Stance_Heal+OnDStance", "healReceived", 30, "defensive")
adjust("Stance_OffensiveBurnStacks", "burnStacks", 100, "offensive")
adjust("Stance_VirtuoseDoubleBurn", "burnStacks", 100, "virtuose")
adjust("ShieldBreaker", "extraShieldsBroken", 1)
adjust("APDiscount", "discount", 1)
adjust("HealAPCost-", "discount", 1, "healing")
adjust("SunAPDiscount", "discount", 1, "sunSkill")
adjust("SupportSkillsCostReduced", "discount", 1, "support")
adjust("Mask_APCost-1OnCaster Masks_CasterAPCost-1", "discount", 1, "caster")
adjust("Masks_SupportSkillsCostReducedOnCaster", "discount", 2, "casterSupport")
for style in ("Agile", "Balanced", "Heavy", "Almighty"):
    key = "Masks_APCost-1IfAlmighty" if style == "Almighty" else "Masks_" + style + "APCost-1"
    adjust(key, "discount", 1, "requires" + style)
for element in ("Fire", "Ice", "Lightning", "Earth", "Physical", "Light", "Dark", "Void"):
    adjust("Skills" + element + "DMG+", "dealt", 20, "skillElement", element=element.lower())
    if element in ("Fire", "Ice", "Lightning", "Earth", "Physical"):
        adjust(element + "APCost-", "discount", 1, "element", element=element.lower())

adjust("AugmentedAttack AugmentedAttack_Weapon SniperWorlf", "dealt", 50, "base")
adjust("SniperWorlf", "dealt", -50, "aim")
adjust("AugmentedAim AugmentedAim_Weapon", "dealt", 50, "aim")
adjust("BackAtYou CounterUpdragdeB DMG+CounterAttack IncreaseCounterDamage", "dealt", 50, "counter")
adjust("CounterUpdragdeA", "dealt", 25, "counter")
adjust("CounterUpdragdeC", "dealt", 75, "counter")
adjust("CounterDamagePerShield", "dealt", 50, "counter", "shields")
adjust("PowerfulShield", "dealt", 10, units="shields")
adjust("BurnDamage", "dealt", 50, "burn")
adjust("GradientFighter", "dealt", 25, "gradient")
adjust("DoubleThird", "dealt", 100, "thirdHit")
adjust("LastStand", "dealt", 50, "belowTen")
adjust("Stand", "dealt", 25, "fullHP")
adjust("SoloFighter", "dealt", 50, "solo")
adjust("Teamwork", "dealt", 10, "teamAlive")
adjust("Warming", "dealt", 5, units="turns")
adjust("Tainted", "dealt", 15, units="statuses")
adjust("DamagePerSunCharge", "dealt", 20, units="sun")
adjust("Foretell_DMG+PerMoonCharge", "dealt", 25, units="moon")
adjust("Foretell_AttackDMG+PerForetell", "dealt", 30, "base", "foretell")
adjust("Masks_DMG+OverchargedSkills", "dealt", 30, "upgraded")
adjust("Masks_CritDMG+OnBalanced", "dealt", 30, "balancedCrit")
adjust("DoubleFreeAimDamageAlmighty", "dealt", 100, "aimAlmighty")
adjust("Masks_DMG+FreeAimIfNotAlmighty", "dealt", 100, "aimOtherMask")
adjust("ReducedDamageOnHeavy", "taken", -50, "heavy")
adjust("Stance_VirtuoseDoubleDMG", "dealt", 100, "virtuoseBurn")
adjust("Stains_IncreaseDMGPerLightStain", "dealt", 20, "skill", "light")
adjust("Stains_IncreaseBurnDMGPerFireStain", "dealt", 30, "burn", "fire")
for suffix, element in [("Fire", "fire"), ("Earth", "earth"), ("ICE", "ice"), ("Thunder", "lightning")]:
    adjust("Stains_" + suffix + "DMGUp", "dealt", 10, "element", element, element=element)
for key, tag, rate in [("FrozenAffinity", "frozen", 25), ("BurnAffinity", "burning", 25),
                       ("StunBoost", "stunned", 30)]:
    adjust(key, "dealt", rate, "targetStatus", status=tag)
adjust("ExhaustAffinity", "dealt", 50, "selfStatus", status="exhaust")
adjust("CursedPower", "dealt", 30, "selfStatus", status="curse")
adjust("BreakDMG+ BreakSpecialist", "breakPower", 50)
adjust("BreakSpecialist", "dealt", -20)
adjust("Breaker", "breakPower", 25)
adjust("SimpleBreaker", "breakPower", 50, "base")
adjust("BreakShot", "breakPower", 50, "aim")
adjust("BreakingCounter", "breakPower", 50, "counter")
adjust("GradientBreaker", "breakPower", 50, "gradient")
adjust("BreakDamageOnBurn", "breakPower", 25, "targetStatus", status="burning")
adjust("BreakDamageOnSlow", "breakPower", 25, "targetStatus", status="slow")
adjust("BreakDamageOnCrit", "breakPower", 25, "critical")
adjust("BreakDamageOnWeakness", "breakPower", 25, "weakness")
adjust("Stance_DefensiveBreakDamage", "breakPower", 100, "defensive")
adjust("Masks_DoubleBreakDMGOnAlmighty", "breakPower", 100, "almighty")
adjust("Stains_IncreaseBreakDMGPerEarthStain", "breakPower", 30, units="earth")
adjust("AlwaysCritOnCounterDamage", "criticalChance", 100, "counter")
adjust("CritChanceBurn", "criticalChance", 25, "targetStatus", status="burning")
adjust("CritChanceOnDefenseless", "criticalChance", 25, "targetStatus", status="defenseless")
adjust("CritChanceOnStunned CriticalBreak", "criticalChance", 100, "targetStatus", status="stunned")
adjust("CritPerBurn", "criticalChance", 5, units="burn")
adjust("CriticalCursedPower", "criticalChance", 25, "selfStatus", status="curse")
adjust("CritCHanceOnWeak", "criticalChance", 25, "weakness")
adjust("CriticalMoment", "criticalChance", 50, "belowThirty")
adjust("LastStandCritical", "criticalChance", 100, "solo")
adjust("Stains_FullCritIfFullStain", "criticalChance", 100, "fullStains")
adjust("Masks_AlwaysCritOnAlmighty", "criticalChance", 100, "almighty")
adjust("Masks_CritChanceOnAgile", "criticalChance", 50, "agile")
adjust("Stance_FullCritIfStanceless", "criticalChance", 100, "stanceless")
adjust("Stance_CritChanceOffensive", "criticalChance", 50, "offensive")
adjust("Stance_CritChanceDefensive", "criticalChance", 50, "defensive")

# The source stores some increases as a multiplier and others as a delta.
# Validate each linked setting in its explicitly reviewed unit.
# Replay on the wearer in native callback order, before advancing to the
# next strike. Durations are turns. A stack count is not a duration.
add("AutoBurn", "battle", "timedBurn", 3)
add("AutoCurse", "battle", "curse", 4)
add("BreakingStrong", "breakEnemy", "powerful", 3)
add("CleasLife", "turn", "cleanHeal", 100)
add("CounterDefenseless", "counter", "defenseless", 3, "target")
add("CritAppliesBurn", "critical", "timedBurn", 3, "target")
add("DefenselessOnBreak", "breakEnemy", "defenseless", 3, "target")
add("EmpoweringDeath", "death", "powerful", 3, "others")
add("FreeAimForwardWheel", "aim", "spinOne", 1)
add("FreezeOnLowHP", "atMostThirty", "freeze", 3, "enemies", "battle")
add("GradientOnBuff", "buffGiven", "grantGradient", 10, limit="turn")
add("GreatFireBreak", "breakEnemy", "doubleBurn", 2, "target")
add("HealOnBuff", "buffGiven", "heal", 15)
add("MarkOnBreak", "breakEnemy", "mark", 1, "target")
for tier, percentage in (("High", 40), ("Medium", 25), ("Low", 10)):
    add("Perfection_HealRankDown" + tier, "rankDown", "heal", percentage)
add("Perfection_PowerlessOnS", "rankS", "powerless", 3, "enemies")
add("Perfection_StartRankBButLessHP", "battle", "startB", 50)
add("PowerfulMark", "hitMarked", "powerful", 3)
add("PowerlessMark PowerlessOnMarking", "appliedMark", "powerless", 3, "target")
add("PowerlessOnCounter", "counter", "powerless", 3, "target")
add("RewardingMark", "hitMarked", "ap", 2, limit="turn")
add("Shortcut", "belowThirty", "play", 1, limit="battle")
add("SlowOnBreak", "breakEnemy", "slow", 3, "target")
for name, effect in (("Power", "powerful"), ("Precision", "precision"), ("Rush", "rush"), ("Shell", "shell")):
    add("Sos" + name, "belowHalf", effect, 5, limit="battle")
add("TimeTint", "energyTint", "rush", 3, "target")
add("UnfreezeAndHeal", "turn", "thaw", 30)
add("WeaknessGain", "weakness", "ap", 1, limit="turn")

adjust("BestDefense", "dealt", 50)
adjust("BonusHealthNoDefense Confident", "taken", -50)
adjust("BestDefense BonusHealthNoDefense", "lockParry", 1)
adjust("BestDefense BonusHealthNoDefense ParryDamageNoDodge", "lockDodge", 1)
adjust("BreakDamageOnBaseAttack", "breakPower", 100, "base")
adjust("BreakingAttack", "baseBreak", 1, "base")
adjust("BypassAffinities", "bypass", 1)
adjust("ComboAttack1 ComboAttack2 ComboAttack3", "extraHits", 1, "base")
adjust("ConfidentFighter", "dealt", 30)
adjust("Confident ConfidentFighter", "blockHeal", 1)
adjust("DamageBonusOnRevive", "dealt", 30, units="revivals")
adjust("DamageOnPerfectionRank", "dealt", 25, units="promotions")
adjust("DoubleBurn", "burnStacks", 100)
adjust("EmpoweringJumps", "dealt", 100, "counter", "jumps")
adjust("EvasiveHealer", "healDealt", 100, "untouched")
adjust("FirstLife", "dealt", -20, "laterLife")
adjust("FirstLife", "dealt", 25, "firstLife")
adjust("FreeAimBreaksMoreShields", "extraShieldsBroken", 1, "aim")
adjust("GlassCanon", "dealt", 25)
adjust("GlassCanon", "taken", 25)
adjust("Immaculate", "dealt", 30, "untouched")
adjust("IncreaseCritDamage", "dealt", 25, "critical")
adjust("LongerDodge", "dodgeWindow", 25)
for status in ("Powerful", "Rush", "Shell"):
    adjust("Longer" + status, status.lower() + "Turns", 2)
adjust("Painter", "convertVoid", 1, "element", element="physical")
adjust("ParryDamageNoDodge", "dealt", 5, units="parries")
adjust("ParryHelper", "parryWindow", 25)
adjust("ParrySpecialist", "dealt", 100, "counter")
adjust("ParrySpecialist", "parryWindow", -25)
adjust("PiercingShot", "dealt", 25, "aim")
adjust("PiercingShot", "pierceAim", 1, "aim")
adjust("PowerDodgeCombo", "dealt", 5, units="dodges")
for element in ("Dark", "Earth", "Fire", "Ice", "Light", "Physical", "Thunder"):
    adjust(element + "Coat", "resist", 1, "element",
           element="lightning" if element == "Thunder" else element.lower())
for element in ("Dark", "Physical", "Void"):
    adjust("SkillsConversionTo" + element, "convert" + element, 1, "skill")
adjust("SkillsLightToPhysical", "convertPhysical", 1, "skillElement", element="light")

# One report per callback, including failed rolls. The report identifies
# the wearer, opponent, passive and position in the host's draw stream.
for name, op, duration in (("BurnShot", "timedBurn", 5), ("FrozenShot", "freeze", 5),
                           ("InvertShot", "invert", 5), ("StunShot", "stun", 5),
                           ("PowerbreakerShot", "powerless", 3)):
    add(name, "aim", op, duration, "target", draw="shot")
for name, op, scope in (("BurningDodge", "timedBurn", "target"),
                        ("DefenseBreakerDodge", "defenseless", "target"),
                        ("PowerRiserDodge", "powerful", "owner"),
                        ("DefenseRiserDodge", "shell", "owner")):
    add(name, "dodge", op, 5 if name in ("BurningDodge", "PowerRiserDodge") else 3, scope, draw="evade")
add("LuckyAim", "weakPoint", "ap", 1, draw="weakPoint")
add("DodgeSpecialist", "dodge", "ap", 1, draw="native")
adjust("DodgeSpecialist", "dodgeWindow", -25)
add("AttackBurnWhilePowerful", "strike", "timedBurn", 3, "target", draw="whilePowerful")
add("FreeAimEnergy", "aim", "ap", 1, draw="native")
add("FreeAimBurnShot", "aim", "timedBurn", 3, "target", draw="aim20")
add("FreeAimInvertedShot", "aim", "invert", 5, "target", draw="aim33")
add("FreeAimMarkingShot", "aim", "mark", 1, "target", draw="aimMark")
add("StayMarked", "hitMarked", "mark", 1, "target", draw="delayedMark")
for name, op in (("Powerful", "powerful"), ("Precision", "precision"), ("Shell", "shell"), ("Speed", "rush")):
    add("FreeAim" + name, "aim", op, 3, draw="aim20")
add("Masks_WheelSpinOnAttack", "base", "wheelDraw", 0, draw="slot")
add("Masks_WheelSpinOnFreeAimShot", "aim", "wheelDraw", 0, draw="slot")
add("Masks_APOnAlmighty", "almighty", "almightyAP", 3)
add("Masks_AttackAP-ButAlmighty", "base", "maskOnBase", 1)
add("Masks_BestialMeter+OnParrybutResetOnDMG", "parry", "parrySpin", 1)
add("AttackSunItemMoon", "base", "sunMoon", 1)
add("PowerfulOnShell", "appliedShell", "linkedPower", 1, "target")
add("RushOnPowerful", "appliedPowerful", "linkedRush", 1, "target")
add("ShellOnRush", "appliedRush", "linkedShell", 1, "target")

MULTIPLIERS = set("""
BestDefense BreakDamageOnBaseAttack DoubleBurn EvasiveHealer GlassCanon IncreaseCritDamage
SoloFighter EffectiveHeal Stance_Heal+OnDStance Masks_DMG+FreeAimIfNotAlmighty
Masks_CritDMG+OnBalanced GradientBreaker BreakDamageOnBurn BreakDamageOnCrit
BreakDamageOnWeakness BreakDamageOnSlow IncreaseCounterDamage DoubleFreeAimDamageAlmighty
ReducedDamageOnHeavy DoubleThird BreakSpecialist SimonimOvercharge Stains_ConsumeDarkStainsOnAttackDMG+
""".split())


def verify_adjustments(name, keys, settings):
    mods = RULES.get(name, {}).get("modifiers", [])
    if not mods or not keys:
        return
    if name == "Warming":
        if settings["Warming_MaxStack"] != 5:
            raise ValueError("Review warming cap")
        keys = [k for k in keys if k != "Warming_MaxStack"]
    if name == "DodgeSpecialist":
        keys = [k for k in keys if k != "DodgeSpecialist_APGainChance"]
    if name == "ComboAttack1":
        if len(keys) != 2 or settings[keys[1]] != 1:
            raise ValueError("Review Combo Attack increments")
        keys = keys[:1]
    if name == "PowerDodgeCombo":
        if settings["PowerDodgeCombo_MaxStack"] != 10:
            raise ValueError("Review dodge cap")
        keys = [k for k in keys if k != "PowerDodgeCombo_MaxStack"]
    # Locks and shield bypass are script calls without separate data rows.
    mods = [m for m in mods if m["axis"] not in ("lockDodge", "lockParry", "pierceAim")]
    for key, m in zip(keys, mods, strict=True):
        raw = settings[key]
        if m["axis"] == "immunity":
            expected = 100
        elif m["axis"] == "blockHeal":
            expected = 0
        elif m["axis"] == "parryWindow":
            expected = Decimal(m["delta"]) / 100
        elif m["axis"] in ("extraAP", "extraShieldsBroken", "extraHits", "powerfulTurns", "rushTurns", "shellTurns"):
            expected = m["delta"]
        elif m["axis"] == "discount":
            expected = -m["delta"]
        else:
            expected = Decimal(m["delta"]) / 100 + int(name in MULTIPLIERS or name == "ParrySpecialist")
        if raw != expected:
            raise ValueError(f"{name}: review {key} = {raw}, expected {expected}")


MAELLE = {
    "BreakingRules": ("rulesBreak", 2), "BurningCanvas": ("canvas", 5), "Degagement": ("degagement", 1),
    "Egide": ("egide", 2), "FencersFlurry": ("flurry", 1), "FireRise": ("rise", 1),
    "FleuretFury": ("fleuret", 3), "Gommage": ("gommage", 1), "GuardUp": ("guardUp", 3),
    "GustaveSMemoire": ("memoire", 8), "InvigoratingFire": ("invigorate", 2), "LastChance": ("lastChance", 1),
    "MomentumStrike": ("momentum", 1), "OffensiveSwitch": ("switchAttack", 1), "Payback": ("payback", 1),
    "Percee": ("percee", 1), "Pyrolyse": ("pyrolyse", 3), "RainOfFire": ("rain", 2),
    "Revenge": ("revenge", 1), "Stendhal": ("stendhal", 1), "SwordBallet": ("ballet", 5),
}
TECHNIQUES = {
    "Stance_PierceOnVStance": "pierce", "Stance_VirtuoseKeepMark": "keepMark",
    "Stance_BurnHealOnDStance": "burnHeal", "Stance_DefensiveSharedAP": "sharedAP",
    "Stance_DefensiveGradientCharges": "gradient", "Stance_ShieldOnParry": "parryShield",
    "BurnInVirtuose": "burn",
}
for key, technique in TECHNIQUES.items():
    add(key, "other", "stanceRule", 0)
    RULES[key]["technique"] = technique
add("Stance_AOEOnSwitch", "stanceChange", "switchAll", 1)
add("Stance_DamageSwitch", "stanceChange", "switchRandom", 1)
add("Stance_DamageSelfSwitch", "stanceChange", "switchSelf", 1)
add("Stance_VirtuoseOnLowHP", "lowLiving", "virtuose", 1, limit="battle")
add("StartBattleInStance_Offensive", "battle", "offensive", 1)
add("Stance_ShellOutVStance", "leftVirtuose", "shell", 3)
adjust("Stance_DMG+Stanceless", "attackPower", 30, "stanceless")


def verify_maelle(luminas, skills):
    for table, expected in [(luminas, {
        "Stance_ShellOutVStance_BuffDuration": 3, "Stance_BurnInVirtuose_StackToApply": 1,
        "Stance_VirtuoseOnLowHP_PercentHealthThreshold": "0.5",
    }), (skills, {
        "Maelle_OffensiveStance_DMGDealtMultiplier": "1.5", "Maelle_OffensiveStance_DMGReceivedMultiplier": "1.5",
        "Maelle_DefensiveStance_DMGReceivedMultiplier": "0.5", "Maelle_VirtuoseStance_DMGDealtMultiplier": 3,
        "BreakingRules_APGainPerShield": 1, "BurningCanvas_DamageIncreasePerBurnStack": "0.1",
        "Degagement_WeaknessDuration": 2, "Egide_TurnDuration": 2, "FencersFlurry_DefenselessDuration": 1,
        "GuardUp_ShellDuration": 3, "GustaveSMemoire_LastHitMultiplier": 2,
        "GustaveSMemoire_MarkedDamageMultiplier": "1.5", "InvigoratingFire_DamageIncreasePerBurn": "0.4",
        "LastChance_APGain": 9, "LastChance_NewHpAmount": 1, "MomentumStrike_MarkedDamageMultiplier": 2,
        "Percee_MarkedDamageMultiplier": 2, "Pyrolyse_BurnOnOvercharge": 2, "Pyrolyse_BurnPerHit": 5,
        "RainOfFire_BaseBurnPerHit": 3, "RainOfFire_OverchargeBurnPerHit": 5,
        "Revenge_DamageIncreasePerHit": "1.5", "SwordBallet_CriticalDamageMultiplier": 2,
    })]:
        for key, amount in expected.items():
            if table.get(key) != Decimal(amount):
                raise ValueError("Review Maelle setting " + key)


STANCE_COMMANDS = {
    "BreakingRules": (2000, 1), "BurningCanvas": (561, 1), "Degagement": (1528, 1), "Egide": (467, 2),
    "FencersFlurry": (1842, 1), "FireRise": (385, 3), "FleuretFury": (1747, 3), "Gommage": (561, 3),
    "GuardUp": (1256, 1), "GustaveSMemoire": (542, 3), "InvigoratingFire": (592, 1), "LastChance": (541, 3),
    "MomentumStrike": (515, 2), "OffensiveSwitch": (542, 1), "Payback": (565, 2), "Percee": (565, 2),
    "Pyrolyse": (1903, 2), "RainOfFire": (547, 1), "Revenge": (542, 2), "Stendhal": (561, 0),
    "SwordBallet": (542, 2), "GuardDown": (1208, 1), "PhoenixFlame": (1283, 1),
    "Spark": (588, 2), "PhantomStrike": (515, 2), "VirtuoseStrike": (542, 3), "MezzoForte": (693, None),
}


def check_maelle(key, package, action):
    steps, expr = action["steps"], action["operands"]
    functions = {f["name"]: f for f in package["items"] if f["type"] == "Function"}

    def require(ok):
        if not ok:
            raise ValueError("Review Maelle script for " + key)

    pc, stance = STANCE_COMMANDS[key]
    expected = {pc: (stance, key not in {"LastChance", "FleuretFury", "MezzoForte"})}
    if key == "FleuretFury":
        expected[1848] = (0, True)
        require(expr["1629"][2][2][-1] == ["int", 3])
    require({s[0] for s in steps if "SwitchStance" in s[4]} == expected.keys())
    for pc, (stance, toggle) in expected.items():
        command = expr[str(pc)]
        target = ["int", stance] if stance is not None else ["context", command[1], ["field", "CurrentStance"]]
        require(command[2][:2] == ["call", "SwitchStance"] and
                command[2][2][:3] == [target, ["bool", toggle], ["bool", True]])
    contact = ["local", "CallFunc_DealDamages_HasHit"]
    guard = {"BurningCanvas": 1974, "Degagement": 1170, "FencersFlurry": 1391, "RainOfFire": 1484,
             "OffensiveSwitch": 1554, "Pyrolyse": 1170, "Payback": 1517, "Revenge": 1429}.get(key)
    if guard is not None:
        require(expr[str(guard)] == ["guard", contact])
    if key == "FleuretFury":
        require(expr["1217"][2] == ["call", "BooleanAND", [contact, expr["1171"][1]]] and
                expr["1255"] == ["guard", expr["1217"][1]])
    if key == "GuardUp":
        require(expr["512"][2] == ["call", "Min", [["local", "CallFunc_Array_LastIndex_ReturnValue"],
                                                   ["local", "CallFunc_GetLastSkillComboInfo_SuccessCount"]]])
    if key == "FireRise":
        require(expr["286"][2] == ["call", "BooleanAND", [["field", "Should Switch to Virtuose"],
                                                       ["field", "HasHit"]]] and
                expr["324"] == ["guard", expr["286"][1]])
        require(expr["212"][2] == ["call", "Add_IntInt", [["local", "CallFunc_GetLastSkillComboInfo_SuccessCount"],
                                                         ["local", "CallFunc_GetLastSkillComboInfo_PerfectCount"]]])
    if key in {"Percee", "MomentumStrike", "Payback"}:
        price = functions["GetSkillCostOverride"]["operands"]
        if key == "Payback":
            require(price["268"][2][1] == "Subtract_IntInt" and
                    price["268"][2][2][1] == ["field", "Parry Count from Last Turn"])
            require(price["314"][2][1] == "Clamp" and price["314"][2][2][1:] == [["int", 0], ["int", 9]])
        else:
            require(price["51"][2][2][0][-1] == ["field", "CurrentStance"] and
                    price["51"][2][2][1] == ["int", 3])
            require(price["123"][1:] == [["out", "NewValue"], ["int", 2 if key == "Percee" else 4]])
    if key == "BreakingRules":
        require(expr["121"][2][2][-1] == ["int", 0] and expr["2118"] == ["guard", ["field", "IsTargetDefenceless"]])
        for pos in ("653", "1026", "1270"):
            require(expr[pos][2][1] == "Clamp" and expr[pos][2][2][1:] == [["int", 0], ["int", 9]])
    if key == "GustaveSMemoire":
        require(expr["1672"][2][2][-1] == ["int", 7])
    if key == "Gommage":
        gate = functions["ShouldBeOneShot"]
        require(sum("IsOfArchetype" in row[4] for row in gate["steps"]) == 5)
        require(gate["operands"]["150"][2] == ["call", "Not_PreBool", [
            ["context", ["local", "CharacterStats"], ["field", "IsBoss"]]]])
        require(expr["1630"] == ["guard", ["local", "CallFunc_ShouldBeOneShot_ReturnValue"]])
    if key == "Revenge":
        graph, = [f["operands"] for n, f in functions.items() if n.startswith("ExecuteUbergraph_")]
        require(graph["266"][2][2][0][-1] == ["field", "HitCountSincePreviousTurn"])
    if key == "InvigoratingFire":
        graph, = [f["operands"] for n, f in functions.items() if n.startswith("ExecuteUbergraph_")]
        require(graph["209"][2][1] == "Min" and graph["209"][2][2][-1] == ["int", 10])
    if key == "Stendhal":
        require(expr["1714"][2][2] == ["int", 5])
    for pos, call in {
        "BreakingRules": [(1317, "TryConsumeShieldPoints"), (2049, "GainAP"), (2128, "Force Play Again")],
        "Gommage": [(1644, "SetAsDeathtouch"), (1680, "DealDamages")],
        "GustaveSMemoire": [(1636, "SetIgnoreMarkedRemoval"), (1805, "AddFinalDamageMultiplier")],
        "InvigoratingFire": [(931, "TryRemoveBuffStacks")], "FireRise": [(1535, "GainAP")],
        "Stendhal": [(1629, "TryConsumeShieldPoints")], "SwordBallet": [(1563, "AddCriticalHitDamageMultiplier")],
        "Pyrolyse": [(1428, "Add_IntInt")], "GuardUp": [(512, "Min")],
    }.get(key, []):
        require(any(row[0] == pos and call in row[4] for row in steps))


STANCE_SITES = {
    "BP_BattleBuffInstance_MaelleEgide": {606: "StartInterceptingAttacksAgainstCharacter",
        1681: "StopInterceptingAttacksAgainstCharacter", 2436: "EqualEqual_ClassClass",
        2522: "Add_IntInt", 2564: "SetTurnDuration"},
    "BP_BattleBuffInstance_ParryCount": {147: "Add_IntInt"},
    "BP_BattleBuffInstance_HitCountSinceSincePreviousTurn": {10: "Greater_DoubleDouble", 132: "Add_IntInt"},
    "BP_BattleBuff_Stance_Defensive": {78: "GainAP"},
    "BP_LU_BurnInVirtuose": {435: "ChangeStackCount", 570: "ActivateBuff"},
    "BP_LU_Stance_AOEDamageOnSwitch": {377: "ReceiveDamage"},
    "BP_LU_Stance_RandomDamageOnSwitch": {139: "ReceiveDamage"},
    "BP_LU_Stance_SelfDMGOnSwitch": {125: "AddStraightDamageAsMaxHPPercent", 195: "DealDamages"},
    "BP_LU_Stance_BonusDMGOnStanceless": {312: "AddAttackPowerModifier"},
    "BP_LU_Stance_BurnHealOnDStance": {341: "GetInputDamages_Base", 386: "RecoverHP", 602: "AddDamageModifier"},
    "BP_LU_Stance_DefensiveGradientCharges": {354: "ChangeGradientGauge"},
    "BP_LU_Stance_DefensiveSharedAP": {890: "GainAP"},
    "BP_LU_Stance_VStancePierce": {275: "SetIgnoreShields"},
    "BP_LU_Stance_ShellOutVStance": {370: "ActivateBuff"},
    "BP_LU_Stance_ShieldOnParry": {144: "TryConsumeShieldPoints", 632: "AddShieldPoints"},
    "BP_LU_Stance_VirtuoseKeepMark": {332: "SetIgnoreMarkedRemoval"},
    "BP_LU_Stance_VirtuoseOnLowHP": {458: "SwitchStance", 545: "MarkBuffForRemoval"},
}


LUNE = {
    "Electrify": ("electrify", 3), "LightningDance": ("lightningDance", 6), "Thunderfall": ("thunderfall", 2),
    "ElementalGenesis": ("genesis", 8), "ElementalTrick": ("trick", 4), "Mayhem": ("mayhem", 1),
    "SkyBreak": ("skyBreak", 1), "RockSlide": ("rockSlide", 2), "ThermalTransfer": ("thermal", 2),
    "IceGust": ("iceGust", 1), "Immolation": ("immolation", 1), "Wildfire": ("wildfire", 1),
    "Hell": ("hell", 2), "StormCaller": ("storm", 0), "FireRage": ("rage", 1),
    "Terraquake": ("quake", 1), "Typhoon": ("typhoon", 1),
}

for created, extra in [("Fire", "Lightning"), ("Lightning", "Earth"), ("Earth", "Ice"), ("Ice", "Fire")]:
    add(f"Stains_{extra}On{created}", created.lower() + "Made", extra.lower() + "Stain", 1, limit="turn")
add("Stains_RandomGeneration", "aim", "randomStain", 1)
add("Stains_RandomGenerationOnAttack", "base", "randomStain", 2)
add("Stains_TurnStart+StainsIfNoStain", "turn", "emptyStains", 2)
add("Stains_FireAppliesBurn", "fireUse", "burnDraw", 1)
add("Stains_LightningAppliesRush", "lightningUse", "rushDraw", 3)
add("Stains_IceAppliesSlow", "lightUse", "slowDraw", 3)
add("Stains_Ice+IfSelfFrozen", "frozenAdded", "frozenGift", 3)
add("InstantReplayOnOverchargedHealSkills", "overchargedHeal", "play", 1)
# Both GetStainCountOfType operands are 3 (Ice), despite the second identifier.
adjust("SimonimOvercharge", "dealt", 100, units="eachElement")
adjust("Stains_ConsumeDarkStainsOnAttackDMG+", "dealt", 200, "base", "darkAttack")
adjust("Stains_OverchargeDMG+", "dealt", 20, "skill", "boostedStreak")
adjust("NoOverchargeSkillBuff", "dealt", 20, units="ordinaryStreak")
adjust("Stains_HealEfficiencyIceStains", "healDealt", 30, units="ice")
adjust("Stains_IncreaseCritChancePerFireStain", "criticalChance", 30, units="ice")


def verify_lune(luminas, skills):
    for table, expected in [(luminas, {
        "Stains_RandomGenerationOnAttack_StainsAmount": 2, "Stains_TurnStart+StainsIfNoStain_RandomStainAmount": 2,
        "Stains_Ice+IfSelfFrozen_StainsAmount": 2, "Stains_Ice+IfSelfFrozen_APAmount": 3,
        "Stains_LightningAppliesRush_SpeedDuration": 3, "Stains_IceAppliesSlow_SlowDuration": 3,
    }), (skills, {
        "Immolation_BaseBurnToApply": 3, "Immolation_OverchargeBurnStacks": 5, "ThermalTransfer_APGain": 4,
        "Hell_BurnPerHit": 5, "Wildfire_BurnOnHit": 3, "StormCaller_BaseAmountOfHits": 1,
        "StormCaller_OverchargeAmountOfHits": 2, "StormCaller_StormCallerDuration": 3,
        "Terraquake_BaseDuration": 3, "Terraquake_OverchargeDuration": 5,
        "Terraquake_BreakBarDamageMultiplier": "1.5", "Typhoon_BaseDuration": 3,
        "Typhoon_OverchargeDuration": 5, "Typhoon_HealPercent": "0.2",
        "Mayhem_OneStainDamageMultiplier": "1.15", "Mayhem_TwoStainsDamageMultiplier": "1.5",
        "Mayhem_ThreeStainsDamageMultiplier": 2, "Mayhem_FourStainsDamageMultiplier": 3,
    })]:
        for key, amount in expected.items():
            if table.get(key) != Decimal(amount):
                raise ValueError("Review Lune setting " + key)


def check_lune(key, package, action):
    steps, expr = action["steps"], action["operands"]
    functions = {f["name"]: f for f in package["items"] if f["type"] == "Function"}
    calls = {c for r in steps for c in r[4]}

    def require(ok):
        if not ok:
            raise ValueError("Review Lune script for " + key)

    def graph():
        data, = [f for name, f in functions.items() if name.startswith("ExecuteUbergraph_")]
        return data["operands"]

    def has_ref(pc, name):
        return any(r[0] == pc and any(x.endswith("/" + name) for x in r[6]) for r in steps)

    lightning = {"Electrify": (1035, 1085, 1123, 1192), "LightningDance": (1027, 1077, 1137, 1147),
                 "Thunderfall": (1476, 1526, 1586, 1596)}
    if key in lightning:
        first, test, guard, second = lightning[key]
        require([r[0] for r in steps if "DealDamageAndFeedback" in r[4]] == [first, second])
        cond = expr[str(test)]
        require(cond[2][1] == "BooleanAND" and expr[str(guard)] == ["guard", cond[1]])
        fields = [x[-1] if x[0] != "context" else x[-1][-1] for x in cond[2][2]]
        require(any("HasHit" in x for x in fields) and any("IsCriticalHit" in x for x in fields))
        if key == "Electrify":
            require(expr["273"][2][2][0] == ["int", 7])
        if key == "Thunderfall":
            require({"Array_Random", "Array_RemoveItem"} <= calls and expr["1290"][2][2][1] == ["int", 2])
            require([expr[pc][2][2][1] for pc in ("1141", "1737")] == [["int", 0], ["int", 1]])
        return
    if key != "StormCaller":
        require("DealDamages" in calls)
    if key in {"Hell", "Wildfire"}:
        base, fail, normal, builder = (858, 3198, 1541, "3463") if key == "Hell" else (777, 3206, 1460, "3327")
        edges = {r[0]: r[2] for r in steps}
        require([edges[base + 48*i] for i in range(3)] == [fail, fail, normal])
        require([expr[str(base - 34 + 48*i)][2][2][1] for i in range(3)] == [["int", i] for i in range(3)])
        require(expr[builder][2][2][2][0][1] == ["field", "CurrentCharacter"] and "ChangeStackCount" in calls)
    elif key == "ElementalGenesis":
        validate = functions["ValidateSkillAvailability"]["operands"]
        require(validate["5"][2] == ["int", 7] and validate["1692"][2][2] == [["local", "LightStainsAmount"], ["int", 1]])
        require(graph()["217"][2][2][-1] == ["int", 7] and graph()["20"][2][1] == "Array_Random")
    elif key == "ElementalTrick":
        require(expr["1464"][2][1] == "BooleanAND" and expr["1464"][2][2][1][-1] == ["field", "IsCriticalHit"]
                and expr["1524"] == ["guard", expr["1464"][1]] and "CreateStainByType" in calls)
    elif key == "Mayhem":
        require({"Array_Reverse", "ConsumeStainAtIndex", "HasFullyValidStains", "TryPerformBreakStun"} <= calls)
        require(expr["1631"][2][2][1] == ["int", 6] and expr["1902"][2][2][1] == ["int", 1])
        require(functions["HasFullyValidStains"]["operands"]["458"][2][2][-1] == ["int", 4])
        require(expr["3682"][2][2] == [expr["3644"][1], ["field", "CanBreak"]])
    elif key == "SkyBreak":
        require(graph()["274"][2][1] == "GetMaxElementType" and graph()["366"][2][1] == "Array_Random")
        require(graph()["346"][2] == ["int", 2] and "TryPerformBreakStun" in calls)
    elif key in {"RockSlide", "IceGust"}:
        require(expr["2066"][2][1] == "BooleanAND" and expr["2104"] == ["guard", expr["2066"][1]])
        if key == "IceGust":
            require(has_ref(2217, "BP_BattleBuff_Slow") and expr["2217"][2][2] == ["int", 3])
        else:
            require("TryPerformBreakStun" in calls)
    elif key == "Immolation":
        require(has_ref(1008, "BP_BattleBuff_Marked") and expr["2285"][2] == ["field", "IsTargetMarked"])
    elif key == "ThermalTransfer":
        require(has_ref(2065, "BP_BattleBuff_Burn") and expr["3106"] == ["guard", expr["3068"][1]])
        require(expr["3116"][1:] == [["field", "ShouldApplyAPGain"], ["bool", True]] and
                {"Force Play Again", "GainAP"} <= calls)
    elif key in {"Terraquake", "Typhoon"}:
        require(has_ref(747, "BP_BattleBuff_" + key) and expr["1077"][2][1] == ["name", "TurnDuration"])
    elif key == "StormCaller":
        require(has_ref(1280, "BP_BattleBuff_StormCaller") and has_ref(1583, "BP_Buff_Lune_LightningCarved_Parent"))
    elif key == "FireRage":
        require(has_ref(872, "BP_Buff_FireRage_HasTakenAnyDamage") and graph()["540"][2][1] == "GetHasTakenDamage")
        require(graph()["266"][1] == graph()["1162"][1] == "ForceSkillOnNextTurn")


# Value is percentage, AP amount, or number of final damage inputs per target.
MONOCO = {
    "AberrationBurningLight": ("burningLight", 2), "BalletCharm": ("balletCharm", 1),
    "BenisseurMortar": ("mortar", 3), "BreakPoint": ("breakPoint", 1),
    "ChalierRelentlessSword": ("relentless", 6), "ChevaliereBAoECombo": ("chevalB", 3),
    "ChevaliereCAC": ("chevalPierce", 6), "ChevaliereCAOECombo": ("chevalIce", 3),
    "ClairEnfeeble": ("enfeeble", 1), "ContorsionnisteAngryBlast": ("angry", 1),
    "CreationFromTheVoid": ("fromVoid", 3), "DanseuseWingDance": ("wing", 3),
    "DemineurThunderStrike": ("demineur", 1), "EchassierCombo": ("echassier", 2),
    "EvequeSpear": ("spear", 1), "FlyingSlashes": ("flying", 3),
    "GaultCombo": ("gault", 4), "GlaiseEarthquakes": ("glaise", 3),
    "GrosseTeteWrecking": ("wrecking", 5), "HammerSmash": ("hammer", 2),
    "HeavyCultistBloodSword": ("bloodSword", 3), "HexgaCombo": ("hexga", 2),
    "JarCombo": ("jar", 4), "LampmasterSwordOfLight": ("lamp", 1),
    "LancelierEstoc": ("estoc", 1), "LusterCombo": ("luster", 3),
    "MightyStrike": ("mighty", 2), "MoissonneuseVendange": ("vendange", 3),
    "ObscurCombo": ("obscur", 5), "OrphelinBuff": ("orphelin", 0),
    "PelerinFreshAir": ("freshAir", 0), "PotatobagBossFireShots": ("fireShots", 3),
    "PotatobagSlam": ("slam", 1), "RamasseurBonk": ("bonk", 1),
    "SaplingAbsorption": ("sapling", 3), "ThunderEstoc": ("thunderEstoc", 1),
    "ThunderThrows": ("thunderThrows", 3), "Trumpet": ("trumpet", 0),
}

# Contact, action number and branch destinations are separate observations.
MONOCO_CONTACT = {
    "AberrationBurningLight": 1344, "BalletCharm": 1628, "BreakPoint": 1225,
    "HammerSmash": 1655, "ClairEnfeeble": 1574, "ContorsionnisteAngryBlast": 2227,
    "EvequeSpear": 1655, "LancelierEstoc": 1655, "PotatobagBossFireShots": 1682,
    "RamasseurBonk": 1563, "SaplingAbsorption": 1682,
}
MONOCO_FINAL = {
    "EchassierCombo": (1574, 1630, 1668, 1), "GrosseTeteWrecking": (1574, 1630, 1668, 4),
    "HexgaCombo": (1398, 1454, 1492, 1), "ChevaliereCAOECombo": (1628, 1684, 1722, 2),
    "MoissonneuseVendange": (1628, 1684, 1722, 2),
}


def check_monoco(key, action):
    expr, steps = action["operands"], action["steps"]

    def require(ok):
        if not ok:
            raise ValueError("Review Monoco script for " + key)

    def call_at(pc, name):
        require(any(s[0] == pc and name in s[4] for s in steps))

    contact = ["local", "CallFunc_DealDamages_HasHit"]
    if key in MONOCO_CONTACT:
        require(expr[str(MONOCO_CONTACT[key])] == ["guard", contact])
    if key in MONOCO_FINAL:
        eq, both, guard, index = MONOCO_FINAL[key]
        require(expr[str(eq)][2] == ["call", "EqualEqual_IntInt", [
            ["context", ["field", "CurrentCharacter"], ["field", "CurrentActionEffectNumber"]], ["int", index]]])
        require(expr[str(both)][2] == ["call", "BooleanAND", [contact, expr[str(eq)][1]]])
        require(expr[str(guard)] == ["guard", expr[str(both)][1]])
    if key == "HeavyCultistBloodSword":
        require(expr["634"][2][2][-1] == ["int", 0] and
                any(s[0] == 690 and s[2] == 1203 for s in steps))
    if key == "ThunderThrows":
        require(expr["2363"][2][1] == "BooleanAND" and expr["2363"][2][2][0] == contact)
        require(expr["2363"][2][2][1][-1] == ["field", "IsCriticalHit"] and
                expr["2423"] == ["guard", expr["2363"][1]])
        require([s[2] for s in steps if s[0] in (231, 301, 371, 441, 511, 581)] ==
                [1054, 595, 1168, 595, 1168, 595])
    if key == "BenisseurMortar":
        require([s[2] for s in steps if s[0] in (305, 353, 401, 449, 497, 545)] ==
                [759, 1647, 759, 1647, 759, 1647])
        require(expr["648"] == ["guard", ["field", "TargetMarked"]])
    if key in {"MightyStrike", "BenisseurMortar"}:
        cmd = expr["569" if key == "MightyStrike" else "720"]
        require(cmd[2] == ["call", "OverrideCurrentMask", [["int", 5]]])
    if key == "Trumpet":
        require(expr["460"][2][-1][-1] == ["local", "CallFunc_GetLastSkillComboInfo_SuccessCount"])
        require(expr["559"][2][-1] == [["int", 0], ["int", 2]])
    if key == "GaultCombo":
        require(expr["633"] == ["guard", ["field", "HasHit"]] and expr["2337"][2] == contact)
    if key == "PelerinFreshAir":
        require(expr["86"][2] == ["decimal", "0.1"] and
                expr["302"][2][-1][0] == ["local", "CallFunc_GetLastSkillComboInfo_PerfectCount"])
    for pc, name in {
        "BreakPoint": [(1317, "AddBreakBarDamagePercentage"), (1509, "TryPerformBreakStun")],
        "ChalierRelentlessSword": [(1396, "EqualEqual_IntInt"), (1513, "AddMeterFromSkill")],
        "ChevaliereBAoECombo": [(1637, "AddCriticalHitDamageMultiplier")],
        "ChevaliereCAC": [(518, "GetCurrentShieldPoints"), (2034, "SetIgnoreShields")],
        "CreationFromTheVoid": [(626, "Array_Random"), (901, "Map_Find"), (1817, "Array_Random"), (2051, "Map_Add")],
        "HeavyCultistBloodSword": [(1006, "Round"), (1080, "FClamp"), (1135, "SetHP")],
        "JarCombo": [(765, "ActivateBuff"), (2463, "ActivateBuff")],
        "OrphelinBuff": [(437, "Add_IntInt"), (483, "Min"), (1330, "GainAP")],
        "RamasseurBonk": [(2129, "SetCurrentBreakBarDamage"), (2531, "TryPerformBreakStun")],
        "ThunderThrows": [(1127, "Array_Shuffle"), (1436, "Array_Remove"), (2160, "DealDamages"),
                          (3110, "DealDamages")],
        "Trumpet": [(856, "ApplyBuff"), (1408, "Array_RemoveItem"), (1468, "Array_Random"), (1586, "ApplyBuff")],
    }.get(key, []):
        call_at(pc, name)


def verify_monoco(luminas, skills):
    for table, expected in [(luminas, {
        "Masks_BestialMeter+OnSkillCast_MeterToAdd": 1,
        "Masks_BestialMeterRandomIncrementOnSkillCast_OverrideRemoveMeterValue": -3,
        "Masks_BestialMeterRandomIncrementOnSkillCast_OverrideAddMeterValue": 3,
        "PowerfulTint_PowerfulDuration": 3, "ShellTint_ShellDuration": 3,
        "ShieldingTint_ShieldAmount": 2, "SpeedTint_RushDuration": 3,
    }), (skills, {
        "AberrationBurningLight_BaseBurnAmount": 4, "AberrationBurningLight_OverchargeBurnAmount": 6,
        "BalletCharm_PowerlessDuration": 3, "ChevaliereBAoECombo_CriticalDamageMultiplier": "2.5",
        "ChevaliereCaC_DamageIncreasePerShield": "0.3", "ChevaliereFrozenCombo_Slowduration": 3,
        "ContorsionnisteAngryBlast_HealPercentPerEnemy": "0.1", "CreationFromTheVoid_SameTargetDamageIncrease": "0.5",
        "DanseuseWingDance_DamageBonusIfTargetBurnt": "1.5", "DemineurThunderStrike_BreakBarDamageBonus": 5,
        "DemineurThunderStrike_BreakBarDamageBonusIfOvercharge": 10, "CultistFlyingSlashes_MaxDamageMultiplier": "2.5",
        "GaultCombo_MarkDuration": 99, "GlaiseEarthquake_PowerfulDuration": 3,
        "BraseleurHammerSmash_BaseBurnStackPerHit": 3, "CultistBloodSword_HPPercentValue": "0.9",
        "CultistBloodSword_DamageIncreasePerMissingPercentHP": "0.03", "HexgaCombo_DefenselessDuration": 3,
        "HexgaCombo_OverchargeDefenslessTurnBonus": 2, "LampmasterSwordOfLight_DamageIncreasePerCast": 2,
        "JarCombo_ShellDuration": 3, "LusterCombo_RushDuration": 3, "MightyStrike_DamageMultiplierIfStunned": 2,
        "ObscurCombo_PowerlessDamageMultiplier": 2, "OrphelinPowerful_OverchargeBaseAP": 3,
        "OrphelinPowerful_PowerfulDuration": 3, "PelerinFreshAir_OverchargeHealPercentageValue": "0.4",
        "PelerinFreshAir_RegenDuration": 3, "PotatobagBossFireShots_BurnPerHit": 3,
        "PotatobagTankSlam_DamageBonusOnMarkedTarget": 2, "RamasseurBonk_BreakDamagesBonus": "0.2",
        "SaplingAbsorption_HealPercentagePerHit": "0.05", "SaplingAbsorption_HealPercentagePerHitOvercharge": "0.1",
        "PotatobagRangerThunderEstoc_DamageBonusIfEnemyStun": 6,
    })]:
        for key, amount in expected.items():
            if table.get(key) != Decimal(amount):
                raise ValueError("Review Monoco or Tint setting " + key)


def packages(raw, group):
    with (raw / (group + ".jsonl")).open(encoding="utf-8-sig") as stream:
        for line in stream:
            item = json.loads(line)
            yield item["path"].rsplit("/", 1)[-1], item["items"]


def wheel_components(raw, rows, settings):
    pkgs = dict(packages(raw, "wheel"))
    component = pkgs["BP_UniqueMechanic_TransformMasks_Component"]
    fields, = [i["fields"] for i in component if i["name"].startswith("Default__")]
    enum = pkgs["E_Transform_Masks_Mechanic"][0]["Names"]
    names = ["balanced", "heavy", "caster", "agile", "almighty"]
    if fields["MaxMeter"] != 9 or [enum[x] for x in fields["MaskList"]] != [1, 1, 2, 2, 5, 3, 3, 4, 4]:
        raise ValueError("Review default wheel")
    functions = {f["name"]: f for f in component if f["type"] == "Function"}
    for name, pc, call in [("AddMeter", 120, "Percent_IntInt"), ("AddMeter", 212, "Percent_IntInt"),
                           ("OverrideCurrentMask", 0, "Array_Find"), ("AddMeterFromSkill", 504, "AddMeter")]:
        if not any(s[0] == pc and call in s[4] for s in functions[name]["steps"]):
            raise ValueError("Review wheel script " + name)
    by_asset = {r["asset"].rsplit("/", 1)[-1]: r for r in rows if r["character"] == "Monoco" and r["type"] == "Skill"}
    result = {}
    for asset, items in packages(raw, "skills"):
        if asset not in by_asset:
            continue
        row = by_asset[asset]
        key = row["id"]
        spec, = [i["Properties"] for i in items if "MaskMechanic" in i["Name"]]
        masks = sorted(enum[x] for x in spec["AnyMaskInList"])
        if masks not in ([5], [1, 5], [2, 5], [3, 5], [4, 5]) or not 1 <= spec["AdvanceMeter"] <= 6:
            raise ValueError("Review wheel component " + key)
        boosts = [settings[x] for x in row["balance_keys"].split(" | ") if x.endswith("OverchargeDamageMultiplier")]
        if len(boosts) > 1 or any(x not in (2, 3, 5) for x in boosts):
            raise ValueError("Review upgraded multiplier " + key)
        result[key] = dict(required=names[masks[0]-1], advance=spec["AdvanceMeter"],
                           boostedDamage=int(100 * boosts[0]) if boosts else 100)
    if len(result) != 46 or len(by_asset) != 46:
        raise ValueError("Missing wheel components")
    return result


def verify_tints(raw, rows):
    pkgs = dict(packages(raw, "tints"))
    assets = {r["id"]: r["script"] for r in rows if r["type"] == "Item"}

    def defaults(pkg):
        fields, = [i["fields"] for i in pkg if i["name"].startswith("Default__")]
        return fields

    for family, owner, field, pos, op, values in [
        ("Health", "HealingTintParent", "Healthmultiplier", 1540, "RecoverHP", ("0.3", "0.65", "1")),
        ("Revive", "ReviveTint_Parent", "HealthPercentageMultiplier", 441, "Resurrect", ("0.3", "0.65", "1")),
        ("Energy", "EnergyTint_Parent", "Amount", 305, "GainAP", (3, 5, 7)),
    ]:
        parent = "BP_BS_Item_" + owner
        pkg = pkgs[parent]
        fn, = [f for f in pkg if f["name"] == "OnActionEffect"]
        if not any(s[0] == pos and op in s[4] for s in fn["steps"]):
            raise ValueError("Review Tint script " + parent)
        if family == "Health" and fn["operands"]["405"] != ["guard", fn["operands"]["305"][1]]:
            raise ValueError("Review Healing Tint recovery check")
        if family != "Energy":
            product = fn["operands"]["1494" if family == "Health" else "395"]
            if product[2] != ["call", "Multiply_DoubleDouble", [["local", "CallFunc_GetMaxHP_MaxHP"], ["field", field]]]:
                raise ValueError("Review Tint HP basis " + parent)
        for level, expected in enumerate(values):
            key = f"Consumable_{family}_Level{level}"
            variant = pkgs[assets[key]]
            base, = [i["parent"] for i in variant if i["type"] == "BlueprintGeneratedClass"]
            amount = defaults(variant).get(field, defaults(pkg).get(field))
            if not base.endswith("/" + parent + ".0") or Decimal(str(amount)) != Decimal(expected):
                raise ValueError("Review Tint strength " + key)


MASK_HANDLERS = {
    "BP_LU_Masks_BestialMeter+OnSkillCast": {671: "OverrideAddMeter"},
    "BP_LU_Masks_BestialMeterRandomIncrementOnSkillCast": {528: "RandomIntegerInRange", 620: "OverrideAddMeter"},
    "BP_LU_Masks_ReverseBestialMeter": {10: "Array_Reverse", 144: "OverrideMaskList"},
    "BP_LU_Masks_InstantReplayOnAlmighty": {125: "Force Play Again"},
    "BP_LU_Masks_InstantReviveOnDeathOnAlmighty": {252: "CheckCanResurrect", 358: "Resurrect", 450: "MarkBuffForRemoval"},
    "BP_LU_DamagePerMaskChange": {218: "Add_IntInt", 424: "AddDamageModifier"},
    "BP_LU_Masks_DMG+BonusStackOnOverchargedSkillsChain": {154: "AddDamageModifier", 185: "Add_DoubleDouble"},
}
add("Masks_BestialMeter+OnSkillCast", "other", "longerStep", 0)
add("Masks_BestialMeterRandomIncrementOnSkillCast", "other", "randomStep", 0)
add("Masks_ReverseBestialMeter", "battle", "reverseWheel", 1, limit="battle")
add("Masks_InstantReplayOnAlmighty", "almighty", "play", 1, limit="turn")
add("Masks_InstantReviveOnDeathOnAlmighty", "death", "almightyRevive", 100, limit="battle")
adjust("DamagePerMaskChange", "dealt", 25, units="maskChanges")
adjust("Masks_DMG+BonusStackOnOverchargedSkillsChain", "dealt", 30, units="maskChain")

TINT_HANDLERS = {
    "BP_LU_CleansingTint": (79, "RemoveAllBuffsOfType"), "BP_LU_HealingTintEnergy": (79, "GainAP"),
    "BP_LU_ReviveTintEnergy": (79, "GainAP"), "BP_LU_PowerfulTint": (274, "ActivateBuff"),
    "BP_LU_ShellTint": (274, "ActivateBuff"), "BP_LU_SpeedTint": (274, "ActivateBuff"),
    "BP_LU_ShieldingTint": (188, "AddShieldPoints"),
}
add("CleansingTint", "healthTint", "cleanse", 1, "target")
add("HealingTintEnergy", "healthTint", "ap", 1, "target")
add("ReviveTintEnergy", "reviveTint", "ap", 3, "target")
add("PowerfulTint", "healthTint", "powerful", 3, "target")
add("ShellTint", "healthTint", "shell", 3, "target")
add("SpeedTint", "healthTint", "rush", 3, "target")
add("ShieldingTint", "healthTint", "shield", 2, "target")


SKILLS = {
    **SCIEL, **LUNE, **MAELLE, **MONOCO,
    "UnleashCharge": ("unleash", 1), "OldLightHolder": ("oldLight", 6),
    "Blitz": ("blitz", 1), "Burden": ("burden", 1), "AngelsEyes": ("angels", 8),
    "EndBringer": ("endBringer", 6), "FromFire": ("fromFire", 3),
    "Combo1": ("versoCritical", 5), "StrikeStorm": ("versoCritical", 5),
    "PerfectBreak": ("versoBreak", 1), "MarkingShot": ("shot", 1),
    "LightHolder": ("lightHolder", 5), "PerfectRecovery": ("versoRecovery", 50),
    "Powerful": ("versoPower", 3), "DefiantStrike": ("defiant", 2),
    "Leadership": ("leadership", 2), "Overcharge": ("overcharge", 1),
    "Purification": ("cleanseSelf", 2), "QuickStrike": ("quick", 1),
    "PhantomStars": ("phantomStars", 5), "SteeledStrike": ("steeled", 13),
    "BerserkSlash": ("damageOnly", 3), "SpeedBurst": ("damageOnly", 5),
    "FollowUp": ("damageOnly", 1), "AscendingAssault": ("damageOnly", 1),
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
    "Powerful_Gustave": ("powerful", 3), "MezzoForte": ("mezzo", 2),
    "BadOmen": ("omen", 2), "FiringShadow": ("firing", 3), "DarkWave": ("wave", 3),
    "FinalPath": ("finalPath", 1), "ShadowTargeting": ("shadowMark", 2),
    "Tremor": ("strip", 1), "CrustalCrush": ("damageOnly", 5), "Earthquake": ("damageOnly", 1),
    "PhantomStrike": ("phantom", 4), "Spark": ("spark", 1),
    "AbbestMelee": ("replayAttack", 1), "BoucheclierShield": ("shellParty", 3),
    "BrulerAnchorSmash": ("damageOnly", 3), "ChapelierAxeSlash": ("shot", 3),
    "CrulerShield": ("perfectShield", 1), "StormBlood": ("damageOnly", 4),
    "PortierCrashingDown": ("damageOnly", 1), "PotierBuff": ("partyAP", 1),
    "RocherHammering": ("damageOnly", 4), "StalactCombo": ("damageOnly", 4),
    "Striker": ("damageOnly", 1), "RadiantSlash": ("damageOnly", 1)
}
for level, amount in enumerate((3, 5, 7)):
    SKILLS[f"Consumable_Energy_Level{level}"] = ("energy", amount)
# Preserve the raw selector conflict. Require an explicit native recipient in Lean.
for level, percent in enumerate((30, 65, 100)):
    SKILLS[f"Consumable_Health_Level{level}"] = ("healingTint", percent)
    SKILLS[f"Consumable_Revive_Level{level}"] = ("reviveTint", percent)
CONFLICTS = {}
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


# Guarded effects use the engine's action number, which need not equal the
# last hit index. Reject an updated branch or a different recipient call.
CONTACT_GATES = {
    "BrulerAnchorSmash": (2, "TryPerformBreakStun"),
    "ChapelierAxeSlash": (2, "ActivateBuff"),
    "StormBlood": (3, "TryPerformBreakStun"),
    "RocherHammering": (2, "TryPerformBreakStun"),
}


def check_action(skill, script):
    """Pin reviewed call sites and operand chains, without inferring reachability."""
    steps, expr = script["steps"], script["operands"]

    def require(condition):
        if not condition:
            raise ValueError("Review action evidence for " + skill)

    def site(name):
        found = [row[0] for row in steps if name in row[4]]
        require(len(found) == 1)
        return found[0]

    if skill == "UnleashCharge":
        require(site("DealDamages") < 1915 < site("ChangeCharge") < site("TryPerformBreakStun"))
        require(expr["1915"] == ["guard", ["local", "CallFunc_DealDamages_HasHit"]])
        require(expr["1976"][2][-1][1] == "GetCurrentChargeCount" and
                expr["2030"][2] == ["call", "Multiply_IntInt", [expr["1976"][1], ["int", -1]]] and
                expr["2072"][2][2] == [expr["2030"][1]])
        require(expr["1577"][2][2][1] == ["unknown", "EX_SwitchValue"] and
                expr["1734"][2][-1][2][2] == expr["1577"][1])
        return None
    if skill == "OldLightHolder":
        # Check the switch separately from the HP coefficient actually used
        # by MakeDamageBuilder. The six numbered branches set a different field.
        for index, pc in enumerate((38, 108, 178, 248, 318, 388)):
            lhs, rhs = expr[str(pc)][2][2]
            require(lhs[-1] == ["field", "CurrentActionEffectNumber"] and rhs == ["int", index])
        require(expr["942"][2][2][1] == ["decimal", "0.5"] and
                expr["988"][2][2][1] == expr["942"][1] and
                expr["1182"][2][-1][2][2] == expr["988"][1])
        require(expr["1438"] == ["guard", ["context", ["field", "SkillState"], ["field", "IsOvercharged"]]]
                and site("DealDamages") < site("GainAP"))
        return None
    if skill in CONTACT_GATES:
        index, effect = CONTACT_GATES[skill]
        eq, both = site("EqualEqual_IntInt"), site("BooleanAND")
        require(site("DealDamages") < eq < both < site(effect))
        lhs, rhs = expr[str(eq)][2][2]
        require(lhs == ["context", ["field", "CurrentCharacter"], ["field", "CurrentActionEffectNumber"]])
        require(rhs == ["int", index])
        require(expr[str(both)][2][2] == [["local", "CallFunc_DealDamages_HasHit"], expr[str(eq)][1]])
        guard = next(row for row in steps if row[0] > both)
        require(guard[1] == "PopExecutionFlowIfNot" and expr[str(guard[0])] == ["guard", expr[str(both)][1]])
        return rhs[1]
    if skill == "FiringShadow":
        consume = site("ConsumeForetell")
        require(consume < site("DealDamages") and expr[str(consume)][2][2][1] == ["int", 1])
    elif skill == "DarkWave":
        consume = site("ConsumeForetell")
        require(site("GetForetellCountOnCharacter") < site("DealDamages") < 1741 < 1787 < consume)
        require(expr["1741"][2][2][:2] == ["call", "IsLastActionEffectOfSkill"])
        require(expr["1787"] == ["guard", expr["1741"][1]])
        require(expr[str(consume)][2][2][1] == expr["861"][1] and
                expr["861"][2] == expr[str(site("GetForetellCountOnCharacter"))][1])
    elif skill == "CrulerShield":
        require(site("GetLastSkillComboInfo") < 618 < 655 < 710 < site("AddShieldPoints"))
        require(expr["618"][2] == ["call", "Conv_IntToDouble", [["local", "CallFunc_GetLastSkillComboInfo_PerfectCount"]]])
        require(expr["655"][2][:2] == ["call", "Add_DoubleDouble"] and expr["655"][2][2][1] == expr["618"][1])
        require(expr["710"][2] == ["call", "FTrunc", [expr["655"][1]]])
        require(expr[str(site("AddShieldPoints"))][2][2][0] == expr["710"][1])
    elif skill == "PotierBuff":
        require(site("GetAllAliveHeroes") < site("GetLastSkillComboInfo") < 663 < site("GainAP"))
        require(expr["663"][2] == ["call", "Add_IntInt", [
            ["local", "CallFunc_GetLastSkillComboInfo_SuccessCount"],
            ["local", "CallFunc_GetLastSkillComboInfo_PerfectCount"]]])
    elif skill == "Tremor":
        strip = site("TryConsumeShieldPoints")
        require(strip < site("DealDamages") and expr[str(strip)][2][2][0] == expr["1029"][2][2][0])
    else:
        raise ValueError("Missing evidence check for " + skill)


COST_OVERRIDES = {"PerfectBreak": 5, "PhantomStars": 5, "FollowUp": 2, "AscendingAssault": 2}
CRIT_POINTS = {"Combo1": 1, "StrikeStorm": 2}
RANK_SKILLS = {
    "Combo1", "StrikeStorm", "PerfectBreak", "MarkingShot", "LightHolder", "PerfectRecovery",
    "Powerful", "DefiantStrike", "Leadership", "Overcharge", "Purification", "QuickStrike",
    "PhantomStars", "SteeledStrike", "BerserkSlash", "SpeedBurst", "FollowUp", "AscendingAssault",
    "Blitz", "Burden", "AngelsEyes", "EndBringer", "FromFire",
}


def check_verso(key, package, action):
    """Check the distinguishing operands in the reviewed Verso handlers."""
    operands = action["operands"]
    calls = [name for row in action["steps"] for name in row[4]]

    def require(ok):
        if not ok:
            raise ValueError("Review skill evidence for " + key)

    def args(call):
        pc, = [row[0] for row in action["steps"] if call in row[4]]
        return operands[str(pc)][2][2]

    if key in COST_OVERRIDES:
        cost, = [f for f in package["items"] if f.get("name") == "GetSkillCostOverride"]
        changes = {v[1][1]: v[2] for v in cost["operands"].values()
                   if v[0] == "assign" and v[1][0] == "out"}
        require(changes["NewValue"] == ["int", COST_OVERRIDES[key]])
        if key == "PhantomStars":
            compare = cost["operands"]["486"]
            require(compare[1] == changes["Override"] and compare[2][1] == "EqualEqual_ByteByte" and
                    [arg[-1] for arg in compare[2][2]] == [["field", "OverchargeExactRank"], ["field", "CurrentRank"]])
        else:
            require(changes["Override"] == ["context", ["field", "SkillState"], ["field", "IsOvercharged"]])
    if key in CRIT_POINTS:
        require(args("AddPerfection")[0] == ["int", CRIT_POINTS[key]])
        test, guard = ("1506", "1566") if key == "Combo1" else ("1521", "1581")
        both = operands[test]
        require(both[2][1] == "BooleanAND" and both[2][2][0] == ["local", "CallFunc_DealDamages_HasHit"]
                and both[2][2][1][-1] == ["field", "IsCriticalHit"] and operands[guard] == ["guard", both[1]])
    elif key == "Overcharge":
        require(args("SetSpecificRank")[0] == ["int", 4] and args("GainAP")[0] == ["int", 9])
    elif key == "PerfectBreak":
        require(args("SetSpecificRank")[0] == ["int", 5] and
                operands["1505"] == ["guard", ["local", "CallFunc_TryPerformBreakStun_Success"]])
    elif key == "LightHolder":
        require(args("IncreaseOrDecreaseRank")[0] == ["int", 1] and "GainAP" in calls)
    elif key == "Powerful":
        require(operands["458"][2][2] == [["local", "CallFunc_GetLastSkillComboInfo_PerfectCount_1"]] and
                operands["1021"][2][2][1] == ["local", "CallFunc_GetLastSkillComboInfo_SuccessCount"] and
                args("AddPerfection")[0] == ["local", "Local_PerfectionGain"])
    elif key == "DefiantStrike":
        require(operands["1880"][2][2][0][-1] == ["field", "CurrentHP"] and
                operands["2069"][2][2][1] == ["decimal", "1.0"] and operands["2124"][2][1] == "Round")
    elif key == "QuickStrike":
        require(operands["1193"][2][2][1][-1] == ["field", "IsOvercharged"] and "AddPerfection" in calls)
    elif key == "SteeledStrike":
        graph, = [f for f in package["items"] if f.get("name", "").startswith("ExecuteUbergraph_")]
        effects = {name for step in graph["steps"] for name in step[4]}
        require({"ForceSkillOnNextTurn", "GetHasTakenDamage", "Array_Random"} <= effects and
                operands["37"][2][2][1] == ["int", 0] and operands["85"][2][2][1] == ["int", 1])
    elif key in {"PerfectRecovery", "Purification"}:
        require(args("RemoveAllBuffsOfType") == [["int", 2]])
    elif key == "Leadership":
        require("IncreaseOrDecreaseRank" in calls and "GainAP" in calls)
    elif key == "Burden":
        require(args("IncreaseOrDecreaseRank")[0] == ["int", 1] and
                operands["845"][2][1] == ["name", "TurnDuration"] and
                operands["845"][2][2][-1] == ["field", "TurnDuration"] and
                calls.index("ActivateBuff") < calls.index("MarkBuffForRemoval"))
    elif key == "AngelsEyes":
        require(args("AddPerfection")[0] == ["int", 1] and "ApplyBuff" in calls and
                operands["1612"] == ["guard", ["local", "CallFunc_DealDamages_HasHit"]])
    elif key == "EndBringer":
        require(operands["1723"][2][2] == [["field", "HasHitOnce"]] and
                operands["2202"][2][2][1] == ["int", 1] and operands["2288"][1][-1] == ["field", "TurnDuration"])
    elif key == "FromFire":
        require(operands["491"] == ["guard", ["field", "TargetWasBurn"]] and
                operands["2287"][2][1] == "BooleanOR" and "RecoverHP" in calls)
    elif key == "Blitz":
        test, = [f for f in package["items"] if f.get("name") == "ShouldBeOneShot"]
        require(test["operands"]["45"][2][2][1] == ["decimal", "0.1"] and
                calls.index("SetAsDeathtouch") < calls.index("DealDamages") < calls.index("Force Play Again"))
    if SKILLS[key][0] not in {"burden", "overcharge", "leadership", "versoPower", "versoRecovery", "lightHolder"}:
        require("DealDamages" in calls)


# Keyed by the actual Blueprint export. The four once-per-turn stain
# conversions inherit the same handler and differ in their data defaults.
LUNE_SITES = {
    "BP_BattleBuff_Typhoon": {494: "RecoverHP", 1992: "DealDamages"},
    "BP_BattleBuff_Terraquake": {1780: "DealDamages"},
    "BP_BattleBuff_TerraQuakeBreakDamage": {63: "AddBreakBarDamageMultiplier"},
    "BP_BattleBuff_StormCaller": {462: "DealDamages"},
    "BP_Buff_Lune_LightningCarved_Parent": {182: "DealDamages", 538: "Array_Contains", 630: "Delay"},
    "BP_Buff_FireRage_HasTakenAnyDamage": {327: "SpawnObject", 357: "SetIntPropertyByName"},
    "BP_LU_Stains_Stains_+StainOnSpecificStainGenerated": {889: "CreateStainByType"},
    "BP_LU_Stains_RandomGeneration": {412: "Array_RemoveItem", 492: "Array_RemoveItem", 749: "CreateStainByType"},
    "BP_LU_Stains_RandomGenerationOnAttack": {413: "Array_RemoveItem", 493: "Array_RemoveItem", 939: "CreateStainByType"},
    "BP_LU_Stains_TurnStart+StainsIfNoStain": {20: "Array_Random", 172: "CreateStainByType"},
    "BP_LU_Stains_FireAppliesBurn": {906: "ChangeStackCount", 998: "Array_Random", 1079: "ActivateBuff"},
    "BP_LU_Stains_IceAppliesSlow": {466: "Array_Random", 547: "ActivateBuff"},
    "BP_LU_Stains_LightningAppliesRush": {534: "Array_Random", 593: "ActivateBuff"},
    "BP_LU_Stains_Water+IfSelfFrozen": {113: "CreateStainByType", 499: "GainAP", 662: "IsBuffFromFamily"},
    "BP_LU_Stains_HealEfficiencyIceStains": {265: "GetStainCountOfType", 369: "ModifyAmount"},
    "BP_LU_Stains_IncreaseCritChancePerFireStain": {138: "GetStainCountOfType"},
    "BP_LU_Stains_InstantReplayOnOverchargedHealSkills": {21: "Force Play Again", 194: "HasSkillTag"},
    "BP_LU_Stains_OverchargeDMG+New": {204: "AddDamageModifier"},
    "BP_LU_NoOverchargeSkillBuff": {153: "EqualEqual_NameName", 368: "AddDamageModifier"},
    "BP_LU_SimonimOvercharge": {113: "OneOfEachStain", 221: "AddDamageModifier"},
    "BP_LU_Stains_ConsumeDarkStainsOnAttackDMG+": {837: "ConsumeStainByType"},
}


def check_lune_handler(key, pkg):
    functions = [f for f in pkg["items"] if f["type"] == "Function"]

    def require(ok):
        if not ok:
            raise ValueError("Review Lune handler for " + key)

    for pc, call in LUNE_SITES[key].items():
        matches = [f for f in functions if any(s[0] == pc and call in s[4] for s in f["steps"])]
        require(len(matches) == 1)
        if call == "GetStainCountOfType":
            require(matches[0]["operands"][str(pc)][2][2][0] == ["int", 3])
        if call == "ConsumeStainByType":
            require(matches[0]["operands"][str(pc)][2][2][0] == ["int", 6])
    if key in {"BP_Buff_FireRage_HasTakenAnyDamage", "BP_LU_Stains_OverchargeDMG+New",
               "BP_LU_NoOverchargeSkillBuff", "BP_LU_Stains_IceAppliesSlow"}:
        graph, = [f for f in functions if f["name"].startswith("ExecuteUbergraph_")]
        op = graph["operands"]
        if key == "BP_Buff_FireRage_HasTakenAnyDamage":
            require(op["10"][2][2][1] == ["int", 1] and op["133"][2][2] == [["field", "HasTakenDamage"]])
            require(op["357"][2][1:] == [["name", "TurnDuration"], ["int", 1]])
            require(any(s[0] == 327 and any(r.endswith("/BP_BattleBuff_Stun") for r in s[6]) for s in graph["steps"]))
        elif key == "BP_LU_Stains_OverchargeDMG+New":
            require(op["358"][2] == ["decimal", "2.0"] and op["428"][2] == ["decimal", "1.0"])
        elif key == "BP_LU_NoOverchargeSkillBuff":
            require(op["153"][2][2][1] == ["name", "Mayhem"])
        else:
            require(op["718"][2] == op["1049"][2] == ["int", 7])


FATE_HANDLERS = {
    "BP_LU_FourthHitForetell", "BP_LU_Foretell_GivesAPOnConsumingCharge", "BP_LU_ChargesBalance",
    "BP_LU_RandomChargeTurnStart", "BP_LU_TwilightForetellNotConsumed",
    "BP_LU_Foretell_AttackConsumeBurnToApplyForetell", "BP_LU_Foretell_AttackConsumeSunCharges",
    "BP_LU_Foretell_ApplyMaxForetellOnSunSkills",
}


def check_fate_handler(key, package):
    scripts = {f["name"]: f for f in package["items"] if f["type"] == "Function"}
    calls = {c for f in scripts.values() for r in f["steps"] for c in r[4]}

    def require(condition):
        if not condition:
            raise ValueError("Review Foretell handler for " + key)

    def expr(name):
        return scripts[name]["operands"]

    graph = "ExecuteUbergraph_" + key
    if key == "BP_LU_FourthHitForetell":
        hit = expr("ProcessDealtRawDamages")
        require(expr("IfFourthHit")["0"][2] == ["call", "Percent_IntInt", [["field", "HitCounter"], ["int", 4]]])
        require({"GetFrameCount", "IfFourthHit", "K2_SetTimerForNextTickDelegate"} <= calls)
        require(hit["299"][2][2][0] == ["field", "PreviousHitFrameCount"] and
                hit["365"][2][2][0] == ["field", "FirstFrameCount"])
        require(expr("QueueInstantForetellAndFeedback")["180"][2][2][:2] == [["field", "LastHitTarget"], ["int", 5]])
        require(expr(graph)["10"] == ["assign", ["field", "HitCounter"], ["int", 0]])
    elif key == "BP_LU_Foretell_GivesAPOnConsumingCharge":
        require(expr(graph)["247"][2] == ["call", "Less_IntInt", [
            ["local", "K2Node_CustomEvent_NewValue"], ["local", "K2Node_CustomEvent_PreviousValue"]]])
    elif key == "BP_LU_ChargesBalance":
        require("PreventTwilight" in calls and expr("AreChargesBalanced")["217"][2][1] == "EqualEqual_IntInt")
    elif key == "BP_LU_RandomChargeTurnStart":
        op = expr(graph)
        require(op["621"][2][1] == "TryConsumeCharges" and op["675"][2][1] == "RandomBool")
        for pc, channel in [("814", "AddMoonCharges"), ("968", "AddSunCharges")]:
            require(op[pc][2][1] == channel and op[pc][2][2][0] == ["int", 1])
    elif key == "BP_LU_TwilightForetellNotConsumed":
        for pc, enabled in [("103", True), ("600", False)]:
            require(expr(graph)[pc][2] == ["call", "UpdateCanConsumeForetell", [["bool", enabled]]])
    elif key == "BP_LU_Foretell_AttackConsumeBurnToApplyForetell":
        op = expr("ProcessDealtRawDamages")
        require(op["402"][2][2][1] == ["int", 5] and op["549"][2][1] == "AddSunCharges" and
                op["549"][2][2][0] == ["int", -1])
    elif key == "BP_LU_Foretell_AttackConsumeSunCharges":
        require({"ApplyForetell", "TryConsumeCharges"} <= calls)
    elif key == "BP_LU_Foretell_ApplyMaxForetellOnSunSkills":
        require(expr("ProcessDealtRawDamages")["382"][2][2][1] == ["int", 1] and
                {"ApplyForetell", "GetChargeType", "AddDamageModifier"} <= calls)
    else:
        raise ValueError("Unreviewed Foretell handler " + key)


# Check the handler sites as well as the numeric rows. A child with no
# implementation has to inherit the expected implementation on this build.
HIT_SITES = {
    "BP_LU_SosStatusEffect": {10: "GetDataTableRowFromName", 249: "MarkBuffForRemoval",
                              268: "Greater_DoubleDouble", 397: "Less_DoubleDouble"},
    "BP_LU_StatusShotParent": {113: "LessEqual_DoubleDouble", 616: "ActivateBuff"},
    "BP_LU_DodgeCanInflictStatus": {348: "Less_DoubleDouble", 761: "ActivateBuff", 1389: "ActivateBuff"},
    "BP_LU_FreeAimShotEffectParent": {214: "LessEqual_DoubleDouble", 229: "ActivateBuff", 333: "Delay"},
    "BP_LU_FreeAimShotEffect_ApplyBuffOnSelf": {179: "ActivateBuff"},
    "BP_LU_APFreeAim_50Recover": {91: "Less_DoubleDouble", 181: "Add_IntInt"},
    "BP_LU_AttackBurnWhilePowerful": {307: "RandomBoolWithWeight", 808: "ActivateBuff"},
    "BP_LU_DodgeSpecialist": {53: "GetDodgeWindowModifier", 580: "RandomBoolWithWeight", 715: "GainAP"},
    "BP_LU_FreeAimEnergy": {119: "GainAP"},
    "BP_LU_StayMarked": {15: "Delay", 192: "ActivateBuff", 237: "RandomBool"},
    "BP_LU_AttackSunItemMoon": {221: "AddSunCharges", 289: "AddMoonCharges"},
    "BP_LU_Masks_APOnAlmighty": {443: "GainAP", 746: "GainAP"},
    "BP_LU_Masks_AttackAP-ButAlmighty": {100: "Subtract_IntInt", 205: "OverrideCurrentMask"},
    "BP_LU_Masks_BestialMeter+OnParrybutResetOnDMG": {354: "AddMeter", 751: "GetStartingPosition", 796: "OverrideCurrentMeter"},
    "BP_LU_Masks_WheelSpinOnAttack": {250: "RandomIntegerInRange", 292: "OverrideCurrentMeter"},
    "BP_LU_Masks_WheelSpinOnFreeAimShot": {327: "RandomIntegerInRange", 369: "OverrideCurrentMeter"},
    **{"BP_LU_" + name: {228: "WasBuffCreatedByOuterInActionChain", 348: "SetIntPropertyByName", 523: "ActivateBuff"}
       for name in ("PowerfulOnShell", "RushOnPowerful", "ShellOnRush")},
    "BP_LU_AutoBurn": {270: "SetIntPropertyByName", 311: "ActivateBuff"},
    "BP_LU_AutoCurse": {157: "SetIntPropertyByName", 198: "ActivateBuff"},
    "BP_LU_BestDefense": {56: "AddDodgeLock", 114: "AddParryLock", 290: "AddDamageModifier"},
    "BP_LU_BonusHealthNoDefense": {10: "AddParryLock", 77: "AddDodgeLock", 114: "AddDamageModifier"},
    "BP_LU_BreakDamageOnBaseAttack": {314: "AddBreakBarDamageMultiplier"},
    "BP_LU_BreakingAttack": {157: "TryPerformBreakStun"},
    "BP_LU_BreakingStrong": {40: "ActivateBuff"},
    "BP_LU_BypassAffinities": {0: "NotEqual_ByteByte"},
    "BP_LU_CantHealButDamage50percentLess": {168: "AddDamageModifier"},
    "BP_LU_CleasLife": {115: "RecoverHP"},
    "BP_LU_ComboAttackA": {434: "Add_IntInt"},
    "BP_LU_ConfidentFighter": {312: "AddDamageModifier", 131: "ModifyAmount"},
    "BP_LU_CounterDefenseless": {245: "ActivateBuff"},
    "BP_LU_CritAppliesBurn": {204: "SetDoublePropertyByName", 363: "SetIntPropertyByName", 494: "ActivateBuff"},
    "BP_LU_DamageBonusOnRevive": {48: "Add_IntInt", 436: "AddDamageModifier"},
    "BP_LU_DamageOnPerfectionRank": {337: "Add_IntInt", 308: "AddDamageModifier"},
    "BP_LU_DefenselessOnBreak": {279: "ActivateBuff"},
    "BP_LU_DoubleBurn": {310: "GetStackCount", 506: "ChangeStackCount"},
    "BP_LU_EmpoweringDeath": {124: "GetAllPlayerCharacters", 1050: "ActivateBuff"},
    "BP_LU_EmpoweringJumps": {447: "AddDamageModifier", 597: "Add_IntInt"},
    "BP_LU_EvasiveHealer": {341: "ModifyAmount", 136: "GetCurrentShieldPoints"},
    "BP_LU_FirstLife": {332: "AddDamageModifier"},
    "BP_LU_FreeAimBreaksMoreShields": {112: "GetCurrentShieldPoints", 359: "TryConsumeShieldPoints"},
    "BP_LU_FreeAimForwardWheel": {405: "AddMeter"},
    "BP_LU_FreezeOnLowHP": {339: "SetIntPropertyByName", 508: "ActivateBuff", 1205: "LessEqual_DoubleDouble"},
    "BP_LU_GlassCanon": {307: "AddDamageModifier"},
    "BP_LU_GradientOnBuff": {378: "ChangeGradientGauge"},
    "BP_LU_GreatFireBreak": {79: "GetStackCount", 188: "ChangeStackCount"},
    "BP_LU_HealOnBuff": {608: "RecoverHP"},
    "BP_LU_Immaculate": {373: "AddDamageModifier"},
    "BP_LU_IncreaseCritDamage": {357: "AddDamageModifier"},
    "BP_LU_LongerDodge": {73: "GetDodgeWindowModifier", 224: "GetDodgeWindowModifier"},
    "BP_LU_LongerPowerful": {313: "Add_IntInt"},
    "BP_LU_LongerRush": {313: "Add_IntInt"},
    "BP_LU_LongerShell": {313: "Add_IntInt"},
    "BP_LU_MarkOnBreak": {279: "ActivateBuff"},
    "BP_LU_Painter": {205: "ModifyBaseDamageElement"},
    "BP_LU_ParryDamageNoDodge": {99: "AddDodgeLock", 304: "AddDamageModifier"},
    "BP_LU_ParryHelper": {73: "GetParryWindowModifier", 224: "GetParryWindowModifier"},
    "BP_LU_ParrySpecialist": {73: "GetParryWindowModifier", 224: "GetParryWindowModifier", 379: "AddDamageModifier"},
    "BP_LU_Perfection_HealLowOnRankDown": {263: "RecoverHP"},
    "BP_LU_Perfection_PowerlessOnS": {178: "ActivateBuff"},
    "BP_LU_Perfection_StartRankBButLessHP": {334: "SetHP"},
    "BP_LU_PiercingShot": {67: "SetIgnoreShields", 303: "AddDamageModifier"},
    "BP_LU_PowerDodgeCombo": {240: "Add_IntInt", 356: "AddDamageModifier"},
    "BP_LU_PowerfulMark": {443: "SetIntPropertyByName", 529: "ActivateBuff"},
    "BP_LU_PowerlessMark": {341: "ActivateBuff"},
    "BP_LU_PowerlessOnCounter": {331: "ActivateBuff"},
    "BP_LU_PowerlessOnMarking": {85: "ActivateBuff"},
    "BP_LU_Shortcut": {76: "Force Play Again", 461: "Less_DoubleDouble", 499: "Less_DoubleDouble"},
    "BP_LU_SkillsConversionToPhysical": {188: "ModifyBaseDamageElement"},
    "BP_LU_SkillsLightToPhysical": {209: "ModifyBaseDamageElement"},
    "BP_LU_SlowOnBreak": {279: "ActivateBuff"},
    "BP_LU_TimeTint": {117: "ActivateBuff", 572: "EqualEqual_NameName"},
    "BP_LU_UnFreezeAndHeal": {298: "RemoveBuffInstance", 736: "RecoverHP"},
    "BP_LU_WeaknessGain": {496: "GainAP"},
    "BP_LU_rewardingMark": {513: "GainAP"},
}
HIT_PARENTS = {
    **{"BP_LU_" + name: "StatusShotParent" for name in
       ("FireShot", "FrozenShot", "InvertShot", "PowerlessShot", "StunShot")},
    **{"BP_LU_Dodge" + name: "DodgeCanInflictStatus" for name in ("Burn", "Defensless", "Power", "Shell")},
    **{"BP_LU_FreeAim" + name: "FreeAimShotEffectParent" for name in ("BurnShot", "InvertedShot", "MarkingShot")},
    **{"BP_LU_FreeAim" + name: "FreeAimShotEffect_ApplyBuffOnSelf" for name in
       ("Powerful", "Precision", "Shell", "Speed")},
    **{"BP_LU_" + e + "Coat": "AffinitiesParent" for e in
       ("Dark", "Earth", "Fire", "Ice", "Light", "Physical", "Thunder")},
    **{"BP_LU_Sos" + e: "SosStatusEffect" for e in ("Power", "Precision", "Rush", "Shell")},
    "BP_LU_ComboAttackB": "ComboAttackA",
    "BP_LU_ComboAttackC": "ComboAttackA",
    "BP_LU_SkillsConversionToDark": "SkillsConversionToPhysical",
    "BP_LU_SkillsConversionToVoid": "SkillsConversionToPhysical",
    "BP_LU_Perfection_HealHighOnRankDown": "Perfection_HealMediumOnRankDown",
    "BP_LU_Perfection_HealMediumOnRankDown": "Perfection_HealLowOnRankDown",
}
HIT_SETTINGS = {
    "AlmightyConsumeBurn_DamageMultiplierPerBurn": "0.02",
    "AlmightyDoubleBurn_DamageIncreasePerAlmighty": "0.5",
    "DMG+OnAlternatingPhysicalLight_DamageMultiplier": "0.5",
    "Stains_DamageBonusDarkStains_Damagebonus": "3",
    "GradientOvercharge_DamageMultiplier": "3",
    "SelfBurnButDmg+_BurnSelfDamageMultiplier": "0.05",
    "SelfBurnButDmg+_DamageIncreasePerBurnStack": "0.1",
    "SelfBurnButDmg+_Duration": "3",
    "ShotApplyAttackConsumeForetell_DamageMultiplierPerFortell": "0.5",
    "Stains_ConsumeFourDarkStainsDMG+OnSkills_DamageMultiplier": "4",
    "Stains_ElementalCyclingDMG+_DamageIncreasePerDifferentElementalDamage": "0.2",
    "Stains_GenerateDarkStainRandom_DamageIncreasePerDarkStain": "0.5",
    "Stains_ThunderSkillConsumeBurn_DamagePerBurnConsume": "0.02",
    "CleasDeath_DamageIncrease": "0.25",
    "EmpoweredHealer_DamageMultiplier": "1.5",
    "ReviveWithRegen_RegenDuration": "2",
    "Foretell_HealSelfOnConsume_HealPerForetell": "0.02",
    "FreezeOnLowHP_MaxHpPercentageToHeal": "0.3",
    "GradientCounterCharge_GradientChargeOnParry": "0.05",
    "GradientCure_GradientChargeOnHeal": "0.5",
    "TheOne_NewHPValue": "1",
    "TheOne_NewMaxHpValue": "1",
    "Weapon_ATKLifestealHigh_HealClampOnMaxHP": "0.5",
    "Weapon_ATKLifestealHigh_multiplierDamageToHeal": "0.8",
    "Weapon_ATKLifestealLow_HealClampOnMaxHP": "0.2",
    "Weapon_ATKLifestealLow_multiplierDamageToHeal": "0.4",
    "Weapon_ATKLifestealMedium_HealClampOnMaxHP": "0.4",
    "Weapon_ATKLifestealMedium_multiplierDamageToHeal": "0.6",
    "AutoDispelEnergy_APGainAmount": "2",
    "BurnDurationIncrease_DurationIncrease": "2",
    "DispelOnAPConsume_APConsumed": "1",
    "GreaterDefenseless_DamageReceivedMultiplierOverride": "1.4",
    "GreaterPowerful_DamageMultiplier": "1.4",
    "LongerPowerful_DurationIncrease": "2",
    "LongerShell_DurationIncrease": "2",
    "LongerRush_DurationIncrease": "2",
    "LongerBreak_BreakDurationIncrease": "1",
    "MarkIsBurn_BurnStack": "3",
    "AP+1Parry_ApBonus": "1",
    "AlternatingCritical_DamageIncrease": "1",
    "AttackConsumeShieldForExtraDMG_DamageIncreasePerShieldPoint": "1",
    "Augmented1stStrike_DamageIncrease": "0.5",
    "BurningMark_BurnMultiplier": "1",
    "BurningMark_Duration": "3",
    "ConsumingAttack_DamageMultiplierPerBurn": "0.1",
    "ConsumingAttack_MaxBurnConsumed": "100",
    "DefensiveMode_DamageModifierMutltiplier": "0.7",
    "FasterThanStrong_DamageMultiplier": "0.5",
    "FirstOffensive_DamageMultiplierDealtValue": "1.5",
    "FirstOffensive_DamageMultiplierValue": "1.5",
    "FirstStrike_InitiativeAmount": "1000",
    "FrenzyAttack_DamageMultiplierIncreasePerHit": "1",
    "Frenzy_DamageMultiplierPerHit": "1.1",
    "FullEnergyAttack_ApToReduce": "1",
    "FullEnergyAttack_CurrentApSuperiorOrEqualTo": "1",
    "FullEnergyAttack_DamageIncrease": "0.2",
    "GradientAttackAndCounterDMG+_DamageMultiplier": "1.5",
    "LightDMGBurnOnCrit_BurnStack": "1",
    "LightSkillsRegenHP_PercentHealPerLightDamage": "0.03",
    "PowerOfPain_ApGainAmount": "1",
    "RandomDefense_LowMultiplier": "0.5",
    "ReinforcementParade_DamageIncreasePerParry": "0.05",
    "Roulette_HighValue": "2",
    "Roulette_LowValue": "0.5",
    "ShieldAffinity_DamageIncrease": "0.3",
    "Sniper_DamageIncrease": "2",
    "Stance_DamageBonusPerHit_DamageMultiplier": "1.1",
    "Stance_More4ApDamageBonus_DamageMultiplier": "0.5",
    "TriggerHappy_APGain": "2",
    "TriggerHappy_DamageMultiplier": "3",
    "TriggerHappy_ShotsAmount": "10",
    "Versatile_DamageIncrease": "0.5",
    "WeakeningMark_DamageModifierValue": "0.7",
    "SosShell_Duration": "5",
    "AttackBurnWhilePowerful_BurnDamageMultiplier": "1",
    "AttackBurnWhilePowerful_ChanceToBurn": "0.2",
    "AttackBurnWhilePowerful_Duration": "3",
    "DodgeSpecialist_APGainChance": "0.5",
    "DodgeSpecialist_DodgeWindowDecrease": "-0.25",
    "FreeAimBurnShot_BuffToApplyDuration": "3",
    "FreeAimBurnShot_ChancePercentage": "20",
    "FreeAimEnergy_ApGainAmount": "1",
    "FreeAimInvertedShot_BuffToApplyDuration": "5",
    "FreeAimInvertedShot_ChancePercentage": "33",
    "FreeAimMarkingShot_BuffToApplyDuration": "99",
    "FreeAimMarkingShot_ChancePercentage": "20",
    "FreeAimPowerful_BuffToApplyDuration": "3",
    "FreeAimPowerful_ChancePercentage": "20",
    "FreeAimSpeed_BuffToApplyDuration": "3",
    "FreeAimSpeed_ChancePercentage": "20",
    "FreeAimShell_BuffToApplyDuration": "3",
    "FreeAimShell_ChancePercentage": "20",
    "Masks_APOnAlmighty_BonusAP": "3",
    "Masks_BestialMeter+OnParrybutResetOnDMG_ParryMeter": "1",
    "AutoBurn_Duration": "3",
    "AutoCurse_Duration": "4",
    "CritAppliesBurn_BurnDamageMultiplier": "1",
    "CritAppliesBurn_Duration": "3",
    "Masks_FreeAimForwardWheel_MeterToAdd": "1",
    "FreezeOnLowHP_FrozenDuration": "3",
    "FreezeOnLowHP_MaxHpPercentageToHeal": "0.3",
    "GradientOnBuff_GradientChargeOnBuff": "0.1",
    "HealOnBuff_HPPercentHeal": "0.15",
    "Perfection_StartRankBButLessHP_maxHpMultiplier": "0.5",
    "PowerfulMark_Duration": "3",
    "RewardingMark_GainApAmount": "2",
    "ShortCut_HpPercentageToTrigger": "0.3",
    "WeaknessGain_ApGainAmount": "1",
}


def check_hit_handler(key, package):
    items = package["items"]
    if key in HIT_PARENTS:
        parent = "/BP_LU_" + HIT_PARENTS[key] + ".0"
        functions = {x["name"] for x in items if x["type"] == "Function"}
        expected = {"ActivateBuff", "ExecuteUbergraph_" + key} if key.startswith("BP_LU_FreeAim") else set()
        if not any((x.get("parent") or "").endswith(parent) for x in items) or functions != expected:
            raise ValueError("Review passive inheritance " + key)
    sites = {(s[0], call) for f in items if f["type"] == "Function" for s in f["steps"] for call in s[4]}
    if not set(HIT_SITES.get(key, {}).items()) <= sites:
        raise ValueError("Review combat callback " + key)
    cuts = {"BP_LU_StatusShotParent": ("113", "0.25"), "BP_LU_DodgeCanInflictStatus": ("348", "0.25"),
            "BP_LU_APFreeAim_50Recover": ("91", "30.0")}
    if key in cuts:
        pc, threshold = cuts[key]
        if not any(expr[0] == "assign" and expr[2][0] == "call" and expr[2][1] == HIT_SITES[key][int(pc)]
                   and expr[2][2][-1] == ["decimal", threshold]
                   for item in items if (expr := item.get("operands", {}).get(pc))):
            raise ValueError("Review random threshold " + key)
    if key in HIT_PARENTS and key.startswith("BP_LU_FreeAim"):
        # Both values are overwritten at activation. Precision reads Speed's rows.
        graph, = [x["operands"] for x in items if x["name"] == "ExecuteUbergraph_" + key]
        prefix = "FreeAimSpeed" if key == "BP_LU_FreeAimPrecision" else key.removeprefix("BP_LU_")
        for pc, suffix in (("10", "_ChancePercentage"), ("109", "_BuffToApplyDuration")):
            if graph[pc][2][2][:2] != [["table", "DT_Balancing_Luminas"], ["name", prefix + suffix]]:
                raise ValueError("Review Free Aim table " + key)
        if (graph["73"][1] != ["field", "ChancePercentage"] or graph["73"][2][-1] != graph["10"][2][2][2]
                or graph["172"][2][1] != "FTrunc" or graph["172"][2][2][0][-1] != graph["109"][2][2][2]
                or graph["218"] != ["assign", ["field", "BuffToApplyTurn Duration"], graph["172"][1]]):
            raise ValueError("Review Free Aim activation " + key)
        default, = [f["fields"] for f in items if f["name"].startswith("Default__")]
        expected = {"BP_LU_FreeAimBurnShot": (50, 3), "BP_LU_FreeAimInvertedShot": (33, 5),
                    "BP_LU_FreeAimMarkingShot": (25, 99)}.get(key, (25, 4))
        if (default["ChancePercentage"], default["BuffToApplyTurn Duration"]) != expected:
            raise ValueError("Review Free Aim class defaults " + key)
        if key == "BP_LU_FreeAimMarkingShot" and default["DelayBeforeApplyingBuff"] != 0.2:
            raise ValueError("Review delayed Mark")
    if key == "BP_LU_SosStatusEffect":
        graph, = [x["operands"] for x in items if x["name"] == "ExecuteUbergraph_" + key]
        if graph["10"][2][2][1] != ["name", "SosShell_Duration"] or graph["119"][1] != ["field", "BuffTurnDuration"]:
            raise ValueError("Review SOS duration source")
    elif key.startswith(("BP_LU_Sos", "BP_LU_Perfection_Heal")):
        default, = [f["fields"] for f in items if f["name"].startswith("Default__")]
        if key.startswith("BP_LU_Sos"):
            if default["TurnDuration"] != 5:
                raise ValueError("Review SOS duration " + key)
        else:
            tier = key.removeprefix("BP_LU_Perfection_Heal").removesuffix("OnRankDown")
            if Decimal(str(default["HPRecoveredPercentage"])) * 100 != RULES["Perfection_HealRankDown" + tier]["amount"]:
                raise ValueError("Review demotion heal " + key)


def check_passive_handlers(raw):
    """Guard stance, Lune, rank, resurrection and Foretell branches on this build."""
    wanted = {
        "BP_LU_Perfection_AlwaysCritOnRankS": ("ProcessDealtDamageCriticalHitChance", "170", 5),
        "BP_LU_Perfection_AttackLifestealOnD": ("ProcessDealtRawDamages", "281", 1),
        "BP_LU_Perfection_SurviveRankA": ("ExecuteUbergraph_BP_LU_Perfection_SurviveRankA", "222", 4),
    }
    found = set()
    with (raw / "passives.jsonl").open(encoding="utf-8-sig") as stream:
        for line in stream:
            pkg = json.loads(line)
            key = pkg["path"].rsplit("/", 1)[-1]
            if key in HIT_SITES or key in HIT_PARENTS:
                check_hit_handler(key, pkg)
                found.add(key)
            if key in TINT_HANDLERS:
                pc, call = TINT_HANDLERS[key]
                shard = "ReviveTint_Shard" if key == "BP_LU_ReviveTintEnergy" else "HealingTint_Shard"
                fn, = [f for f in pkg["items"] if f["name"].startswith("ExecuteUbergraph_")]
                if not any(s[0] == pc and call in s[4] for s in fn["steps"]) or not any(
                        e[0] == "assign" and e[2][:2] == ["call", "EqualEqual_NameName"] and
                        e[2][2][-1] == ["name", shard] for e in fn["operands"].values()):
                    raise ValueError("Review Tint trigger " + key)
                if call == "GainAP":
                    default, = [f["fields"] for f in pkg["items"] if f["name"].startswith("Default__")]
                    if default["ApGainAmount"] != (3 if shard == "ReviveTint_Shard" else 1):
                        raise ValueError("Review Tint AP " + key)
                found.add(key)
            elif key in STANCE_SITES or key in MASK_HANDLERS:
                functions = [f for f in pkg["items"] if f["type"] == "Function"]
                for pc, call in (STANCE_SITES.get(key) or MASK_HANDLERS[key]).items():
                    if sum(any(s[0] == pc and call in s[4] for s in f["steps"]) for f in functions) != 1:
                        raise ValueError(f"Review mask or stance handler {key} at {pc}")
                found.add(key)
            elif key in LUNE_SITES:
                check_lune_handler(key, pkg)
                found.add(key)
            elif key in FATE_HANDLERS:
                check_fate_handler(key, pkg)
                found.add(key)
            elif key in wanted:
                name, pc, expected = wanted[key]
                fn, = [f for f in pkg["items"] if f.get("name") == name]
                _, op, (left, right) = fn["operands"][pc][2]
                if op != "EqualEqual_ByteByte" or left[-1] != ["field", "CurrentRank"] or right != ["int", expected]:
                    raise ValueError("Review rank enum for " + key)
                found.add(key)
            elif key == "BP_LU_aureole":
                fn, = [f for f in pkg["items"] if f.get("name") == "ExecuteUbergraph_" + key]
                expr = fn["operands"]
                if (expr["116"][2][2] != ["call", "CheckCanResurrect", [["bool", False]]] or expr["163"] != ["guard", expr["116"][1]]
                        or expr["222"][2][1] != "Resurrect"
                        or expr["222"][2][2][0] != ["local", "CallFunc_GetMaxHP_MaxHP"]):
                    raise ValueError("Review Aureole revival predicate and HP")
                found.add(key)
    if missing := (wanted.keys() | HIT_SITES.keys() | HIT_PARENTS.keys() | FATE_HANDLERS | MASK_HANDLERS.keys() | TINT_HANDLERS.keys() | STANCE_SITES.keys() | LUNE_SITES.keys() | {"BP_LU_aureole"}) - found:
        raise ValueError(f"Missing passive handlers: {missing}")


def action_evidence(raw, skills):
    """Read the immediate charge gain and validate reviewed skill branches."""
    checked = RANK_SKILLS | set(MONOCO) | set(STANCE_COMMANDS) | set(SCIEL) | set(LUNE) | set(CONTACT_GATES) | {
        "FiringShadow", "DarkWave", "CrulerShield", "PotierBuff", "Tremor", "OldLightHolder", "UnleashCharge",
    }
    scripts = {r["script"]: r["id"] for r in skills if r["id"] in checked}
    observed = {}
    wanted = {"BP_Battle_SkillScript_Gustave_Combo1": 1627,
              "BP_Battle_SkillScript_Gustave_StrikeStorm": 1642,
              "BP_Battle_SkillScript_Gustave_PerfectBreak": 1482}
    bonuses = {}
    with (raw / "actions.jsonl").open(encoding="utf-8-sig") as stream:
        for line in stream:
            pkg = json.loads(line)
            owner = pkg["path"].rsplit("/", 1)[-1]
            if owner not in wanted and owner not in scripts:
                continue
            (script,) = [f for f in pkg["items"] if f.get("name") == "OnActionEffect"]
            if owner in scripts:
                skill = scripts[owner]
                if skill in observed:
                    raise ValueError("Duplicate source for " + skill)
                if skill in MONOCO:
                    check_monoco(skill, script)
                    observed[skill] = None
                elif skill in STANCE_COMMANDS:
                    check_maelle(skill, pkg, script)
                    observed[skill] = None
                elif skill in LUNE:
                    check_lune(skill, pkg, script)
                    observed[skill] = None
                elif skill in SCIEL:
                    check_sciel(skill, pkg, script)
                    observed[skill] = None
                elif skill in RANK_SKILLS:
                    check_verso(skill, pkg, script)
                    observed[skill] = None
                else:
                    observed[skill] = check_action(skill, script)
                continue
            expr = script["operands"][str(wanted[owner])]
            if expr[0] != "context" or expr[2][:2] != ["call", "ChangeCharge"]:
                raise ValueError("Review charge call for " + owner)
            (arg,) = expr[2][2]
            if arg[0] != "int" or not 0 < arg[1] <= 10 or owner in bonuses:
                raise ValueError("Ambiguous charge value for " + owner)
            bonuses[owner] = arg[1]
    if bonuses.keys() != wanted.keys():
        raise ValueError("Missing charge source")
    if checked != observed.keys():
        raise ValueError('Missing action source')
    return bonuses, observed


SKILL_RULES = {
    "AlmightyConsumeBurn": "maskBurn",
    "AlmightyDoubleBurn": "almightyFire",
    "AttackPropagatesBurn": "spreadBurn",
    "BaseAttackToDarkStain": "toDark",
    "DMG+OnAlternatingPhysicalLight": "alternate",
    "DamageBonusDarkStains": "darkBonus",
    "GradientOvercharge": "overcharge",
    "InflictMarkIfSkillLess4Ap": "cheapMark",
    "PhysicalFighter": "physical",
    "SelfBurnButDmg+": "selfFire",
    "ShotApplyAttackConsumeForetell": "fateShot",
    "Stains_AdditionalFire": "extraFire",
    "Stains_ConsumeFourDarkStainsDMG+OnSkills": "darkCast",
    "Stains_ElementalCyclingDMG+": "cycling",
    "Stains_GenerateDarkStainRandom": "drawDark",
    "Stains_GenerateLightOrDarkStainRandom": "drawEither",
    "Stains_GenerateLightStainRandom": "drawLight",
    "ThunderSkillConsumeBurn": "thunderBurn"
}
for key, kind in SKILL_RULES.items():
    add(key, "other", "skillRule", 0)
    RULES[key]["skillRule"] = kind

LIFE_RULES = {
    "CleasDeath": "clea",
    "EmpoweredHealer": "healer",
    "Foretell_HealSelfOnConsume": "consumedHeal",
    "FreezeSelfOnLowHP2": "freezeWard",
    "GradientCounterCharge": "counterCharge",
    "GradientCure": "cure",
    "HealingShare": "sharing",
    "InMediasRes": "medias",
    "LastStandPowerful": "soloPower",
    "LastStandShell": "soloShell",
    "LastStandSpeed": "soloRush",
    "PowerBreakerDodge": "dodgeWeak",
    "ReviveWithRegen": "reviveRegen",
    "SharedCare": "care",
    "SpeedSterDodge": "dodgeInitiative",
    "TheOne": "one",
    "Weapon_ATKLifestealHigh": "drainHigh",
    "Weapon_ATKLifestealLow": "drainLow",
    "Weapon_ATKLifestealMedium": "drainMedium"
}
REVIVE_VARIANTS = {
    "ReviveWithPower": "revivePower",
    "ReviveWithShell": "reviveShell",
    "ReviveWithRush": "reviveRush"
}
for key, kind in (LIFE_RULES | REVIVE_VARIANTS).items():
    add(key, "other", "lifeRule", 0)
    RULES[key]["reaction"] = kind

BUFF_RULES = {
    "AutoDispelEnergy": "autoDispel",
    "DispelOnAPConsume": "spendAP",
    "BurnDurationIncrease": "burn",
    "DoubleMark": "doubleMark",
    "LongerBreak": "longerBreak",
    "MarkIsBurn": "markBurn",
    "GreaterDefenseless": "defenseless",
    "GreaterPowerful": "powerful",
    "GreaterPowerless": "powerless",
    "GreaterPrecision": "precision",
    "GreaterShell": "shell",
    "GreaterSlow": "slow",
    "GreaterSpeed": "speed",
}
for key, kind in BUFF_RULES.items():
    add(key, "other", "buffRule", 0)
    RULES[key]["intercept"] = kind


HIT_RULES = {
    "AlternatingCritical": "alternating",
    "AttackConsumeShieldForExtraDMG": "sacrifice",
    "Augmented1stStrike": "firstExposed",
    "BurningMark": "burnMark",
    "CanStealShield": "steal",
    "Cheater": "cheater",
    "ConsumingAttack": "consume",
    "DamageBonusPerHit": "successive",
    "DefensiveMode": "defensiveMode",
    "FasterThanStrong": "faster",
    "FirstOffensive": "opening",
    "FirstStrike": "initiative",
    "Frenzy": "frenzy",
    "FrenzyAttack": "frenzyBase",
    "FullEnergyAttack": "fullEnergy",
    "GradientAttackAndCounterDMG+": "gradientPlus",
    "InstantReplayOnHittingStunEnemy": "stunReplay",
    "LightDMGBurnOnCrit": "lightCrit",
    "LightDamageBurn": "lightFire",
    "LightSkillsRegenHP": "lightHeal",
    "ManOfParry": "parryBonus",
    "MarkBreakShields": "stripMark",
    "More4ApDamageBonus": "excessAP",
    "MoreGradientDamageLessCharge": "doubleGradient",
    "PowerOfPain": "pain",
    "RandomDefense": "randomDefense",
    "ReinforcementParade": "parade",
    "Roulette": "roulette",
    "SecondHitDontConsumeMark": "keepMark",
    "ShieldAffinity": "shieldAffinity",
    "Sniper": "sniper",
    "TriggerHappy": "triggerHappy",
    "Versatile": "versatile",
    "WeakeningMark": "weakening",
}
for key, kind in HIT_RULES.items():
    add(key, "other", "hitRule", 0)
    RULES[key]["hitRule"] = kind


# These handlers require a host observation (or have no distinct local mutation).
# Keep them out of RULES so a prediction without the observation still holds.
LISTENER_REVIEW = runpy.run_path(str(Path(__file__).with_name("ListenerEvidence.py")))
LISTENERS = LISTENER_REVIEW["LISTENERS"]
MARKERS = LISTENER_REVIEW["MARKERS"]


def check_queue_operands(manager, stats):
    """Match the flag read, the inverted branch and the exact actor dequeued."""
    killed = manager["OnPlayerCharacterKilled"]["operands"]
    processing = ["field", "IsProcessingKilledCharacter"]
    flag = manager["ShouldQueueRevive"]["operands"]["0"]
    call = stats["Resurrect"]["operands"]
    if (killed["5"] != ["assign", processing, ["bool", True]]
            or killed["748"] != ["assign", processing, ["bool", False]]
            or flag != ["assign", ["out", "ReturnValue"], processing]
            or call["175"][1] != ["field", "NextResurrectParameters"]
            or call["249"][2][2] != ["call", "ShouldQueueRevive", []]
            or call["295"][2] != ["call", "Not_PreBool", [call["249"][1]]]
            or call["324"] != ["guard", call["295"][1]]):
        raise ValueError("Review killed-character revival branch")
    pending = ["field", "PendingResurrects"]
    add = manager["RegisterPendingResurrect"]["operands"]["426"][2][2]
    graph = manager["ExecuteUbergraph_AC_jRPG_BattleManager"]
    g = graph["operands"]
    first = [pending, ["int", 0]]
    if (add != ["call", "Array_AddUnique", [pending, ["out", "CharacterStats"]]]
            or g["67996"][2][:2] != ["call", "Array_Get"] or g["67996"][2][2][:2] != first
            or g["68051"][2] != g["67996"][2][2][2]
            or g["68070"][2] != ["call", "Array_Remove", first]
            or g["10523"] != ["context", g["68051"][1], ["call", "ResurrectInternal", []]]
            or [(s[0], s[3]) for s in graph["steps"] if s[0] in (10559, 37644)] != [(10559, 10057), (37644, 10081)]):
        raise ValueError("Review revival queue, release and continuation")


def check_status_actions(raw, actors, sites):
    action = actors["Action_AddBuff"]
    for name, expected in {
        "PreventAddBuff": ["assign", ["field", "IsPrevented"], ["bool", True]],
        "WasPrevented": ["assign", ["out", "RawDamages"], ["field", "IsPrevented"]],
        "SetParentAddAction": ["assign", ["field", "ParentAddAction"], ["local", "ParentAction"]],
    }.items():
        if action[name]["operands"]["0"] != expected:
            raise ValueError("Review Action_AddBuff." + name)

    activate = actors["AC_jRPG_CharacterBattleStats"]["ActivateBuff"]
    sites(activate, {1163: "SpawnObject", 1502: "SetParentAddAction", 3636: "Array_Add",
                     3751: "Array_Length", 3912: "Array_Get", 3993: "ProcessAddBuffAction",
                     4114: "Array_RemoveItem", 2463: "WasPrevented", 3368: "ActivateBuff",
                     3514: "CallMulticastDelegate"})
    d = activate["operands"]
    obj = d["1163"][1]
    stack = ["field", "NestedAddBuffActionStack"]
    audience = ["context", ["field", "BattleManagerReference"], ["field", "BattleListeners"]]
    for pc, field, value in [(1193, "SourceCharacter", ["local", "LOCAL_SourceCharacter"]),
                             (1234, "TargetCharacter", ["self"]), (1267, "BuffInstance", ["local", "BuffInstance"])]:
        if d[str(pc)] != ["call", "SetObjectPropertyByName", [obj, ["name", field], value]]:
            raise ValueError("Review buff action field " + field)
    if (d["1110"][2] != ["call", "GreaterEqual_DoubleDouble", [d["442"][1], d["356"][1]]]
            or d["1148"] != ["guard", d["1110"][1]]
            or d["1443"][2][2][:2] != [stack, d["1384"][1]]
            or d["1502"] != ["context", obj, ["call", "SetParentAddAction", [d["1443"][2][2][2]]]]
            or any(d[str(pc)][2][2][2] != [stack, obj] for pc in (3636, 4114))
            or d["3751"][2][2][2] != [audience] or d["3912"][2][2][0] != audience
            or d["3993"][2][2] != [obj] or d["2463"][1] != obj
            or d["2508"][2] != ["call", "Not_PreBool", d["2463"][2][2]]
            or d["2537"] != ["guard", d["2508"][1]]
            or d["3368"][1] != ["field", "BattleBuffComponent"]
            or d["3440"] != ["guard", d["3368"][2][2][-1]]
            or d["3352"] != ["assign", ["out", "Success"], ["bool", True]]):
        raise ValueError("Review activation roll, parent stack, broadcast, veto or admission")

    assets = dict(packages(raw, "passives"))

    def defaults(name):
        return next(x for x in assets[name] if x["name"].startswith("Default__"))

    def graph(name):
        return next(x for x in assets[name] if x["name"] == "ExecuteUbergraph_" + name)

    dispels = set("Slow Defenseless Powerless Burn Cursed Frozen Inverted Marked Charmed Bound "
                  "Silence Exhaust Blight Stun Dizzy Barbapapa".split())
    for key in ("AutoDispelEnergy", "DispelOnAPConsume"):
        if {ref.rsplit("/", 1)[-1] for ref in defaults("BP_LU_" + key)["refs"]} != {
                "BP_BattleBuff_" + cls for cls in dispels}:
            raise ValueError("Review the exact dispel class list for " + key)
    for owner, names in {
        "BurnDurationIncrease": {152: "Burn"}, "DoubleMark": {61: "Marked"},
        "LongerBreak": {447: "Stun"}, "MarkIsBurn": {437: "Marked", 10: "Burn"},
        "greaterDefenseless": {106: "Defenseless", 381: "GreaterDefenseless"},
        "greaterPowerful": {106: "Powerful_125", 381: "GreaterPowerful"},
        "greaterPowerless": {106: "Powerless", 381: "GreaterPowerless"},
        "greaterPrecision": {106: "Precision", 381: "GreaterPrecision"},
        "greaterShell": {106: "Defense15", 377: "GreaterShell"},
        "greaterSlow": {106: "Slow", 381: "GreaterSlow"},
        "greaterSpeed": {106: "Speed", 377: "GreaterSpeed"},
    }.items():
        refs = {s[0]: {path.rsplit("/", 1)[-1] for path in s[6]} for s in graph("BP_LU_" + owner)["steps"]}
        for pc, cls in names.items():
            if "BP_BattleBuff_" + cls not in refs[pc]:
                raise ValueError(f"Review status class at {owner}.{pc}")
    marked = graph("BP_BattleBuff_Marked")
    sites(marked, {10: "GetInputDamages", 530: "GetIgnoreMarkedRemoval", 661: "SetHitCountToRemoveMark",
                   815: "CallMulticastDelegate", 894: "MarkBuffForRemoval"})
    m = marked["operands"]
    count = ["field", "HitCountToRemoveMark"]
    if (defaults("BP_BattleBuff_Burn")["fields"]["TurnDuration"] != 3
            or defaults("BP_BattleBuff_Marked")["fields"]["HitCountToRemoveMark"] != 1
            or graph("BP_LU_DoubleMark")["operands"]["329"][2][2] != [["int", 2]]
            or m["55"][2][2] != [m["10"][2][2][0], ["decimal", "0.0"]]
            or [m[pc][2][2][1] for pc in ("125", "178")] != [["int", 6], ["int", 2]]
            or m["619"][2] != ["call", "Subtract_IntInt", [count, ["int", 1]]]
            or m["661"][2] != [m["619"][1]]
            or m["767"][2] != ["call", "LessEqual_IntInt", [count, ["int", 0]]]):
        raise ValueError("Review Mark consumption, excluded reasons and Burn duration")


def check_life_actions(raw, actors, sites):
    """Tie graph witnesses to class selection, delegates and numeric operands."""
    assets = dict(packages(raw, "passives"))
    enums = {k: v[0]["Names"] for k, v in packages(raw, "gear")
             if k in {"Enum_Buff", "Enum_StatusToApplyOnDodge", "EDamageReason", "EHealReason"}}

    def item(owner, name=None):
        return next(x for x in assets[owner] if x["name"] == (name or "ExecuteUbergraph_" + owner))

    def defaults(owner):
        return next(x for x in assets[owner] if x["name"].startswith("Default__"))

    def parent(owner, base):
        if not any(x.get("parent", "").split("/")[-1].split(".")[0] == base
                   for x in assets[owner] if x.get("parent")):
            raise ValueError(f"Review inheritance of {owner}")

    def step(f, pc):
        return next(s for s in f["steps"] if s[0] == pc)

    def spawn(f, pc, cls):
        sites(f, {pc: "SpawnObject"})
        if cls not in {p.rsplit("/", 1)[-1] for p in step(f, pc)[6]}:
            raise ValueError(f"Review {f['name']} class at {pc}")

    def balance(f, pc, key):
        if key not in step(f, pc)[5]:
            raise ValueError(f"Review {f['name']} setting at {pc}")

    for owner, bind, add_pc, callback, delegate, entry in [
        ("CleasDeath", 567, 590, "BuffAlliesOnDeath", "OnDeath", 632),
        ("CleasDeath_Buff", 29, 52, "RemoveBuffOnDeath", "OnDeath", 98),
        ("EmpoweredHealer", 181, 204, "CheckIfHeal", "OnSkillPreExecution", 250),
        ("GradientCure", 72, 95, "GradientChargeMultiplier", "OnSkillPreExecution", 141),
        ("HealingShare", 10, 80, "HealingShare", "OnCharacterHealSuccessful", 126),
        ("SharedCare", 669, 739, "HealSelfOnHeal", "OnCharacterHealSuccessful", 10),
        ("Foretell_HealSelfOnConsume", 10, 126, "HealOnForetellConsumed", "OnForetellConsumed", 172),
        ("FreezeOnLowHP2", 447, 470, "FreezeSelf", "OnHPChanged", 10),
        ("DodgeCanInflictStatus", 165, 188, "OnDodgeSuccessful", "OnDodgeSuccessful", 234),
        ("ReviveWithStatusOnAllie", 907, 930, "OnCharacterResurected", "OnResurected", 972),
    ]:
        asset = "BP_LU_" + owner
        f = item(asset)
        sites(f, {bind: "BindDelegate", add_pc: "AddMulticastDelegate"})
        if (f["facts"][str(bind)]["callback"] != callback or delegate not in f["facts"][str(add_pc)]["fields"]
                or [s[3] for s in item(asset, callback)["steps"] if s[3] is not None] != [entry]):
            raise ValueError("Review delegate binding " + asset)

    for cls, turns in {"Power": 3, "Defense": 3, "Speed": 3, "Initiative15": 5, "Frozen": 3}.items():
        if defaults("BP_BattleBuff_" + cls)["fields"]["TurnDuration"] != turns:
            raise ValueError("Review inherited duration " + cls)
    for child, base in [("Powerful_125", "Power"), ("Defenseless", "Defense"), ("Defense15", "Defense")]:
        parent("BP_BattleBuff_" + child, "BP_BattleBuff_" + base)
    for child, cls in [("Powerful", "Powerful_125"), ("Shell", "Defense15"), ("Speed", "Speed")]:
        name = "BP_LU_LastStand" + child
        parent(name, "BP_LU_LastStandEffect")
        if defaults(name)["fields"]["Buff"]["ObjectPath"].split("/")[-1] != "BP_BattleBuff_" + cls + ".0":
            raise ValueError("Review " + name)
    last = item("BP_LU_LastStandEffect")
    sites(last, {53: "GetAllAliveHeroes", 281: "LastStandEfffect", 300: "SpawnObject",
                 330: "SetIntPropertyByName", 367: "ActivateBuff", 437: "GetAllAliveHeroes", 775: "LastStandEfffect"})
    d = last["operands"]
    if (any(d[pc][2][1] != "EqualEqual_IntInt" or d[pc][2][2][1] != ["int", 1] for pc in ("158", "689"))
            or d["192"] != ["guard", d["158"][1]] or d["267"] != ["guard", d["238"][1]]
            or d["238"][2][1] != "Not_PreBool" or d["761"] != ["guard", d["723"][1]]
            or d["723"][2] != ["call", "BooleanAND", [d["689"][1], d["651"][1]]]):
        raise ValueError("Review Last Stand living count and identity checks")
    revival = item("BP_LU_ReviveWithStatusOnAllie")
    sites(revival, {1042: "Delay", 301: "SetIntPropertyByName", 357: "ActivateBuff"})
    if (revival["operands"]["1042"][2][1] != ["decimal", "0.4"] or step(revival, 1042)[3] != 15
            or any(f["operands"][pc][2][1:] != [["name", "TurnDuration"], ["int", 3]]
                   for f, pc in [(last, "330"), (revival, "301")])
            or "Buff" in defaults("BP_LU_ReviveWithStatusOnAllie")["fields"]):
        raise ValueError("Review revival delay, turn override or parent default")
    for arm, (child, cls, pc) in enumerate([("Regen", "Regen", 241), ("Power", "Powerful_125", 633),
                                            ("Shell", "Defense15", 687), ("Rush", "Speed", 741)]):
        name = "BP_LU_ReviveWith" + child
        parent(name, "BP_LU_ReviveWithStatusOnAllie")
        key = defaults(name)["fields"].get("Buff", "Enum_Buff::NewEnumerator0")
        if (enums["Enum_Buff"][key] != arm or revival["operands"][str(15+45*arm)][2][2]
                != [["field", "Buff"], ["int", arm]]):
            raise ValueError("Review revival arm " + name)
        spawn(revival, pc, "BP_BattleBuff_" + cls)

    dodge = item("BP_LU_DodgeCanInflictStatus")
    d = dodge["operands"]
    if (d["302"][2] != ["call", "RandomFloatInRange", [["decimal", "0.0"], ["decimal", "1.0"]]]
            or d["348"][2] != ["call", "Less_DoubleDouble", [d["302"][1], ["decimal", "0.25"]]]
            or d["386"] != ["guard", d["348"][1]]):
        raise ValueError("Review dodge roll")
    for child, arm, cls, pc, activate, target in [
        ("DodgeDefensless", 1, "Defenseless", 1232, "761", "Enemy"),
        ("DodgeAccelerate", 3, "Initiative15", 1340, "1389", "Character")
    ]:
        name = "BP_LU_" + child
        parent(name, "BP_LU_DodgeCanInflictStatus")
        key = defaults(name)["fields"]["StatusToInflict"]
        spawn(dodge, pc, "BP_BattleBuff_" + cls)
        if (enums["Enum_StatusToApplyOnDodge"][key] != arm or d[str(400+45*arm)][2][2]
                != [["field", "StatusToInflict"], ["int", arm]]
                or d[activate][1][1] != ["local", "K2Node_CustomEvent_" + target]
                or d[activate][2][1] != "ActivateBuff" or d[activate][2][2][1] != ["int", 2]):
            raise ValueError("Review dodge status or recipient " + child)

    heal = actors["AC_jRPG_CharacterBattleStats"]["RecoverHP"]
    sites(heal, {742: "OnCharacterHealed", 1030: "GetCurrentAmount", 1084: "Greater_DoubleDouble",
                 1221: "CheckCanRecoverHP", 3165: "CallMulticastDelegate"})
    if ("OnCharacterHealSuccessful" not in heal["facts"]["3165"]["fields"]
            or enums["EHealReason"]["EHealReason::NewEnumerator1"] != 2):
        raise ValueError("Review passive healing broadcast")
    for name, guard, check, amount, scale, call, factor in [
        ("HealingShare", "238", 473, "551", "605", "651", "0.15"),
        ("SharedCare", "55", 313, "413", "467", "513", "0.5")
    ]:
        f = item("BP_LU_" + name)
        sites(f, {check: "CheckCanRecoverHP", int(amount): "GetCurrentAmount", int(call): "RecoverHP"})
        d = f["operands"]
        if (d[guard][2][1] != "NotEqual_ByteByte" or d[guard][2][2][1] != ["int", 2]
                or d[scale][2] != ["call", "Multiply_DoubleDouble", [d[amount][1], ["decimal", factor]]]
                or d[call][2][2][:4] != [d[scale][1], d[call][1], ["bool", True], ["int", 2]]):
            raise ValueError("Review healing recursion guard or amount " + name)
    d = item("BP_LU_HealingShare")["operands"]
    care = item("BP_LU_SharedCare")["operands"]
    if (d["269"][2][2][1] != ["int", 1] or d["171"][1][2] != ["field", "TargetCharacter"]
            or d["300"][2][0] != d["171"][1] or care["86"][2][0] != care["513"][1]
            or care["140"][2][0] != d["171"][1]):
        raise ValueError("Review heal source/target exclusions")

    foretell = item("BP_LU_Foretell_HealSelfOnConsume")
    balance(foretell, 302, "Foretell_HealSelfOnConsume_HealPerForetell")
    sites(foretell, {172: "Greater_IntInt", 220: "GetMaxHP", 265: "Conv_IntToDouble",
                     365: "Multiply_DoubleDouble", 420: "Multiply_DoubleDouble", 466: "RecoverHP"})
    d = foretell["operands"]
    if (d["172"][2][2] != [d["265"][2][2][0], ["int", 0]] or d["206"] != ["guard", d["172"][1]]
            or d["365"][2][2][0] != d["265"][1] or d["420"][2][2][0] != d["365"][1]
            or d["466"][2][2][:4] != [d["420"][1], d["466"][1], ["bool", True], ["int", 2]]):
        raise ValueError("Review Foretell recovery")
    counter = "BP_LU_GradientCounterCharge"
    f = item(counter, "ProcessDealtRawDamages")
    sites(f, {45: "Array_Contains", 127: "IsBuffTarget", 321: "ChangeGradientGauge"})
    balance(f, 258, "GradientCounterCharge_GradientChargeOnParry")
    if ([enums["EDamageReason"][r] for r in defaults(counter)["fields"]["Valid Reasons"]] != [10, 5, 9, 11, 8]
            or f["operands"]["45"][2][2][2][0] != ["field", "Valid Reasons"]):
        raise ValueError("Review Gradient Counter damage reasons")

    for name, pc in [("EmpoweredHealer", 250), ("GradientCure", 141)]:
        balance(item("BP_LU_" + name), pc, "SkillInfos.SkillEffect.Heal")
    cure = item("BP_LU_GradientCure", "ProcessHeal")
    balance(cure, 14, "GradientCure_GradientChargeOnHeal")
    sites(cure, {124: "ChangeGradientGauge"})
    armed = ["field", "IsHealingSkill"]
    if (item("BP_LU_GradientCure")["operands"]["10"] != ["assign", armed, ["bool", True]]
            or cure["operands"]["0"] != ["guard", armed]
            or cure["operands"]["252"] != ["assign", armed, ["bool", False]]):
        raise ValueError("Review Gradient Cure one-shot")
    for key, pc, setting, apply in [("CleasDeath", 20, "DamageIncrease", 304),
                                    ("EmpoweredHealer", 10, "DamageMultiplier", 203)]:
        name = "BP_LU_" + key
        spawn(item(name), pc, name + "_Buff")
        f = item(name + "_Buff", "ProcessDealtRawDamages")
        balance(f, 0, key + "_" + setting)
        sites(f, {apply: "AddDamageModifier"})
    sites(item("BP_LU_CleasDeath"), {632: "GetAllAliveHeroes", 120: "SetPermanent", 215: "ActivateBuff"})
    sites(item("BP_LU_CleasDeath_Buff"), {10: "MarkBuffForRemoval"})
    sites(item("BP_LU_CleasDeath_Buff", "ProcessDealtRawDamages"), {63: "GetStackCount", 123: "Multiply_DoubleDouble"})
    if defaults("BP_BattleBuffInstance")["fields"]["TurnDuration"] != 1:
        raise ValueError("Review Empowered Healer duration")
    ice = item("BP_LU_FreezeOnLowHP2")
    balance(ice, 55, "FreezeOnLowHP_MaxHpPercentageToHeal")
    spawn(ice, 301, "BP_BattleBuff_Frozen")
    ward = item("BP_LU_FreezeOnLowHP2", "ProcessReceivedRawDamages")
    sites(ward, {0: "HasBuffOfClass", 216: "AddDamageModifier"})
    sites(item("BP_BattleBuff_Frozen"), {2487: "IsBuffTarget", 2529: "MarkBuffForRemoval"})
    d = ice["operands"]
    if (not d["173"][2][2][0][1].endswith("_PreviousHP") or not d["211"][2][2][0][1].endswith("_NewHP")
            or d["249"][2] != ["call", "BooleanAND", [d["211"][1], d["173"][1]]]
            or d["287"] != ["guard", d["249"][1]]
            or d["173"][2][1] != "Greater_DoubleDouble" or d["211"][2][1] != "LessEqual_DoubleDouble"
            or d["173"][2][2][1] != d["118"][1] or d["211"][2][2][1] != d["118"][1]
            or ward["operands"]["120"][2] != ["decimal", "0.0"]):
        raise ValueError("Review Frozen threshold crossing or damage factor")
    media = item("BP_LU_InMediasRes")
    sites(media, {99: "AddShieldPoints", 212: "Map_Find", 349: "Round", 423: "Map_Add",
                  803: "CallMulticastDelegate", 1093: "FMin", 1161: "SetHP"})
    if (media["operands"]["99"][2][2][0] != ["int", 3]
            or media["operands"]["303"][2][2][1] != ["decimal", "0.5"]
            or "OnHPChanged" not in media["facts"]["803"]["fields"]):
        raise ValueError("Review base HP clamp and shield grant")
    one = item("BP_LU_MaxHealth1")
    sites(one, {199: "Map_Add", 416: "Map_Add", 971: "SetHP", 1112: "CallMulticastDelegate"})
    balance(one, 136, "TheOne_NewHPValue")
    balance(one, 333, "TheOne_NewMaxHpValue")

    for grade in ("Low", "High", "Medium"):
        name = "BP_LU_Weapon_Attack_Lifesteal_" + grade
        if grade != "Medium":
            parent(name, "BP_LU_Weapon_Attack_Lifesteal_Medium")
        f = item(name)
        for pc, field, setting in [(10, "PercentHPHeal", "multiplierDamageToHeal"),
                                   (109, "HealClampOnMaxHP", "HealClampOnMaxHP")]:
            balance(f, pc, "Weapon_ATKLifesteal" + grade + "_" + setting)
            if f["operands"][str(pc+63)][1] != ["field", field]:
                raise ValueError("Review lifesteal field " + field)
    f = item("BP_LU_Weapon_Attack_Lifesteal_Medium")
    sites(f, {213: "EqualEqual_ByteByte", 266: "GetInputDamages", 311: "IsBuffTarget", 381: "Greater_DoubleDouble",
              471: "GetMaxHP", 516: "Multiply_DoubleDouble", 562: "RecoverHP"})
    d = f["operands"]
    if (d["213"][2][2][1] != ["int", 4] or d["311"][2][0] != d["562"][1]
            or d["343"][2] != ["call", "BooleanAND", [d["311"][2][1], d["213"][1]]]
            or d["381"][2][2] != [d["266"][2][2][0], ["field", "HealClampOnMaxHP"]]
            or d["419"][2] != ["call", "BooleanAND", [d["343"][1], d["381"][1]]]
            or d["457"] != ["guard", d["419"][1]] or d["471"][1] != d["562"][1]
            or d["516"][2][2] != [d["471"][2][2][0], ["field", "PercentHPHeal"]]
            or d["562"][2][2][:4] != [d["516"][1], d["562"][1], ["bool", True], ["int", 2]]):
        raise ValueError("Review weapon recovery gate")


def check_havoc(havoc, damage, receive):
    """Follow the same damage object from the buff callback to the roll."""
    flag = ["field", "NextDamageIsCritical"]
    obj = ["local", "Damages"]
    graph = havoc["ExecuteUbergraph_BP_LU_CriticalHavoc"]["operands"]
    proc = havoc["ProcessAttackElement"]
    d = proc["operands"]
    if (havoc["EnemyKilled"]["operands"]["18"] !=
            ["call", "ExecuteUbergraph_BP_LU_CriticalHavoc", [["int", 10]]] or
            graph["10"] != ["assign", flag, ["bool", True]] or
            d["0"][:2] != ["context", obj] or d["0"][2][:2] != ["call", "GetSourceCharacter"] or
            d["45"][:2] != ["call", "IsBuffTarget"] or d["45"][2][0] != d["0"][2][2][0] or
            d["77"][2] != ["call", "BooleanAND", [d["45"][2][1], flag]] or
            d["115"] != ["guard", d["77"][1]] or
            [(x[0], x[2]) for x in proc["steps"] if x[1] == "JumpIfNot"] != [(115, 248)] or
            d["129"][:2] != ["context", obj] or d["129"][2][:2] != ["call", "SetIsCriticalHit"] or
            d["129"][2][2][0] != ["bool", True] or d["199"] != ["assign", flag, ["bool", False]]):
        raise ValueError("Review Critical Havoc charge, owner, consumption or early exit")
    body = receive["operands"]
    sequence = [(s[0], s[4]) for s in receive["steps"] if 6809 <= s[0] <= 7029]
    obj = body["6809"][1]
    if (sequence != [(6809, ["Init"]), (6845, ["LoadFromBuilder"]), (6890, ["ProcessBaseElement"]),
                     (6926, ["InitAffinities"]), (6962, ["ProcessDealtDamageCriticalHitChance"]),
                     (7029, ["RollCriticalHit"])] or
            any(body[str(pc)][1] != obj for pc in (6845, 6890, 6926, 7029)) or
            body["6962"][2][2] != [obj] or
            damage["ProcessBaseElement"]["operands"]["20"] != ["context",
                ["context", ["field", "SourceCharacter"], ["field", "BattleBuffComponent"]],
                ["call", "ProcessAttackElement", [["self"]]]]):
        raise ValueError("Review Critical Havoc damage identity or timing")
    setter = damage["SetIsCriticalHit"]
    edit = damage["CheckEditableValue:Modify"]
    s, g = setter["operands"], edit["operands"]
    if (s["0"][:2] != ["call", "CheckEditableValue:Modify"] or
            s["0"][2][0] != ["field", "ValueState_CriticalHitRoll"] or s["58"] != ["guard", s["0"][2][-1]] or
            s["72"] != ["assign", ["field", "IsCriticalHit"], ["local", "IsCritical"]] or
            [(x[0], x[2]) for x in setter["steps"] if x[1] == "JumpIfNot"] != [(58, 758)] or
            [(x[0], x[2]) for x in edit["steps"] if x[1] == "JumpIfNot"] !=
            [(41, 207), (86, 207), (131, 1318), (176, 207)] or
            any(g[str(pc)][2] != ["call", "NotEqual_ByteByte", [["local", "Selection"], ["int", state]]] or
                g[str(pc+31)] != ["guard", g[str(pc)][1]] for state, pc in enumerate((10, 55, 100, 145))) or
            g["1302"] != ["assign", ["out", "Allowed"], ["bool", False]] or
            g["1318"] != ["assign", ["out", "Allowed"], ["bool", True]]):
        raise ValueError("Review Critical Havoc edit state")


def check_engine_order(raw):
    actors = {owner: {f["name"]: f for f in items if f["type"] == "Function"}
              for owner, items in packages(raw, "engine")}
    manager = actors["AC_jRPG_BattleManager"]
    stats = actors["AC_jRPG_CharacterBattleStats"]
    check_queue_operands(manager, stats)
    def functions(group, name):
        items, = [fs for k, fs in packages(raw, group) if k == name]
        return {f["name"]: f for f in items if f["type"] == "Function"}
    check_havoc(functions("passives", "BP_LU_CriticalHavoc"), functions("support", "BP_BattleDamages"),
                stats["ReceiveDamageFromObject"])
    # Flow.walk checks actual visitation order. Check the meaning of each
    # selected PC separately so a renamed call cannot silently change it.
    def sites(f, expected):
        by_pc = {s[0]: s for s in f["steps"]}
        for pc, label in expected.items():
            s = by_pc[pc]
            if label not in s[4] and label != s[1]:
                raise ValueError(f"Review {f['name']} at {pc}, expected {label}")

    check_status_actions(raw, actors, sites)
    check_life_actions(raw, actors, sites)
    sites(stats["ReceiveDamageFromObject"], {
        10506: "Greater_DoubleDouble", 12294: "Cancel", 12452: "TriggerABPHitAnimation",
        8174: "TryRollEnemyDodgeFromStats", 8488: "Cancel",
        13876: "TryParryHitFromCharacter", 14593: "OnParrySuccess", 14290: "Cancel",
        14650: "TryDodgeHitFromCharacter", 14883: "OnDodgeSuccess", 14977: "Cancel",
        10828: "ProcessDealtRawDamages", 10895: "ProcessReceivedRawDamages",
        10954: "ApplyActiveModifiers", 10990: "InitFinalDamages", 11026: "ProcessFinalDamages",
        15814: "GetIgnoreShields", 15899: "TryConsumeShieldPoints", 16167: "SetAbsorbedByShield",
        17502: "NotifyListeners", 16240: "ApplyTargetClampAndRounding", 16393: "ReduceHP",
        16578: "AddBreakBarDamage", 16928: "OnCharacterReceivedDamage", 17447: "OnDamageReceivedPublic",
        17386: "CallMulticastDelegate", 17362: "CheckForDeath", 17253: "ProcessRemovedBuffs", 17311: "ProcessRemovedBuffs"})
    damage = stats["ReceiveDamageFromObject"]["operands"]
    # The enemy roll also emits code 1. A miss code alone cannot identify
    # a player dodge. Check the output flags on each player defense exit.
    for pc, code in [("8488", 1), ("14290", 2), ("14977", 1)]:
        if (damage[pc][:2] != ["context", ["local", "local_BattleDamages"]]
                or damage[pc][2][:2] != ["call", "Cancel"] or damage[pc][2][2][0] != ["int", code]):
            raise ValueError("Review defense cancellation at " + pc)
    for call, guard, zero, hit, dodge, parry, parried in [
        ("13876", "13908", "14337", "14364", "14375", "14386", True),
        ("14650", "14691", "15023", "15050", "15061", "15072", False),
    ]:
        if (damage[guard] != ["guard", damage[call][2][1]]
                or damage[zero] != ["assign", ["out", "DamageDealt"], ["decimal", "0.0"]]
                or damage[hit] != ["assign", ["out", "HasHit"], ["bool", False]]
                or damage[dodge] != ["assign", ["out", "DodgeSuccess"], ["bool", not parried]]
                or damage[parry] != ["assign", ["out", "ParrySuccess"], ["bool", parried]]):
            raise ValueError("Review defense output for " + call)
    if (damage["10506"][2] != ["call", "Greater_DoubleDouble", [["field", "CurrentHP"], ["decimal", "0.0"]]]
            or damage["10544"] != ["guard", damage["10506"][1]]
            or damage["12294"][:2] != ["context", ["local", "local_BattleDamages"]]
            or damage["12294"][2][:2] != ["call", "Cancel"] or damage["12294"][2][2][0] != ["int", 0]
            or damage["12488"] != ["assign", ["out", "DamageDealt"], ["decimal", "0.0"]]
            or any(damage[pc] != ["assign", ["out", name], ["bool", False]]
                   for pc, name in [("12515", "HasHit"), ("12526", "DodgeSuccess"), ("12537", "ParrySuccess")])
            or damage["12548"] != ["assign", ["out", "BattleDamages"], damage["12294"][1]]):
        raise ValueError("Review the nonpositive HP cancellation path")
    if (damage["16690"][2] != ["call", "Greater_DoubleDouble", [damage["16645"][2][2][0], ["decimal", "0.0"]]]
            or damage["16728"] != ["guard", damage["16690"][1]]
            or damage["17253"][1][1] != ["local", "local_DamageSourceCharacter"]
            or damage["17311"][1][1] != ["self"]):
        raise ValueError("Review positive damage and buff removal order")
    sites(manager["OnPlayerCharacterKilled"], {
        35: "CallMulticastDelegate", 63: "Internal_MakePlayerCharacterDead", 86: "UpdateBattleTurns",
        424: "OnCharacterKilled", 493: "HasPendingResurrect", 574: "Array_AddUnique", 665: "Array_RemoveItem",
        760: "CheckBattleEnd"})
    sites(stats["Resurrect"], {396: "TryForceUnregisterPendingResurrect", 441: "ResurrectInternal",
                                518: "RegisterPendingResurrect"})
    sites(stats["RecoverHP"], {1300: "GetCurrentAmount", 1354: "Round64", 1474: "FClamp", 1529: "SetHP"})
    sites(stats["ResurrectInternal"], {841: "FClamp", 905: "FCeil", 979: "SetHP", 1115: "OnResurrected"})
    heal = stats["RecoverHP"]["operands"]
    revive = stats["ResurrectInternal"]["operands"]
    if (heal["1354"][2][2] != [heal["1300"][1]] or heal["1391"][2][2] != [heal["1354"][1]]
            or heal["1428"][2][2] != [heal["1391"][1], ["field", "CurrentHP"]]
            or heal["1474"][2][2][0] != heal["1428"][1] or heal["1529"][2] != [heal["1474"][1]]
            or revive["905"][2][2] != [revive["841"][1]] or revive["942"][2][2] != [revive["905"][1]]
            or revive["979"][2] != [revive["942"][1]]):
        raise ValueError("Review recovery rounding")


def encode(db, raw):
    check_engine_order(raw)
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
    for key, value in HIT_SETTINGS.items():
        if luminas[key] != Decimal(value):
            raise ValueError("Review combat callback setting " + key)
    for name, (key, expected) in PERCENT_SETTINGS.items():
        if luminas[key] * 100 != expected or RULES[name]["amount"] != expected:
            raise ValueError("Review balance evidence for " + name)
    skills_balance = {r["setting"]: Decimal(str(r["value"])) for r in settings
                      if r["group"] == "MainCharacterSkills"}
    verify_ranks(luminas, skills_balance)
    verify_foretell(luminas, skills_balance)
    verify_lune(luminas, skills_balance)
    verify_maelle(luminas, skills_balance)
    verify_monoco(luminas, skills_balance)
    for key, expected in {"LightHolder_BaseDamage": "0.3", "UnleashCharge_BaseDamage": "1.5",
                          "UnleashCharge_DamageIncreasePerCharge": "0.2", "Generic_DamageIncreaseForEachQTE": "0.1",
                          "UnleashCharge_DamageMultiplierFullCharges": "1.25",
                          "PerfectRecovery_Gustave_BaseHeal": "0.5", "PerfectRecovery_Gustave_PerfectionPerQte": "1",
                          "Powerful_PerfectionPerQte": "1", "MezzoForte_BaseAPGain": "2",
                          "MezzoForte_APGainPerQTE": "1", "BadOmen_BaseForetell": "2",
                          "FinalPath_BaseForetell": "10", "ShadowTargeting_BaseForetell": "3",
                          "Spark_BaseBurnStacks": "3", "Spark_OverchargeBurnStacks": "5",
                          "PhantomStrike_GradientChargeAmount": "0.35", "CrulerShield_APGain": "2",
                          "BoucheclierShield_OverchargeShields": "1", "CrulerShield_ShieldToApply": "1",
                          "PotierBuff_BaseApPerHeroes": "1", "PotierBuff_BonusApOnOvercharge": "1",
                          "PotierBuff_BonusApPerQte": "1"}.items():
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
    reviewed = RULES.keys() | LISTENERS.keys()
    if reviewed != pids.keys() or RULES.keys() & LISTENERS.keys():
        raise ValueError(f"Review passive coverage: {sorted(reviewed ^ pids.keys())}")
    checked_modifiers = 0
    for p in passive_rows:
        keys = parts(p["balance_keys"])
        if RULES.get(p["id"], {}).get("modifiers") and keys:
            verify_adjustments(p["id"], keys, luminas)
            checked_modifiers += 1
    if checked_modifiers != 91:
        raise ValueError("Review modifier balance coverage")
    passives = [dict(key=p["id"], rule=RULES.get(p["id"]), listener=LISTENERS.get(p["id"]),
                     conflict=p["id"] in CONFLICTS,
                     triggers=parts(p["event_folders"]) + parts(p["handlers"]),
                     evidence=evidence(p, "Luminas", by_asset[p["asset"]])) for p in passive_rows]
    pictos = [dict(key=p["id"], cost=p["cost"], passive=pids[p["passive_id"]]
                   if p["link"] == "explicit" else None) for p in rows("pictos", "id")]
    weapons = [dict(key=key, slots=[[w["slot"], pids[w["passive_id"]]] for w in effects])
               for key, effects in group(rows("weapon_effects", "id, slot"), "id").items()]
    skills = []
    skill_rows = rows("skills", "id")
    wheel = wheel_components(raw, skill_rows, skills_balance)
    verify_tints(raw, skill_rows)
    check_passive_handlers(raw)
    bonuses, observed = action_evidence(raw, skill_rows)
    if missing := SKILLS.keys() - index(skill_rows, "id").keys():
        raise ValueError(f"Missing skills: {sorted(missing)}")
    for r in skill_rows:
        program, value = SKILLS.get(r["id"], ("native", 0))
        conflict = r["id"].startswith(("Consumable_Health_", "Consumable_Revive_"))
        cost = {"Skill": "ap", "Item": "item", "GradientAttack": "gradient"}[r["type"]]
        hits = re.findall(r"\b(\d+) hits?\b", r["description"] or "", re.I)
        if r["id"] in MONOCO and value and hits != [str(value)]:
            raise ValueError("Review Monoco hit count for " + r["id"])
        if r["id"] in MAELLE and program not in {"guardUp", "egide", "lastChance"} and hits != [str(value)]:
            raise ValueError("Review Maelle hit count for " + r["id"])
        ev = evidence(r, "MainCharacterSkills", by_owner[r["script"]])
        if program in {"criticalCharge", "lightningBreak"} and r["script"] not in bonuses:
            raise ValueError("Missing skill charge bonus")
        skills.append(dict(key=r["id"], wheel=wheel.get(r["id"]), bonus=bonuses.get(r["script"], CRIT_POINTS.get(r["id"])),
                           costOverride=COST_OVERRIDES.get(r["id"]), character=r["character"], cost=cost, price=r["ap"],
                           triggerEffect=observed.get(r["id"]), target=TARGETS[r["target"]], program=program, value=value,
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
    review = runpy.run_path(str(Path(__file__).with_name("PassivePaths.py")))["review"]
    owners = {p["id"]: p["asset"].rsplit("/", 1)[-1] for p in passive_rows}
    passive_assets = dict(packages(raw, "passives"))
    runpy.run_path(str(Path(__file__).with_name("SkillEvidence.py")))["review"](passive_assets, owners, SKILL_RULES)
    batch = LISTENERS.keys() | HIT_RULES.keys() | BUFF_RULES.keys() | LIFE_RULES.keys() | SKILL_RULES.keys()
    checks = review(passive_assets.items(), owners, batch, set(HIT_RULES))
    LISTENER_REVIEW["review"](passive_assets, dict(packages(raw, "support")), owners, luminas, checks)
    return dict(build=str(build), passiveReview=checks, handlers=functions, skills=skills, passives=passives, pictos=pictos,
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


def model(rule):
    if not rule:
        return "needs host"
    if rule["op"] == "skillRule":
        return "skill listener"
    if rule["op"] == "lifeRule":
        return "life event"
    if rule["op"] == "buffRule":
        return "status interceptor"
    if rule["op"] == "hitRule":
        return "ordered hit"
    if rule["op"] in ("longerStep", "randomStep"):
        return "wheel"
    if rule["op"] == "stanceRule":
        return "stance"
    if rule["op"] == "fateRule":
        return "foretell"
    if rule["op"] == "rankRule":
        return "perfection"
    if rule["draw"] is not None:
        return "observed draw"
    return "modifier" if rule["modifiers"] else "callback"


def order_report(checks, path):
    with path.open("w", encoding="utf-8", newline="") as f:
        out = csv.writer(f)
        out.writerow(["passive", "link", "owner", "function", "entry", "guards", "requests", "milestones"])
        for key in checks["batch"]:
            evidence = checks["evidence"][key]
            if evidence == "no linked handler":
                out.writerow([key, evidence, "", "", "", "", "", ""])
                continue
            for h in checks["entries"]:
                if key not in h["keys"]:
                    continue
                for (_, guards), calls in zip(h["routes"], h["expected"], strict=True):
                    choices = " ".join(f"{pc}={'T' if val else 'F'}" for pc, val in guards)
                    ordered = " -> ".join(f"{pc} {kind}/{name}" for pc, (kind, name) in calls)
                    sites = next((sites for answers, sites in h["pins"] if answers == guards), [])
                    out.writerow([key, evidence, h["owner"], h["name"], h["start"], choices,
                                  ordered, " ".join(map(str, sites))])


def passive_model(p):
    if p["listener"] == "critical":
        return "conditional critical preset"
    if p["listener"]:
        return "no local mutation" if p["listener"] in MARKERS else "observed callback"
    return model(p["rule"])


def report(c, path):
    path.parent.mkdir(exist_ok=True, parents=True)
    order_report(c["passiveReview"], path.with_name("passive-order.csv"))
    with path.open("w", encoding="utf-8", newline="") as f:
        out = csv.writer(f)
        out.writerow(["kind", "id", "model", "evidence or blocker"])
        for p in c["passives"]:
            r = p["rule"]
            note = str(r) if r else p["listener"] + " (host observation required)"
            if p["listener"] == "critical":
                note = "derive preset from kill callback, source and edit state, verify flag before roll"
            link = c["passiveReview"]["evidence"].get(p["key"])
            if link:
                note = f"{link}. {note}"
            out.writerow(["passive", p["key"], passive_model(p), note])
        for s in c["skills"]:
            out.writerow(["skill", s["key"], s["program"],
                          "raw enemy selector, require native ally recipient" if s["conflict"] else s["target"]])
        for p in c["pictos"]:
            out.writerow(["picto", p["key"], "link" if p["passive"] is not None else "unresolved",
                          c["passives"][p["passive"]]["key"] if p["passive"] is not None else ""])
        for w in c["weapons"]:
            for slot, idx in w["slots"]:
                p = c["passives"][idx]
                out.writerow(["weapon", f"{w['key']} / {slot}", passive_model(p), p["key"]])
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
    mods = sum(r["op"] == "modifier" for r in RULES.values())
    ranks = sum(r["op"] == "rankRule" for r in RULES.values())
    life = len(LIFE_RULES) + len(REVIVE_VARIANTS)
    callbacks = len(RULES) - mods - ranks - len(FATE) - len(TECHNIQUES) - 2 - len(HIT_RULES) - len(BUFF_RULES) - life - len(SKILL_RULES)
    print(f"Exported build {data['build']}: {callbacks} callback, {life} life event, {len(SKILL_RULES)} skill listener, "
          f"{len(BUFF_RULES)} status interceptor, {len(HIT_RULES)} ordered hit, {mods} modifier, "
          f"{ranks} Perfection, {len(FATE)} Foretell, {len(TECHNIQUES)} stance, 2 wheel "
          f"and {len(SKILLS)} skill programs. {len(LISTENERS)} host-observed contracts")

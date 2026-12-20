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
        RULES[key] = dict(trigger=trigger, scope=scope, op=op, amount=amount, limit=limit, modifiers=[], perk=None)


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
MULTIPLIERS = set("""
SoloFighter EffectiveHeal Stance_Heal+OnDStance Masks_DMG+FreeAimIfNotAlmighty
Masks_CritDMG+OnBalanced GradientBreaker BreakDamageOnBurn BreakDamageOnCrit
BreakDamageOnWeakness BreakDamageOnSlow IncreaseCounterDamage DoubleFreeAimDamageAlmighty
ReducedDamageOnHeavy DoubleThird BreakSpecialist
""".split())


def verify_adjustments(name, keys, settings):
    mods = RULES.get(name, {}).get("modifiers", [])
    if not mods or not keys:
        return
    if name == "Warming":
        if settings["Warming_MaxStack"] != 5:
            raise ValueError("Review warming cap")
        keys = [k for k in keys if k != "Warming_MaxStack"]
    for key, m in zip(keys, mods, strict=True):
        raw = settings[key]
        if m["axis"] == "immunity":
            expected = 100
        elif m["axis"] in ("extraAP", "extraShieldsBroken"):
            expected = m["delta"]
        elif m["axis"] == "discount":
            expected = -m["delta"]
        else:
            expected = Decimal(m["delta"]) / 100 + int(name in MULTIPLIERS)
        if raw != expected:
            raise ValueError(f"{name}: review {key} = {raw}, expected {expected}")


# Value is percentage, AP amount, or number of final damage inputs per target.
SKILLS = {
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


def check_rank_handlers(raw):
    """Guard native rank numbers and resurrection eligibility on this build."""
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
            if key in wanted:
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
    if missing := (wanted.keys() | {"BP_LU_aureole"}) - found:
        raise ValueError(f"Missing Perfection handlers: {missing}")


def action_evidence(raw, skills):
    """Read the immediate charge gain and validate reviewed skill branches."""
    checked = RANK_SKILLS | set(CONTACT_GATES) | {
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
                if skill in RANK_SKILLS:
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


def encode(db, raw):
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
    verify_ranks(luminas, skills_balance)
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
    if missing := (RULES.keys() | CONFLICTS.keys()) - pids.keys():
        raise ValueError(f"Missing passives: {sorted(missing)}")
    checked_modifiers = 0
    for p in passive_rows:
        keys = parts(p["balance_keys"])
        if RULES.get(p["id"], {}).get("modifiers") and keys:
            verify_adjustments(p["id"], keys, luminas)
            checked_modifiers += 1
    if checked_modifiers != 59:
        raise ValueError("Review modifier balance coverage")
    passives = [dict(key=p["id"], rule=RULES.get(p["id"]), conflict=p["id"] in CONFLICTS,
                     triggers=parts(p["event_folders"]) + parts(p["handlers"]),
                     evidence=evidence(p, "Luminas", by_asset[p["asset"]])) for p in passive_rows]
    pictos = [dict(key=p["id"], cost=p["cost"], passive=pids[p["passive_id"]]
                   if p["link"] == "explicit" else None) for p in rows("pictos", "id")]
    weapons = [dict(key=key, slots=[[w["slot"], pids[w["passive_id"]]] for w in effects])
               for key, effects in group(rows("weapon_effects", "id, slot"), "id").items()]
    skills = []
    skill_rows = rows("skills", "id")
    check_rank_handlers(raw)
    bonuses, observed = action_evidence(raw, skill_rows)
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
        skills.append(dict(key=r["id"], bonus=bonuses.get(r["script"], CRIT_POINTS.get(r["id"])),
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


def model(rule):
    if not rule:
        return "needs host"
    if rule["op"] == "rankRule":
        return "perfection"
    return "modifier" if rule["modifiers"] else "callback"


def report(c, path):
    path.parent.mkdir(exist_ok=True, parents=True)
    with path.open("w", encoding="utf-8", newline="") as f:
        out = csv.writer(f)
        out.writerow(["kind", "id", "model", "evidence or blocker"])
        for p in c["passives"]:
            r = p["rule"]
            note = CONFLICTS.get(p["key"], " / ".join(p["triggers"]))
            out.writerow(["passive", p["key"], model(r),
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
                out.writerow(["weapon", f"{w['key']} / {slot}", model(p["rule"]), p["key"]])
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
    print(f"Exported build {data['build']}: {len(RULES)-mods-ranks} callback, {mods} modifier, {ranks} Perfection "
          f"and {len(SKILLS)} skill programs")

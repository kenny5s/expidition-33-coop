"""Build 23765773. Reviewed host-dependent callbacks, including aliases.

Each fingerprint covers normalized local operands, branch targets, delegates,
defaults and class references. Any change requires reviewing the script again.
The ordered sites below are also replayed in Lean against the independent Flow
export. A positive guard PC takes the true arm, a negative PC the false arm.
"""
from hashlib import sha256
import json


BINDINGS = {
    "BeneficialContamination": ("contamination", "BP_LU_BeneficialContamination", "c7dd912dd810e5b97d2225aa5f579bdd"),
    "BigEnergyTint": ("gradientTint", "BP_LU_GRadientTint", "f516091e45b4e55658d6c3b90a650c6d"),
    "BigHealingTint": ("forwardRaw", "BP_LU_BigHealingTint", "d592a9e168f76061085c1326436b3bc0"),
    "BrambleSkin": ("bramble", "BP_LU_DealDamageOnHit", "f834e1ddb2a9dd8cbf49323436c83cfd"),
    "BreakEarthBurst": ("earthBurst", "BP_LU_BreakEarthBurst", "02a9987c8b657691fecc8e5ab82a9286"),
    "CharybdeToScylla": ("inherited", "BP_LU_CharybdeToScylla", "b1a1e82f08acd730db8bc76da649ef2d"),
    "CriticalHavoc": ("critical", "BP_LU_CriticalHavoc", "fe46e2ea28f47de775ec636cbeb989a0"),
    "DMG+WhenNoDMGTaken": ("cleanTurns", "BP_LU_DMG+WhenNoDMGTaken", "a2deb098f4e25af0f2c3ee726a2d74aa"),
    "DamageShare": ("share", "BP_LU_DamageShare", "d4001465e4200c49f4882cf62516e648"),
    "Debug_Lune": ("permeateProbe", "BP_LU_Weapon_PermeatePhysicalOnFire", "b9670aad59c3e07fe20c920ebd3c85f2"),
    "Debug_Maelle": ("noClass", "", ""),
    "Debug_Monoco": ("fireStain", "BP_LU_Stains_AdditionalFireStain", "3f271c2b702f2fd2ac77af94ace2ca7e"),
    "Debug_Sciel": ("shotFate", "BP_LU_Foretell_ApplyOnFreeAimShot", "5a18f3a7b8cf87ddcb80642b390b0390"),
    "Debug_Verso": ("doubleRank", "BP_LU_Perfection_Allx2", "5bd6c26a031b300e93a0ac351e277759"),
    "DoubleHit": ("doubleHit", "BP_LU_DoubleHit", "138e81da439dd7071cafdcdfb8b047b3"),
    "Feint": ("feint", "BP_LU_Feint", "a052bb8d2d81540c01ebb354130f4458"),
    "Foretell_ApplyForetellPerChargeOnTwilightSwitch": ("twilightFate", "BP_LU_Foretell_ApplyForetellPerChargeOnTwilightSwitch", "471a456223cad8706fc0d6eb00c4b684"),
    "Foretell_ApplyGreaterRushSlowOnSunMoon": ("chargeTempo", "BP_LU_Foretell_ApplyGreaterRushSlowOnSunMoon", "55949658af8b3a6c6330ce297eec1a82"),
    "Foretell_ApplyGreaterRushSlowOnTwilight": ("twilightTempo", "BP_LU_Foretell_ApplyGreaterRushSlowOnTwilight", "d3f668785f31c2daf2b5d5dddd3a0308"),
    "Foretell_BuffsOnStates": ("phaseAura", "BP_LU_Foretell_BuffsOnStates", "1497a60d660562b48c92362db9fcf5e1"),
    "Foretell_DMG+PerForetell": ("noClass", "", ""),
    "Foretell_DealAOEDamagePerChargeOnTwilightSwitch": ("twilightDamage", "BP_LU_Foretell_DealAOEDamagePerChargeOnTwilightSwitch", "7fa8e76ead32ec955f4d7c5a879e1992"),
    "Foretell_DeathDefenseless": ("deathCard", "BP_LU_Foretell_DeathDefenseless", "54728ceb3c9987325eed1e2ff6b8cbd0"),
    "Foretell_DrawFoolOnForetellStacks": ("foolMap", "BP_LU_Foretell_DrawFoolOnForetellStacks", "f3a19d2ecb28e0ebbf149333a54ae157"),
    "Foretell_EmpressPowerful": ("empressCard", "BP_LU_Foretell_EmpressPowerful", "10708cbaa2522ae6832711449f228933"),
    "Foretell_FoolEverySecondTurn": ("evenCard", "BP_LU_Foretell_FoolEverySecondTurn", "ca4d7256443e886466cbba8f5fb2ec50"),
    "Foretell_PropagateForetellOnApplication": ("spread", "BP_LU_Foretell_PropagateForetellOnApplication", "7ca15acd1b9cda45829260b91a38a519"),
    "Foretell_PropagationOnApplication": ("spread", "BP_LU_Foretell_PropagationOnApplication", "9a0e7bf0d1cd8cf378b917b0d0afbb7e"),
    "Foretell_PropagationOnKill": ("spreadKill", "BP_LU_Foretell_PropagationOnKill", "656c35f1de9d807f412cc9058e2ed373"),
    "Foretell_TryConsumeForDMG+": ("noClass", "", ""),
    "FreeAimDoubleShot": ("twinShot", "BP_LU_FreeAimDoubleShot", "fe49f68cafb55337ef8849fe48e4733f"),
    "FromBehind": ("noClass", "", ""),
    "GainAPOnApplyBuffsDebuffs": ("statusAP", "BP_LU_GainAPOnApplyBuffsDebuffs", "16210dbe854538f69a2a100f07bffab4"),
    "GathererA": ("noClass", "", ""),
    "GreatHealingTint": ("forwardRaw", "BP_LU_GreatHealingTint", "a5a6f12a976b9fb4948bf4f64005eeae"),
    "HazardousChoice": ("emptyEvent", "BP_LU_HazardousChoice", "47162e4e8dac74415d4c18dce13f5d16"),
    "InvertedAffinity": ("inverted", "BP_LU_25PercentMoreDamagewhenCharacterInverted", "ce558886cbf70d6eb65a6cce8cd3629a"),
    "LearnerA": ("noClass", "", ""),
    "LuneDoubleHit": ("queuedHit", "BP_LU_LuneDoubleHit", "a04f23ecc29abf71af1d08d4c0db2fb1"),
    "OverPowered": ("unlock", "BP_LU_Overpowered", "cde02b75f183beb2f172dbb986ae9b3c"),
    "PerfectHeal": ("forwardRaw", "BP_LU_PerfectHeal", "4bd60024178de2beae9af5a0b6b186f1"),
    "PerfectReward": ("inherited", "BP_LU_PerfectReward", "ab3433eeef5d6a0f5dede43308c2de14"),
    "PerfectionOnDamage": ("reverseRank", "BP_LU_PerfectionOnDamage", "ef824770662b96a783f4c64634a909d2"),
    "Perfection_Perfection+butDMG+": ("cappedRank", "BP_LU_AllPerfection+1ButDMGReceivedUp", "64eb982e532107e84c2da596541be30c"),
    "Perfection_PerfectionBaseOnCurrentHP": ("healthRank", "BP_LU_Perfection_BasedOnCurrentHP", "d94ad00296f2f376ed46e986aafb4d46"),
    "Perfection_PerfectionBonusDamageShare": ("rankShare", "BP_BattleBuff_PerfectionRankBonusShare", "e0e61fc9bfee1069e3fb064a432d983c"),
    "Perfection_PerfectionLostOnHeal": ("healLoss", "BP_LU_Perfection_PerfectionLostOnHeal", "aa37f60176e4f9e34634cb96297e41a4"),
    "Perfection_PowerfulOnB": ("rankPower", "BP_LU_Perfection_PowerfulOnRankB", "029d6c8cfe238c773e026bb148aca0df"),
    "Perfection_RushOnS": ("rankRush", "BP_LU_Perfection_RushOnS", "bf4d65a36272acc89dc25783e5764902"),
    "PierceDefense": ("inherited", "BP_LU_PierceDefense", "ef15381f7ee88ae430b36e8a12e50dc6"),
    "PostGradient": ("forwardRaw", "BP_LU_PostGradient", "50631c4eb22c32a3c8a11989879c1085"),
    "PowerfulOnGivingAP": ("emptyEvent", "BP_LU_PowerfulOnGivingAP", "c2a7b0d065585f9bd770305bf5cdb111"),
    "ProBlocker": ("noClass", "", ""),
    "ProRetreat": ("retreat", "BP_LU_ProRetreat", "5b42e0aeccf264b40cee001488fc3cc5"),
    "ProtectingFire": ("inherited", "BP_LU_ProtectingFire", "97c121ef6b093078f8358c52b84b1bb5"),
    "ProtectionSpirit": ("inherited", "BP_LU_ProtectionSpirit", "5990c0cb4aea665f9e3132c759de69fc"),
    "SOSHealingTint": ("emergencyTint", "BP_LU_SosHealingTint", "c5408205efa179b03348594f73dd2292"),
    "SoulEater": ("soulEater", "BP_LU_SoulEater", "c4054530ab0630e93a2d5a392ca76c73"),
    "Stains_Overflow": ("noClass", "", ""),
    "Stance_ShellOnHighHP": ("highShell", "BP_LU_Stance_ShellOnHighHP", "fd82a97ee039870b4701acfe50d8fce3"),
    "TriggerLightningOnCrit": ("lightning", "BP_LU_TriggerLightningOnCrit", "9fe750293f3d77bd3de56746ff9824dd"),
    "Weapon_ATKDMGUpNoAP": ("weaponPower", "BP_LU_Weapon_Attack_DamageUpButNoAPGain", "e75627fe6d95607a8bdd42b51750a042"),
    "Weapon_ATKSPDUpNoAP": ("weaponSpeed", "BP_LU_Weapon_Attack_GiveInitiativeButNoAPGain", "72109d1d54a9f2ecff894010021e79a5"),
    "firstHitApplyMark": ("delayedMark", "BP_LU_FirstHitApplyMark", "ad1613a702a7d4bd75dc11ba7ee17e39"),
}
LISTENERS = {key: row[0] for key, row in BINDINGS.items()}
MARKERS = {"noClass", "inherited", "forwardRaw", "emptyEvent", "permeateProbe"}
BALANCE = {
    "BreakEarthBurst_EarthDamageMultiplier": 5,
    "DMG+WhenNoDMGTaken_DamageIncrementIfNoDamageTaken": 0.2,
    "DMG+WhenNoDMGTaken_Max": 1,
    "DamageShare_PercentDamageSplit": 0.5,
    "Foretell_ApplyOnFreeAimShot_ForetellCount": 1,
    "Feint_BarbapapaStacks": 4,
    "Feint_DamageMultiplier": 7,
    "Foretell_DealAOEDamagePerChargeOnTwilightSwitch_DamagePerCharge": 0.5,
    "GainAPOnApplyBuffsDebuffs_APAmount": 3,
    "InvertedAffinity_DamageIncrease": 0.5,
    "Perfection_PerfectionOnDamage_PerfectionToAdd": 1,
    "Perfection_PerfectionOnDamage_PerfectionToRemove": 3,
    "Perfection_Perfection+butDMG+_PerfectionBonus": 1,
    "Perfection_PerfectionBaseOnCurrentHP_PercentHPInterval": 0.2,
    "SoulEater_DamageMultiplier": 1.3,
    "SoulEater_HpMultiplierToDealDamage": 0.2,
    "Stance_ShellOnHighHP_PercentHealthThreshold": 0.8,
    "TriggerLightningOnCrit_LightningStrikeBaseDamage": 0.5,
    "Weapon_ATKDMGUpNoAP_DamageIncrease": 0.3,
    "Weapon_ATKSPDUpNoAP_InitiativeAmount": 300,
}

# Numeric entries are graph PCs. D and R are the two raw damage callbacks.
ORDERS = [
    ("contamination", 26, [254],
     [(71, "EqualEqual_ByteByte"), (254, "JumpIfNot"), (313, "GainAP"), (356, "LetBool")]),
    ("contamination", 410, [],
     [(10, "LetBool")]),
    ("gradientTint", 122, [],
     [(169, "ChangeGradientGauge")]),
    ("forwardRaw", "D", [],
     [(0, "ProcessDealtRawDamages"), (47, "Return")]),
    ("bramble", "R", [53, 195],
     [(53, "JumpIfNot"), (195, "JumpIfNot"), (335, "ReceiveDamage"), (683, "HitFeedback")]),
    ("earthBurst", 169, [201],
     [(201, "JumpIfNot"), (314, "MakeDamageBuilder"), (427, "DealDamages")]),
    ("critical", 10, [],
     [(10, "LetBool")]),
    ("critical", "ProcessAttackElement", [115],
     [(115, "JumpIfNot"), (129, "SetIsCriticalHit"), (199, "LetBool")]),
    ("cleanTurns", 26, [26, 72, 115, -430],
     [(72, "JumpIfNot"), (115, "JumpIfNot"), (255, "Add_DoubleDouble"), (310, "FMin"), (365, "Let")]),
    ("cleanTurns", 587, [831],
     [(831, "JumpIfNot"), (845, "LetBool"), (856, "Let")]),
    ("cleanTurns", "D", [57],
     [(57, "JumpIfNot"), (205, "AddDamageModifier")]),
    ("share", "R", [58, 207, 604, 842, -604],
     [(58, "PopExecutionFlowIfNot"), (207, "PopExecutionFlowIfNot"), (416, "AddDamageModifier"), (1167, "ComputeDamageShare"), (1280, "MakeDamageBuilder"), (1409, "DealDamages")]),
    ("permeateProbe", "ProcessPermeateDamage", [76],
     [(45, "EqualEqual_ByteByte"), (76, "JumpIfNot"), (90, "Return")]),
    ("fireStain", 53, [173],
     [(173, "JumpIfNot"), (280, "CreateStainByType")]),
    ("shotFate", "D", [63],
     [(63, "PopExecutionFlowIfNot"), (320, "ApplyForetell")]),
    ("doubleRank", "OnPerfectionChanged", [148, 360, -148],
     [(360, "PopExecutionFlowIfNot"), (416, "Multiply_IntInt"), (554, "Let"), (631, "SelectInt"), (686, "Let")]),
    ("doubleHit", 1154, [1207, 1294],
     [(1207, "PopExecutionFlowIfNot"), (1294, "PopExecutionFlowIfNot"), (1333, "Delay")]),
    ("doubleHit", 91, [301, -898, -301],
     [(505, "MakeDamageBuilder"), (676, "AddStraightDamageFlat"), (734, "DealDamages"), (960, "Delay")]),
    ("feint", 1110, [1142, -1015],
     [(877, "Let"), (498, "SpawnObject"), (710, "ChangeStackCount"), (755, "ActivateBuff")]),
    ("feint", 1110, [1142, 1015, 456, -456],
     [(877, "Let"), (178, "ChangeStackCount")]),
    ("feint", "D", [53, -539],
     [(136, "Let"), (163, "IfFifthHit"), (325, "Let"), (470, "AddDamageModifier")]),
    ("twilightFate", 907, [939, 809, -809],
     [(939, "PopExecutionFlowIfNot"), (399, "GetChargeCount"), (455, "ApplyForetell")]),
    ("chargeTempo", 1075, [1182, 1228, 542, -542, -1343],
     [(1182, "PopExecutionFlowIfNot"), (1228, "PopExecutionFlowIfNot"), (647, "SpawnSpeedBuff"), (745, "DispellAllSlowBuffs")]),
    ("chargeTempo", 1075, [1182, -1228, 1343, 204, -204],
     [(1182, "PopExecutionFlowIfNot"), (1343, "PopExecutionFlowIfNot"), (309, "SpawnSlowBuff"), (333, "DispellAllSpeedBuffs")]),
    ("chargeTempo", 1358, [],
     [(1358, "DispellAllSlowBuffs"), (1372, "DispellAllSpeedBuffs")]),
    ("twilightTempo", 1067, [450, -450, 792, -792],
     [(551, "SpawnSpeedBuff"), (893, "SpawnSlowBuff")]),
    ("twilightTempo", 1038, [],
     [(1038, "DispellAllSlowBuffs"), (1052, "DispellAllSpeedBuffs")]),
    ("phaseAura", 1604, [930, 1255],
     [(1255, "JumpIfNot"), (735, "SpawnObject"), (828, "ActivateBuff")]),
    ("phaseAura", 1604, [930, -1255, 1585],
     [(1585, "JumpIfNot"), (572, "SpawnObject"), (665, "ActivateBuff")]),
    ("phaseAura", 1609, [],
     [(1609, "RemoveBuffInstance"), (1676, "RemoveBuffInstance"), (1743, "SpawnObject"), (1836, "ActivateBuff")]),
    ("phaseAura", 1944, [],
     [(1944, "RemoveBuffInstance")]),
    ("twilightDamage", 1491, [1272, 1198, -700, -1198],
     [(113, "GetChargeCount"), (397, "Multiply_DoubleDouble"), (488, "MakeDamageBuilder"), (646, "DealDamages")]),
    ("deathCard", 2012, [2043, 1119, -1119],
     [(2043, "JumpIfNot"), (1316, "SpawnObject"), (1398, "SetIntPropertyByName"), (1435, "Array_Add"), (1654, "ActivateBuff")]),
    ("deathCard", 2012, [-2043, 763, 163, -163, -763],
     [(2043, "JumpIfNot"), (415, "RemoveBuffInstance")]),
    ("foolMap", 215, [253],
     [(253, "JumpIfNot"), (360, "OverrideCardMap")]),
    ("foolMap", 215, [-253],
     [(253, "JumpIfNot"), (503, "ClearOverrideCardMap")]),
    ("empressCard", 10, [41],
     [(41, "JumpIfNot"), (55, "SpawnObject"), (115, "SetIntPropertyByName"), (152, "ActivateBuff")]),
    ("empressCard", 10, [-41],
     [(41, "JumpIfNot"), (260, "RemoveBuffInstance")]),
    ("evenCard", 53, [85, -99],
     [(99, "JumpIfNot"), (222, "OverrideNextTurnCard"), (258, "LetBool")]),
    ("spread", 657, [1137],
     [(1137, "JumpIfNot"), (160, "Array_RemoveItem"), (313, "Array_Random"), (372, "ApplyForetell")]),
    ("spreadKill", 10, [454],
     [(454, "JumpIfNot"), (618, "Array_RemoveItem"), (825, "GetForetellCountOnCharacter"), (888, "Array_Random"), (947, "ApplyForetell")]),
    ("twinShot", "D", [168, -788],
     [(168, "JumpIfNot"), (354, "Array_RemoveItem"), (504, "Array_Random"), (599, "MakeDamageBuilder"), (734, "DealDamages")]),
    ("statusAP", 26, [367],
     [(367, "JumpIfNot"), (535, "GainAP"), (582, "LetBool")]),
    ("statusAP", 636, [],
     [(10, "LetBool")]),
    ("emptyEvent", 10, [],
     [(10, "Return")]),
    ("inverted", 185, [],
     [(10, "SpawnObject"), (40, "SetIntPropertyByName"), (77, "ActivateBuff")]),
    ("inverted", "D", [82, 265, 511, 792, -511],
     [(792, "PopExecutionFlowIfNot"), (1024, "AddDamageModifier")]),
    ("queuedHit", 1408, [1531],
     [(1531, "PopExecutionFlowIfNot"), (1541, "Array_Add"), (1632, "K2_SetTimerForNextTickDelegate"), (1669, "Let")]),
    ("queuedHit", 1725, [156, -878, -156],
     [(1725, "Let"), (387, "MakeDamageBuilder"), (593, "AddStraightDamageFlat"), (655, "DealDamages"), (1248, "Array_Clear")]),
    ("queuedHit", 1757, [1393],
     [(1393, "PopExecutionFlowIfNot"), (15, "K2_ClearAndInvalidateTimerHandle")]),
    ("unlock", 175, [],
     [(175, "AddReference")]),
    ("unlock", 259, [],
     [(259, "RemoveReference")]),
    ("reverseRank", 252, [284],
     [(298, "SetArray"), (416, "OverridePerfectionGainReasons"), (461, "SetArray"), (579, "OverridePerfectionLossReasons")]),
    ("reverseRank", "R", [77],
     [(77, "JumpIfNot"), (350, "AddPerfection")]),
    ("reverseRank", 895, [],
     [(629, "GetDataTableRowFromName"), (843, "RemoveXPerfection")]),
    ("reverseRank", 629, [],
     [(629, "GetDataTableRowFromName"), (843, "RemoveXPerfection")]),
    ("cappedRank", 10, [42],
     [(42, "JumpIfNot"), (149, "Let")]),
    ("cappedRank", "OnPerfectionChanged", [31, -373],
     [(31, "JumpIfNot"), (154, "Add_IntInt"), (373, "JumpIfNot"), (430, "Let")]),
    ("healthRank", 48, [],
     [(141, "MakeLiteralByte"), (171, "SetArray"), (191, "OverridePerfectionGainReasons"), (329, "MakeLiteralByte"), (359, "SetArray"), (379, "OverridePerfectionLossReasons")]),
    ("healthRank", "UpdatePerfectionRank", [544],
     [(336, "FTrunc"), (415, "Map_Find"), (544, "JumpIfNot"), (973, "Map_Find"), (1042, "SetSpecificRank")]),
    ("rankShare", 962, [864, 231, -864],
     [(1067, "ComputeAlliesPerfectionMultiplier"), (1195, "UpdatePerfectionFinalDamageMultipliers"), (241, "SpawnObject"), (271, "SetMapPropertyByName"), (518, "ActivateBuff")]),
    ("healLoss", 10, [],
     [(10, "MakeLiteralByte"), (133, "SetArray"), (153, "OverridePerfectionLossReasons")]),
    ("rankPower", 10, [41, 132],
     [(41, "JumpIfNot"), (132, "JumpIfNot"), (146, "SpawnObject"), (258, "ActivateBuff"), (501, "LetBool")]),
    ("rankPower", 10, [-41],
     [(41, "JumpIfNot"), (536, "MarkBuffForRemoval"), (616, "LetBool")]),
    ("rankPower", 1268, [1268, 1447, 1698],
     [(1447, "JumpIfNot"), (1698, "JumpIfNot"), (1712, "PreventAddBuff")]),
    ("rankRush", 329, [360],
     [(360, "JumpIfNot"), (374, "SpawnObject"), (471, "ActivateBuff"), (536, "LetObj")]),
    ("rankRush", 598, [629],
     [(629, "JumpIfNot"), (643, "MarkBuffForRemoval")]),
    ("emergencyTint", 2030, [2311, 2579, 566, 850, 1052, 1136, 1197, -566],
     [(2311, "PopExecutionFlowIfNot"), (2579, "PopExecutionFlowIfNot"), (2750, "ConsumeBattleItem"), (241, "CallMulticastDelegate"), (1919, "OnActionEffect")]),
    ("soulEater", 10, [42, 116],
     [(116, "JumpIfNot"), (238, "Multiply_DoubleDouble"), (293, "Subtract_DoubleDouble"), (361, "FClamp"), (416, "SetHP")]),
    ("soulEater", "D", [241],
     [(92, "Array_Contains"), (241, "JumpIfNot"), (470, "AddDamageModifier")]),
    ("highShell", 10, [132, 273],
     [(132, "JumpIfNot"), (342, "RemoveBuffInstance")]),
    ("highShell", 10, [132, -273, 1299],
     [(132, "JumpIfNot"), (1368, "RemoveBuffInstance")]),
    ("highShell", 10, [-132, 686, -815],
     [(686, "JumpIfNot"), (1085, "SpawnObject"), (971, "ActivateBuff")]),
    ("highShell", 1462, [1494, 1745, 1836],
     [(1745, "JumpIfNot"), (1850, "SpawnObject"), (1992, "ActivateBuff")]),
    ("lightning", "D", [82, 233],
     [(82, "JumpIfNot"), (233, "JumpIfNot"), (373, "LightningOnCrit")]),
    ("lightning", 620, [],
     [(620, "DelayUntilNextTick")]),
    ("lightning", 15, [-317],
     [(78, "MakeDamageBuilder"), (198, "DealDamages")]),
    ("weaponPower", "ProcessAPChange", [31],
     [(31, "JumpIfNot"), (45, "LetBool"), (56, "Let")]),
    ("weaponPower", "D", [53],
     [(53, "JumpIfNot"), (293, "AddDamageModifier")]),
    ("weaponSpeed", "ProcessAPChange", [31],
     [(31, "JumpIfNot"), (45, "LetBool"), (56, "Let")]),
    ("weaponSpeed", "D", [53],
     [(53, "JumpIfNot"), (130, "AddInitiative")]),
    ("delayedMark", 502, [],
     [(502, "Delay")]),
    ("delayedMark", 15, [68, 182],
     [(68, "PopExecutionFlowIfNot"), (182, "PopExecutionFlowIfNot"), (261, "Let"), (288, "SpawnObject"), (326, "ActivateBuff")]),
    ("delayedMark", 497, [],
     [(469, "Let")]),
]

# Consumers and shared parent helpers outside the individual passive classes.
CONSUMERS = {
    ("BP_BattleDamages", "InitFinalDamages"): "38b42ca9dcfd190efa7604071b0386af",
    ("BP_BattleDamages", "ApplyClamp"): "cf6429c3d27d62ae0f2974961841457e",
    ("BP_PerfectionMechanicComponent", "OverridePerfectionGainReasons"): "61b75508586b02b850edb2e5739961ee",
    ("BP_PerfectionMechanicComponent", "OverridePerfectionLossReasons"): "58d4f3fca311d72586c50748b6733e2f",
    ("BP_BattleBuff_Flee", "ExecuteUbergraph_BP_BattleBuff_Flee"): "def5fc9b5c98c954729059048e5cddfc",
    ("BP_LU_Foretell_ApplyGreaterRushSlow_Base", "DispellBuffList"): "c2e2057a799d6801af9a7ff96ba36491",
    ("BP_LU_Foretell_ApplyGreaterRushSlow_Base", "SpawnSlowBuff"): "f85897d0e8f0e119faf51649568ec253",
    ("BP_LU_Foretell_ApplyGreaterRushSlow_Base", "SpawnSpeedBuff"): "720451b2f685e246fb46e4aa32f518bd",
    ("BP_LU_Foretell_ApplyGreaterRushSlow_Base", "SpawnTrackedBuff"): "654449f473b94baf27f8413a21a9ee98",
}


def fingerprint(rows):
    return sha256(json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()).hexdigest()[:32]


def review(assets, support, owners, settings, checks):
    init, = [f for f in support["BP_BattleDamages"] if f["name"] == "InitFinalDamages"]
    if ([s[:2] for s in init["steps"][:2]] != [[0, "PushExecutionFlow"], [5, "LocalVirtualFunction"]]
            or init["operands"]["5"] != ["call", "ApplyActiveModifiers", []]):
        raise ValueError("Review nested modifier return in InitFinalDamages")
    for key, expected in BALANCE.items():
        if float(settings[key]) != expected:
            raise ValueError("Review listener setting " + key)
    for (owner, name), digest in CONSUMERS.items():
        rows = support[owner] if owner in support else assets[owner]
        f, = [f for f in rows if f["name"] == name]
        if fingerprint(f) != digest:
            raise ValueError(f"Review passive consumer {owner}.{name}")

    handlers = {(h["owner"], h["name"], h["start"]): h for h in checks["entries"]}
    methods = {"D": "ProcessDealtRawDamages", "R": "ProcessReceivedRawDamages"}
    for key, (kind, owner, digest) in BINDINGS.items():
        if owners[key] != owner or (owner and fingerprint(assets[owner]) != digest):
            raise ValueError("Review listener asset or operands " + key)
        pins = [(entry, guards, sites) for tag, entry, guards, sites in ORDERS if kind == tag]
        if not pins:
            if kind not in {"noClass", "inherited", "retreat"} or checks["evidence"][key] != "no linked handler":
                raise ValueError("Unreviewed listener " + key)
            continue
        for entry, guards, sites in pins:
            graph = isinstance(entry, int)
            name = "ExecuteUbergraph_" + owner if graph else methods.get(entry, entry)
            h = handlers[owner, name, entry if graph else 0]
            if key not in h["keys"]:
                raise ValueError("Missing invocation " + key)
            fn, = [f for f in assets[owner] if f["name"] == name]
            steps = {s[0]: s for s in fn["steps"]}
            for pc, label in sites:
                if label not in steps[pc][4] and label != steps[pc][1]:
                    raise ValueError(f"Review {key}.{name} at {pc}, expected {label}")
            h["pins"].append(([(abs(g), g > 0) for g in guards], [pc for pc, _ in sites]))

import Coop.Combat.LifePaths

/-! The same ordered replay used for healing also checks the two raw
Burn handlers. The first hit and subsequent hits enter at the same PC.
The guard at HitCount == 1 determines which calls can be observed. -/
namespace Coop.Combat.SkillPaths

open Recovery (Witness graph)

def raw (name : String) (guards : PassiveOrder.Guards) (sites expected : List Nat) : Witness :=
  ⟨"BP_LU_" ++ name,"ProcessDealtRawDamages",0,guards,sites,expected⟩

def burn (thunder first hasBurn credited : Bool) : Witness :=
  let base := if thunder then 282 else 91
  let count := if thunder then 426 else 235
  let found := if thunder then 562 else 371
  let bonus := if thunder then 899 else 708
  let read := if thunder then [440,485] else [249,294]
  let take := if thunder then [621,706,753,838] else [430,515,562,647]
  let award := if thunder then [950,1013,1207] else [759,822,1012]
  let answers := [(base,true),(count,first)] ++ (if first then [(found,hasBurn)] else []) ++ [(bonus,credited)]
  raw (if thunder then "ThunderSkillConsumeBurn" else "AlmightyConsumeBurn")
    answers (read ++ take ++ award)
    ((if first then read ++ (if hasBurn then take else []) else []) ++ (if credited then award else []))

def burnPaths (thunder : Bool) : List Witness :=
  [burn thunder true true true,burn thunder true true false,burn thunder true false false,
   burn thunder false false true,burn thunder false false false]

theorem checked_later_hit (f : Flow.Script) (thunder : Bool)
    (h : (burn thunder false false true).matches f = true) :
    DamageOrder.path f 0 (burn thunder false false true).guards (burn thunder false false true).sites =
      some (if thunder then [950,1013,1207] else [759,822,1012]) := by
  simp only [Recovery.Witness.matches,Bool.and_eq_true] at h
  cases thunder <;> exact eq_of_beq h.2

def mark (n : Nat) : Witness :=
  graph "InflictMarkIfLess4Ap" 569 ([(770,true)] ++ List.replicate n (363,true) ++ [(363,false)])
    [569,623,698,780,20,50,109,409] ([569,623,698,780] ++ (List.replicate n [20,50,109]).flatten ++ [409])

def branches (yes : Bool) : List Witness :=
  let enabled := fun (xs : List Nat) => if yes then xs else []
  [raw "AttackPropagatesBurn" [(91,true),(368,true),(1004,yes)]
      [150,577,637,667,721,768,858,917,1056] ([150,577,637,667,721,768,858,917] ++ enabled [1056]),
   graph "GradientOvercharge" 102 [(340,yes)] [102,160,350,434,1619,15] ([102,160] ++ enabled [350,434,1619]),
   raw "GradientOvercharge" [(0,yes)] [14,221] (enabled [14,221]),
   graph "SelfBurnButDmg+" 53 [(85,yes)] [99,159,222,272,381,422] (enabled [99,159,222,272,381,422]),
   raw "SelfBurnButDmg+" [(144,yes)] [203,325,388,581] (enabled [203,325,388,581]),
   ⟨"BP_LU_PhysicalFighter","ProcessAttackElement",0,[(191,yes)],[0,205,354],[0] ++ enabled [205] ++ [354]⟩,
   raw "DamageBonusDarkStain" [(77,true),(492,yes)] [229,506,714,897,973]
     ([229] ++ enabled [506,714,897] ++ [973]),
   raw "Stains_ConsumeFourDarkStainsDMG+OnSkills" [(240,yes)] [392,430,649] (enabled [392,430,649]),
   graph "Stains_AdditionalFireStain" 53 [(173,yes)] [53,104,280] ([53,104] ++ enabled [280]),
   graph "Stains_GenerateDarkStainRandom" 188 [(589,yes)] [208,306,357,388,603,707]
     ([208,306,357,388] ++ enabled [603,707]),
   graph "Stains_GenerateLightOrDarkStainRandom" 484 [(573,yes)] [484,515,215,387]
     ([484,515] ++ enabled [215,387]),
   graph "Stains_GenerateLightStainRandom" 215 [(304,yes)] [215,235,411] ([215,235] ++ enabled [411]),
   raw "Stains_GenerateDarkStainRandom" [(95,true),(381,yes)] [0,207,395,464,767]
     ([0,207] ++ enabled [395,464,767]),
   raw "Stains_GenerateLightOrDarkStainRandom" [(272,yes)] [77,286,355,658] (77 :: enabled [286,355,658]),
   raw "ShotApplyAttackConsumeForetell" [(77,true),(144,true),(319,yes)] [227,333,368] (227 :: enabled [333,368]),
   raw "ShotApplyAttackConsumeForetell" [(77,true),(144,false),(470,true),(614,yes)]
     [751,814,910,1000,1081,1391] (enabled [751,814,910,1000] ++ [1081,1391]),
   graph "Stains_ElementalCyclingDMG+" 292 [(324,true),(21,yes)] [10,35,98,194,249,276]
     (10 :: enabled [35,98,194,249,276]),
   raw "DMG+OnAlternatingPhysicalLight" [(58,true),(294,yes),(682,true)]
     [73,522,606,696,707] ([73] ++ enabled [522] ++ [606,696,707]),
   raw "AlmightyDoubleBurn" [(34,yes)] [48,148,337] (enabled [48,148,337])]

def witnesses : List Witness :=
  burnPaths true ++ burnPaths false ++ branches true ++ branches false ++ [0,1,2,3,6].map mark ++
  [graph "InflictMarkIfLess4Ap" 569 [(770,false)] [780,109] [],
   graph "GradientOvercharge" 15 [] [434,15,64] [15,64],
   graph "AlmightyConsumeBurn" 655 [] [15,655,678] [655,678,15],
   graph "AlmightyConsumeBurn" 771 [(557,true),(200,true),(325,true),(557,false)] [210,291,335] [210,291,335],
   graph "ThunderSkillConsumeBurn" 38 [] [10,38] [38,10],
   graph "AlmightyDoubleBurn" 1357 [(1388,true),(696,true),(946,true),(158,true),(158,false),(696,false)]
     [1035,1062,797,263,330,372] [1035,1062,797,263,330,372],
   graph "AttackPropagatesBurn" 26 [(58,true)] [10] [10],
   raw "AttackPropagatesBurn" [(91,true),(368,false)] [150,917,1056] [150],
   graph "ShotApplyAttackConsumeForetell" 26 [] [10,26] [26,10],
   graph "Stains_ConsumeFourDarkStainsDMG+OnSkills" 208 [] [301,348] [301,348],
   graph "Stains_GenerateDarkStainRandom" 791 [] [10] [10],
   raw "Stains_GenerateDarkStainRandom" [(95,false)] [0,395,767] [0],
   graph "DMG+OnAlternatingPhysicalLight" 26 [(58,true),(72,false),(113,true)] [127,10] [127,10],
   graph "DMG+OnAlternatingPhysicalLight" 26 [(58,true),(72,true)] [86,97] [86,97],
   raw "DMG+OnAlternatingPhysicalLight" [(58,true),(294,true),(682,false),(810,true)]
     [73,522,606,824,835] [73,522,606,824,835],
   raw "BaseAttackToDarkStain" [(82,true),(145,true),(285,true),(621,true),(1005,true),
      (621,true),(1005,false),(621,false)] [479,846,1153,1338] [479,846,1153,1338,479,846,479],
   graph "BaseAttackToDarkStain" 333 [(390,false)] [333,497,281] [333,281],
   raw "Stains_ElementalCyclingDMG+" [(53,true),(67,true),(197,false),(647,true)]
     [81,137,704,760,564] [81,137,704,760,564],
   raw "Stains_ElementalCyclingDMG+" [(53,true),(67,true),(197,true)]
     [211,252,263,564] [211,252,263],
   raw "Stains_ElementalCyclingDMG+" [(53,true),(67,false),(400,true),(647,false)] [340,564] [340,564]]

end Coop.Combat.SkillPaths

import Coop.Combat.Contracts

/-! Small synthetic fixtures, usable without an installation or atlas. -/
open Coop Coop.Combat Coop.Prompts

namespace Demo

def hero : Fighter := {team := .expedition,hp := 10,maxHP := 100,ap := 5}
def boss : Fighter := {team := .enemy,hp := 50,maxHP := 50}
def scene : Arena := {roster := #[hero,hero,boss]}

def testRoom : Room.State :=
  {session := 23, checkpoint := ⟨0,1,2⟩, rules := {title := "Local",capacity := 2},
   unlocked := [0,1], clients := [0,1], phase := .playing,
   seats := [⟨⟨0,0⟩,some ⟨"A",.physical⟩⟩,⟨⟨1,0⟩,some ⟨"B",.controller⟩⟩],
   grants := [⟨⟨0,0⟩,.hero 0⟩,⟨⟨1,0⟩,.hero 1⟩,⟨⟨1,0⟩,.party⟩]}

def cue (s : Room.State) (serial : Nat) (prompt : Prompt) (actions : List (Room.PC × Room.Role × Input)) : Cue :=
  let w : Window := ⟨7,42,serial,prompt,10,100⟩
  let id := key s serial w
  let events := actions.map fun (pc,r,input) =>
    Report.mk id pc ⟨pc,0⟩ r (if input == .closed then 100 else 97) input
  ⟨w, ⟨id,s.clients.map (⟨·,id⟩),events,[],false⟩,0,5000⟩

def check (test : Bool) (what : String) : IO Unit :=
  unless test do throw <| IO.userError s!"Combat demo failed: {what}"

def expect {α : Type} (x : Except Err α) : IO α := do
  match x with
  | .error e => throw <| IO.userError s!"Unexpected hold: {repr e}"
  | .ok v => return v

def blocked {α : Type} (x : Except Err α) (reason : Err) : Bool :=
  match x with | .ok _ => false | .error e => e == reason

def exercise : IO Unit := do
  let q := cue testRoom 0 (.attack 1 .y) [(1,.hero 1,.strike .y)]
  let closed := cue testRoom 1 (.attack 1 .x) [(1,.hero 1,.closed)]
  let (log,n) ← expect (combo testRoom {} 1 [q.expected,closed.expected] [q,closed])
  check (n == 1 && log.serial == 2) "QTE success and explicit miss"
  check (blocked (grade testRoom log 1 q) .pending) "stale attack receipt"
  check (blocked (grade testRoom {} 0 q) .unmatchedPrompt) "wrong actor"
  check (blocked (grade testRoom {} 1 {q with now := 99}) .pending) "early award"
  let prompt := Prompt.defense [0,1] [0,1]
  let group := cue testRoom 0 prompt [(1,.party,.parry)]
  let t ← expect (start scene 2 7 42 [0,1])
  let parries : List Verdict := [⟨0,.parry,.parry 1,none,none,none⟩,⟨1,.parry,.parry 1,none,none,none⟩]
  let perk : Rule := {trigger := .other,scope := .owner,op := .rankRule,
                       amount := 0,limit := .always,perk := some .parry}
  let ranked := {hero with equipped := [0],style.meter := some ⟨⟨5,10,15,20,25⟩,4⟩}
  let withMeter := {t with arena := t.arena.put 1 ranked}
  check (blocked (defend #[some perk] testRoom {} withMeter group parries 60) .missingBranch)
    "a shared defense still requires each meter result"
  let reports := parries.map fun v => if v.target == 1 then {v with baseGain := some 1} else v
  let (_,guarded) ← expect (defend #[some perk] testRoom {} withMeter group reports 60)
  check (guarded.arena.roster[1]?.any (fun u => u.style.meter.any fun m => m.points == 6 && m.rank == .c))
    "one authorized parry grants the recipient's own rank bonus"
  let (l,t') ← expect (defend #[] testRoom {} t group parries 20)
  check (counter t' true && !counter t' false && l.serial == 1) "parry chain"
  check (t'.arena.roster[0]?.any (·.ap == 6) && t'.arena.roster[1]?.any (·.ap == 6))
    "one AP per authorized target"
  check (blocked (advance t' .needHost) .missingBranch) "no assumed continuation"
  let stopped ← expect (advance t' .interrupt)
  check (blocked (defend #[] testRoom l stopped group parries 20) .wrongPhase) "interruption"
  let individual := {testRoom with rules.defense := .individual}
  let inputs : List (Room.PC × Room.Role × Input) := [(0,.hero 0,.jump),(1,.hero 1,.closed)]
  let vs : List Verdict := [⟨0,.jump,.jump,none,none,none⟩,⟨1,.closed,.connect {amount := 5},none,none,none⟩]
  let late := cue individual 0 prompt (inputs.take 1)
  check (blocked (defend #[] individual {} t late vs 20) .pending) "silence never misses"
  let ready := cue individual 0 prompt inputs
  check (blocked (defend #[] individual {} t ready parries 20) .unmatchedPrompt) "forged verdict"
  let (_,splitResult) ← expect (defend #[] individual {} t ready vs 20)
  check (!counter splitResult true && splitResult.arena.roster[1]?.any (·.hp == 5)) "split results"
  let effects : Book := #[some {trigger := .death,scope := .others,op := .shield,amount := 3,limit := .always},some {trigger := .death,scope := .owner,op := .revive,amount := 100,limit := .battle}]
  let groupScene := scene.put 0 {hero with equipped := [0,1]}
  let hit := fun i => Event.hit ⟨2,i,{amount := 100}⟩
  let pending ← expect (resolve effects 60 groupScene [hit 0,hit 1])
  check (pending.roster[0]?.any (·.life == .dead) && pending.roster[1]?.any (·.shields == 2) &&
    outcome pending == .wait) "shield applies before pending resurrection"
  let b ← expect (resolve effects 60 pending [.completeRevive 0 0,hit 0])
  check (b.roster[0]?.any (·.life == .dead) && b.roster[1]?.any (·.shields == 5)) "one revive and two deaths"
  check (blocked (resolve effects 1 groupScene [hit 0]) .overflow) "no partial result"
  check (blocked (resolve #[] 60 groupScene [hit 0]) .unverified) "unknown loadout"
  check (blocked (resolve effects 60 (scene.put 0 {hero with equipped := [0,0]}) []) .unverified)
    "duplicate passive"
  let withBuff ← expect (resolve #[] 20 scene [.effect 0 0 .shell 2,.effect 0 0 .burn 2,
    .effect 0 0 .burn 3,.endTurn 0,.endTurn 0])
  check (withBuff.roster[0]?.any (·.statuses == [⟨.burning,5,none⟩])) "duration and stacks"
  let bomb : Book := #[some {trigger := .death,scope := .enemies,op := .bomb,amount := 1,limit := .always}]
  let loaded := t.arena.put 0 {hero with equipped := [0]}
  check (blocked (resolve bomb 50 loaded [hit 0]) (.missingDamage 0 2)) "no guessed bomb damage"
  let settled ← expect (resolve bomb 50 {loaded with blasts := [⟨0,2,{amount := 50}⟩]} [hit 0])
  check (settled.roster[2]?.any (·.life == .queued) && outcome settled == .wait) "queued caster"
  let done ← expect (finishAttack bomb {t with phase := .stopped,arena := settled} 50)
  check (outcome done.arena == .victory && outcome {done.arena with pendingRevives := 1} == .wait)
    "victory waits for callbacks"

end Demo

def main : IO Unit := do
  Demo.exercise
  IO.println "Combat projection scenarios passed."

import Coop.Combat.HitSync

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
  let deciding := {t with phase := .deciding,arena := settled}
  check (blocked (advance deciding .needHost) .missingBranch &&
    blocked (advance deciding .proceed) .pending &&
    blocked (defend bomb testRoom {} {deciding with phase := .awaiting} group parries 50) .wrongPhase &&
    !counter deciding true) "unresolved active caster death cannot authorize another beat"
  let interrupted ← expect (advance deciding .interrupt)
  let done ← expect (finishAttack bomb interrupted 50)
  check (outcome done.arena == .victory && outcome {done.arena with pendingRevives := 1} == .wait)
    "victory waits for callbacks"

open HitSync

def config : Config := {
  room := testRoom, actors := #["A","B","Boss"], seed := 33, mapLoad := "Map.1", turn := 4,
  action := "Cast", book := #[
    some {trigger := .death,scope := .others,op := .shield,amount := 3,limit := .always},
    some {trigger := .death,scope := .owner,op := .revive,amount := 100,limit := .battle},
    some {
      trigger := .other,scope := .owner,op := .modifier,amount := 0,limit := .always,
      modifiers := [⟨.dealt,.critical,.one,50,none,none⟩]}]}

def foe := {boss with equipped := [2]}

def first : Receipt := {
  cue := cue testRoom 0 (.defense [0,1] [0]) [(1,.party,.closed)]
  intended := 0, input := .closed
  draw := ⟨0,2689598439,65,1,true⟩
  base := ⟨8,0,65,1⟩, context := {mode := .skill}
  hit := {
    amount := 12,connected := some true,enteredRaw := some true,reason := some 1,
    criticalHit := some true,brokeTarget := some false}
  impact := ⟨2,0,12,10,0,0,0,.lethal⟩
  phases := ["dealt","received","active","active","init","final","notify","clamp","public","deathcheck"]
  resumes := [(0,0)]
  after := [⟨100,0,5,.ready⟩,⟨10,3,5,.ready⟩,⟨50,0,0,.ready⟩]
  branch := .proceed}

def hits : IO Unit := do
  let initial : Arena := {roster := #[{hero with equipped := [0,1]},hero,foe]}
  let s : HitSync.State := {attack := ← expect (start initial 2 7 42 [0,1])}
  let impact := Event.hit (strike s first)
  check (blocked (resolve config.book 100 s.attack.arena [.completeRevive 0 0,impact]) .stale)
    "reversing the request and completion is impossible"
  let waiting ← expect (resolve config.book 100 s.attack.arena [impact])
  let deciding := {s.attack with phase := .deciding,arena := waiting}
  check (snapshot waiting == [⟨0,0,5,.dead⟩,⟨10,3,5,.ready⟩,⟨50,0,0,.ready⟩] &&
    outcome waiting == .wait && blocked (advance deciding .proceed) .pending && !counter deciding true)
    "shield already applied but revival request has not completed"
  let z ← expect (step config 100 s first)
  check (z.attack.beat == 1 && z.log.serial == 1 && z.attack.phase == .awaiting &&
    z.attack.arena.roster[0]?.any (fun u => u.battle.died && u.battle.revivals == 1 &&
      u.spent.contains 1)) "committed automatic revival"
  let life := z.attack.arena.trace.reverse.filter fun e => match e with
    | .signal _ _ .death | .effect _ _ .shield _ | .effect _ _ .revive _ | .endDeath _
    | .completeRevive .. | .signal _ _ .revived => true
    | _ => false
  check (life == [.signal 0 0 .death,.effect 0 1 .shield 3,.effect 0 0 .revive 100,
    .endDeath 0,.completeRevive 0 0,.signal 0 0 .revived]) "queue order and passive children"
  let key := Rolls.Event.text ⟨"Map.1",7,4,"Cast","Boss","B",1,"crit"⟩
  let second : Receipt := {first with
    cue := cue testRoom 1 (.defense [0,1] [1]) [(1,.party,.closed)], intended := 1,
    draw := ⟨0,Rolls.word 33 key 0,0,1,false⟩, base := ⟨12,0,0,1⟩,
    hit.criticalHit := some false, impact := ⟨2,1,12,10,3,10,2,.absorbed⟩,
    phases := Live.raw ++ Live.tail true, resumes := [],
    after := [⟨100,0,5,.ready⟩,⟨10,2,5,.ready⟩,⟨50,0,0,.ready⟩], branch := .interrupt}
  let stopped ← expect (step config 100 z second)
  check (stopped.attack.phase == .stopped && stopped.log.serial == 2) "ally shield and interrupt"
  check (blocked (step config 100 s second) .stale) "second hit cannot precede the shield grant"
  -- Remove the shared shield. A's revival changes A alone. B should take
  -- the same hit whether A was revived or was untouched on the first beat.
  let independent := {s with attack.arena := s.attack.arena.put 0 {hero with equipped := [1]}}
  let unshielded ← expect (step config 100 independent {first with
    after := [⟨100,0,5,.ready⟩,⟨10,0,5,.ready⟩,⟨50,0,0,.ready⟩]})
  let onlyB := {second with
    base := ⟨4,0,0,1⟩, hit.amount := 4, impact := ⟨2,1,4,10,0,6,0,.hurt⟩,
    phases := Live.raw ++ Live.tail false,
    after := [⟨100,0,5,.ready⟩,⟨6,0,5,.ready⟩,⟨50,0,0,.ready⟩]}
  let withRevive ← expect (step config 100 unshielded onlyB)
  let direct ← expect (step config 100 independent {onlyB with
    cue := cue testRoom 0 (.defense [0,1] [1]) [(1,.party,.closed)],
    after := [⟨10,0,5,.ready⟩,⟨6,0,5,.ready⟩,⟨50,0,0,.ready⟩]})
  check (withRevive.attack.arena.impacts.head? == direct.attack.arena.impacts.head? &&
    (snapshot withRevive.attack.arena).drop 1 == (snapshot direct.attack.arena).drop 1 &&
    blocked (step config 100 z onlyB) .pending)
    "only the shared shield changes B's otherwise independent damage"
  -- A's controller owns the prompt. B is the physical recipient, so its
  -- event key and shields must be used even though the cue still names A.
  let guarded := {s with attack.arena := s.attack.arena.put 1 {hero with shields := 3,egide := 1}}
  let solo := {config with room.rules.defense := .individual}
  let redirected := {second with
    cue := cue solo.room 0 (.defense [0,1] [0]) [(0,.hero 0,.closed)],
    intended := 0, hit.recipient := some 1,
    after := [⟨10,0,5,.ready⟩,⟨10,2,5,.ready⟩,⟨50,0,0,.ready⟩]}
  let intercepted ← expect (step solo 100 guarded redirected)
  check (intercepted.draws == [key] &&
    blocked (step solo 100 guarded {redirected with hit.recipient := none}) .missingBranch &&
    blocked (step solo 100 guarded {redirected with draw.word := first.draw.word}) .stale)
    "interception requires a recipient and a roll bound to that actor"
  let host : Ledger := fun n => [first,second][n]?
  let packets : List Delivery := [⟨0,1,90⟩,⟨1,0,90⟩,⟨0,0,1⟩,⟨0,0,80⟩,⟨0,0,90⟩,⟨0,1,90⟩]
  let peer := packets.foldl (deliver config host) s
  check ((packets.take 3 |>.foldl (deliver config host) s).log.serial == 0 &&
    peer.log.serial == 2 && peer.draws == stopped.draws &&
    peer.attack.arena.trace == stopped.attack.arena.trace) "retry after reordering, wrong sender and overflow"
  let refused := fun (p : Receipt) => (step config 100 s p).toOption.isNone
  check (refused {first with resumes := [],after := [⟨0,0,5,.dead⟩,⟨10,3,5,.ready⟩,⟨50,0,0,.ready⟩]})
    "a matching dead roster cannot release an outstanding revival"
  check (refused {first with resumes := [(1,0)]} && refused {first with resumes := [(0,0),(0,0)]})
    "stale and duplicate resurrection completions"
  check (refused {first with cue.batch.ready := []} && refused {first with cue.batch.events := []} &&
    refused {first with cue.sender := 1} && refused {first with cue.now := 99}) "window authority and closure"
  check (refused {first with intended := 1} && refused {first with hit.recipient := some 1} &&
    refused {first with impact.target := 1}) "misrouted hit"
  check (refused {first with draw.word := 0} && refused {first with draw.occurrence := 1} &&
    refused {first with draw.threshold := 64} && refused {first with draw.scale := 0} &&
    refused {first with hit.criticalHit := some false}) "wrong word, counter, threshold, scale or outcome"
  check (refused {first with hit.amount := 8} && refused {first with phases := Live.raw} &&
    refused {first with hit.brokeTarget := none} && refused {first with base.breakPower := 1} &&
    refused {first with impact.hpAfter := 1} && refused {first with after := []} &&
    refused {first with branch := .needHost}) "damage, path, impact, final state and continuation"
  check (blocked (step config 0 s first) .overflow && blocked (step config 100 z first) .stale)
    "no fuel or repeated receipt"
  IO.println "Hit synchronization passed. Death, ally shielding, revival, second impact and interrupted sequence."

/-- Read the numeric rows of the separately verified Lua fixture. Both
the actor map and non-trace host facts below are synthetic inputs. -/
def fixture (path : String) : IO Unit := do
  let text ← IO.FS.readFile path
  let mut audit : Live.Audit := {}
  let mut links : Live.Links := {}
  for line in (text.replace "\r\n" "\n").splitOn "\n" do
    if line.toList.head?.any Char.isDigit then
      let r ← IO.ofExcept (Live.parseRow (line.splitOn " "))
      links ← IO.ofExcept (links.observe audit r)
      audit ← IO.ofExcept (Live.observe audit r.toRow)
  let [contact] := links.contacts.toList | throw <| IO.userError "Expected one linked damage object"
  let c := {config with actors := #["A","Boss"]}
  let s : HitSync.State := {attack := ← expect (start {roster := #[hero,foe]} 1 7 42 [0])}
  let p := {first with
    cue := cue testRoom 0 (.defense [0] [0]) [(0,.hero 0,.closed)],
    base.damage := 6,hit.amount := 9,impact := ⟨1,0,9,10,0,1,0,.hurt⟩,
    resumes := [],after := [⟨1,0,5,.ready⟩,⟨50,0,0,.ready⟩]}
  let run := observedStep c 100 s p #[4,2]
  let z ← expect (run contact)
  check (z.attack.arena.roster[0]?.any (·.hp == 1)) "Lua to committed HP"
  check (blocked (run {contact with target := 2}) .stale &&
    blocked (run {contact with critical := false}) .stale &&
    blocked (run {contact with millionths := 64000000}) .stale &&
    blocked (run {contact with word := contact.word+1}) .stale &&
    blocked (run {contact with phases := contact.phases.reverse}) .stale) "trace binding"
  IO.println "Lua shared draw and damage callbacks matched the synthetic host receipt."

end Demo

def main (args : List String) : IO Unit := do
  Demo.exercise
  Demo.hits
  if let [path] := args then Demo.fixture path
  IO.println "Combat projection scenarios passed."

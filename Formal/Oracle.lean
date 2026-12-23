import Coop

/-! Generate differential tests from the executable model. No game data,
devices or server are required. Keep wire examples paired with the exact
abstract observations to test the C# parser as well as the comparisons. -/

open Coop Coop.Relay

def roster : List Row := [⟨0,false,true⟩, ⟨1,false,false⟩]

def fight (action : Action) (turn := 3) (rows := roster) : Frame :=
  ⟨1,1,.fight ⟨turn,rows,action⟩⟩

def strike := Action.act 0 (some 7) 1

def frames : Array (Frame × String) := #[
  (⟨1,1,.explore 0 ⟨0,0,0⟩⟩, "A@1 W H 0 0 0 0 0 0 0 0"),
  (⟨1,1,.explore 0 ⟨1500,2000,0⟩⟩, "A@1 W H 1500 2000 0 0 0 0 0 0"),
  (⟨1,1,.explore 0 ⟨1500,2000,1⟩⟩, "A@1 W H 1500 2000 1 0 0 0 0 0"),
  (⟨1,1,.explore 1 ⟨0,0,0⟩⟩, "A@1 W P 0 0 0 0 0 0 0 0"),
  (⟨1,2,.explore 0 ⟨0,0,0⟩⟩, "A@2 W H 0 0 0 0 0 0 0 0"),
  (⟨2,1,.explore 0 ⟨0,0,0⟩⟩, "B@1 W H 0 0 0 0 0 0 0 0"),
  (fight strike, "A@1 B 3 act:Boss:Wave:1 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight (.act 0 (some 7) 2), "A@1 B 3 act:Boss:Wave:2 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight (.act 0 (some 8) 1), "A@1 B 3 act:Boss:Storm:1 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight (.act 1 (some 7) 1), "A@1 B 3 act:Hero:Wave:1 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight (.choose 0), "A@1 B 3 choose:Boss:-:0 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight .wait, "A@1 B 3 wait:-:-:0 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight strike 3 [⟨0,false,true⟩,⟨1,true,false⟩], "A@1 B 3 act:Boss:Wave:1 Boss:50:2:1:3 Hero:0:1:0:2"),
  (fight strike 3 [⟨0,false,false⟩,⟨1,false,true⟩], "A@1 B 3 act:Boss:Wave:1 Boss:50:2:0:3 Hero:10:1:1:2"),
  (⟨1,1,.paused⟩, "A@1 M pause"),
  (⟨1,1,.loading⟩, "A@1 M loading"),
  (fight strike, "A@1 B 3 act:Boss:Wave:1 Boss:49:1:1:1 Hero:11:4:0:3"),
  (fight strike 4, "A@1 B 4 act:Boss:Wave:1 Boss:50:2:1:3 Hero:10:1:0:2"),
  (fight strike 3 [⟨0,false,true⟩], "A@1 B 3 act:Boss:Wave:1 Boss:50:2:1:3"),
  (⟨1,2,.fight ⟨3,roster,strike⟩⟩, "A@2 B 3 act:Boss:Wave:1 Boss:50:2:1:3 Hero:10:1:0:2")
]

def bit (b : Bool) := if b then 1 else 0

def combatCases (out : IO.FS.Handle) : IO Unit := do
  let lives := #[Replica.Life.alive, .dead, .queued]
  let histories : Array (List Replica.Event) := #[[], [.death 4, .revive 4], [.death 3, .revive 3]]
  for host in [false,true] do
    for sender in [false,true] do
      for hi : i in [0:lives.size] do
        for hj : j in [0:lives.size] do
          for ha : a in [0:histories.size] do
            for hb : b in [0:histories.size] do
              for fault in [0:6] do
                let g : Replica.View := ⟨if host then .host else .guest, 1, 1, false,
                  [.alive,.alive,.alive,lives[i]], histories[a], 1, [2]⟩
                let s : Replica.View := ⟨if sender then .host else .guest, if fault == 1 then 2 else 1,
                  if fault == 2 then 2 else 1, fault == 3, [.alive,.alive,.alive,lives[j]], histories[b],
                  if fault == 4 then 2 else 1, [if fault == 5 then 3 else 2]⟩
                out.putStrLn s!"C {bit host} {bit sender} {i} {j} {a} {b} {fault} {bit (Replica.canInstall g s)}"

/- Finite executable instance of the generic shadow reducer. All inputs are
synthetic. Compare the whole frontier as well as every committed receipt. -/
namespace ShadowCases
open Coop.Shadow Coop.Deadline

structure Hero where
  hp : Nat
  maxHp : Nat
  ap : Nat
  revive : Bool
  bomb : Bool
  energy : Bool
  deriving DecidableEq

structure Board where
  party : List Hero
  enemy : Nat
  deriving DecidableEq

structure Outcome where
  defenses : List Defense
  deaths : Nat
  revived : Nat
  bombs : Nat
  deriving DecidableEq

def mask (bits : List Bool) : Nat :=
  bits.foldr (fun b n => bit b + 2*n) 0

def resolve (s : Board) (damage : Nat) (ds : List Defense) : Board × Outcome :=
  let damaged := s.party.zipWith (fun h d =>
    if d = .miss then {h with hp := h.hp - damage} else h) ds
  let deaths := damaged.map (fun h => h.hp == 0)
  let bombs := damaged.map (fun h => h.hp == 0 && h.bomb)
  let revived := damaged.map (fun h => h.hp == 0 && h.revive)
  let grants := damaged.map (fun h => h.hp == 0 && h.revive && h.energy)
  let bonus := (grants.filter id).length
  let survivors := damaged.zipWith (fun h grantsSelf =>
    let hero := if h.hp == 0 && h.revive then {h with hp := h.maxHp, revive := false} else h
    if hero.hp == 0 then hero else {hero with ap := min 9 (hero.ap + 3*(bonus - bit grantsSelf))}) grants
  (⟨survivors,s.enemy - 10*(bombs.filter id).length⟩,⟨ds,mask deaths,mask revived,mask bombs⟩)

inductive Projection
 | roster (live : Nat)
 | lifecycle (live : Nat) (events : List (Nat × Nat))
 | counters (live : Nat) (events : List Outcome)
 | status (board : Board) (events : List Outcome)
 deriving DecidableEq

def project (k : Use) (p : Future Board Outcome) : Option Projection :=
  let live := mask (p.world.party.map fun h => h.hp != 0)
  if live == 0 || p.world.enemy == 0 then none else
  match k with
  | .hit | .target => some (.roster live)
  | .life => some (.lifecycle live (p.staged.map fun e => (e.deaths,e.revived)))
  | .counter => some (.counters live p.staged)
  | .status => some (.status p.world p.staged)
  | _ => none

def answer (code : Nat) : Option Defense :=
  match code % 4 with
  | 1 => some .miss
  | 2 => some .dodge
  | 3 => some .parry
  | _ => none

def encode (s : Board) (e : Outcome) : String :=
  let party := s.party.flatMap (fun h => [h.hp,h.ap,bit h.revive])
  let defenses := e.defenses.foldr (fun d n =>
    4*n + match d with | .miss => 1 | .dodge => 2 | .parry => 3) 0
  String.intercalate "," ((party ++ [s.enemy,defenses,e.deaths,e.revived,e.bombs]).map toString)

def casesFor (out : IO.FS.Handle) : IO Unit := do
  let kinds := #[Use.hit, .target, .counter, .life, .status, .unknown, .boundary]
  let scenarios := [(0,1000,15,81),(1,1000,15,81),(2,1000,15,81),(3,1000,15,81),
                    (4,1000,15,81),(5,1000,15,81),(6,1000,15,81),(1,67,66,81),
                    (1,67,67,81),(0,1000,250,81),(0,1000,249,81),(1,1000,0,8)]
  for layout in [Layout.pair,.twoHost,.twoGuest] do
    let n := layout.hosts + layout.guests
    let beat : Beat := ⟨1,1,1,0,0,layout,List.range n⟩
    for (damage,enemy) in [(3,30),(10,30),(10,8),(15,30)] do
      let party : List Hero := [⟨14,14,1,false,false,false⟩,⟨10,10,0,true,true,true⟩,⟨8,8,8,false,true,false⟩]
      let board : Board := ⟨party.take n,enemy⟩
      for code in [0:4^n] do
        let reports := fun slot => answer (code / 4^slot)
        for (k,ticks,age,cap) in scenarios do
          let frame : Shadow.Frame Nat := ⟨beat,damage,reports,0,[⟨kinds[k]?.getD .unknown,ticks,1000⟩]⟩
          let s : Window Board Nat := ⟨⟨0,board⟩,[frame],false⟩
          let lim : Limits := ⟨3,cap,250,100,100⟩
          let ok := (preview resolve project lim age s).isSome
          let possibilities := expand resolve [⟨board,[]⟩] frame
          let fork := if timely lim age frame && possibilities.length ≤ cap then
            String.intercalate ";" (possibilities.map fun p => match p.staged with
              | [e] => encode p.world e
              | _ => "invalid")
            else "-"
          let committed := match confirm resolve s .host beat false with
            | some (after,e) => encode after.confirmed.world e
            | none => "-"
          out.putStrLn s!"S {layout.hosts}+{layout.guests} {damage} {enemy} {code} {k} {ticks} {age} {cap} {bit ok} {fork} {committed}"

end ShadowCases

def vectors (out : IO.FS.Handle) : IO Unit := do
  ShadowCases.casesFor out
  combatCases out
  for count in [0:7] do
    for mask in [0:2^count] do
      for isolated in [false,true] do
        let reports := (List.range count).map fun pc => mask.testBit pc
        let ok := Campaign.approved isolated reports
        out.putStrLn s!"CA {bit isolated} {count} {mask} {bit ok}"
  for seed in [0,1,0x13198a2e,0x80000000,0xffffffff] do
    for turn in [1,21,2147483647] do
      for target in ["Hero_C.1.Hero","Hero_C.2.Hero"] do
        for reason in [4,6,255] do
          for n in [0,1,2,4095] do
            let event : Rolls.Event := ⟨"Tower@1",2,turn,"act:Boss:Wave:3","Boss_C.0.Boss",target,reason,"crit"⟩
            let w := Rolls.word seed event.text n
            out.putStrLn s!"G {seed} {turn} {target} {reason} {n} {w} {bit (Rolls.critical w 375 10)}"
  let ns := [0,1,2,3,2147483646,2147483647]
  for n in ns do
    for completed in ns do
      for heard in ns do
        if completed > n || heard > n then continue
        for next in ns do
          for done in ns do
            let ok := Campaign.canAdvance ⟨n,completed,heard⟩ next done
            out.putStrLn s!"A {n} {completed} {heard} {next} {done} {bit ok}"
  let logs : List (String × DamageLog.History) :=
    [("-",[]), ("040",[(4,false)]), ("041",[(4,true)]), ("060",[(6,false)]),
     ("041061",[(4,true),(6,true)]), ("041060",[(4,true),(6,false)]), ("040041",[(4,false),(4,true)])]
  for (u,a) in logs do
    for (v,b) in logs do
      for t in [17,21] do
        out.putStrLn s!"H {u} {v} {t} {bit (DamageLog.conflict a b)} {bit (decide (a = b))} {bit (DamageLog.resumeWorld a b 21 t)}"
  let stages : List (String × Windup.Phase) := [("w",.waiting), ("a",.active), ("x",.missed)]
  for (s,u) in stages do
    for (t,v) in stages do
      for x in [1,2] do
        for y in [1,2] do
          for m in [0:4] do
            for n in [0:4] do
              let a : Windup.Ticket := ⟨u,x,m⟩
              let b : Windup.Ticket := ⟨v,y,n⟩
              out.putStrLn s!"W {s} {x} {m} {t} {y} {n} {Windup.decision a b} {bit (Windup.live a b)}"
  for layout in [Layout.pair,.twoHost,.twoGuest] do
    for p in [0:4] do
      out.putStrLn s!"P {layout.hosts}+{layout.guests} {p} {bit (owns layout .host p)} {bit (owns layout .guest p)}"
      for side in [Side.host,Side.guest] do
        for port in [0:2] do
          out.putStrLn s!"Y {layout.hosts}+{layout.guests} {bit (side == .host)} {p} {port} {bit (route layout side p port)}"
      for b in [0:4] do
        for c in [0:4] do
          out.putStrLn s!"L {layout.hosts}+{layout.guests} {p+1}{b+1}{c+1} {bit (validSlots layout p b c)}"
  for gap in [0:2502] do
    out.putStrLn s!"D {gap} {moveQuarters gap}"
  for (_,wire) in frames do out.putStrLn ("V " ++ wire)
  for hi : i in [0:frames.size] do
    for hj : j in [0:frames.size] do
      let a := frames[i].1
      let b := frames[j].1
      out.putStrLn s!"M {i} {j} {bit (compatible a b)}"
      if i != j && i != 0 && i != 6 then continue
      for host in [true,false] do
        for (age,rtt) in [(0,10),(100,101),(101,110),(250,500),(251,500),(10,501)] do
          for fault in [0:5] do
            let l : Link := ⟨fault != 1, age, rtt, fault != 2, 1, if fault == 3 then 0 else 1, fault != 4⟩
            let side := if host then Side.host else Side.guest
            let active := relay true l a b
            let write := correct side true l a b age
            out.putStrLn s!"R {i} {j} {bit host} {age} {rtt} {fault} {bit active} {bit write}"
  let hit : Hit := ⟨1,1,3,roster,0,7,1⟩
  for edge in [false,true] do
    for delta in [1,20,119,120,121,240] do
      for elapsed in [0,1,23,24,25] do
        let pending := buffer hit hit.next (some hit) edge 0
        let play := (consume pending hit.next delta).1 && pulse delta (delta+elapsed)
        out.putStrLn s!"T {bit edge} {delta} {elapsed} {bit play}"
  for grade in [0,1,2,3,4,255] do
    for lo in [0,150,400] do
      for hi in [150,400] do
        for tick in [0,149,150,151,399,400,401] do
          let ok := RoomQueue.timelyGrade grade tick lo hi
          out.putStrLn s!"AG {grade} {tick} {lo} {hi} {bit ok}"
  let contacts : List (String × List (Nat × Bool)) :=
    [("j2,j3",[(2,true),(3,true)]),("j3,j2",[(3,true),(2,true)]),
     ("j2,j2",[(2,true),(2,true)]),("d2,d3",[(2,false),(3,false)]),
     ("j2,h3",[(2,true),(3,false)]),("j2",[(2,true)])]
  for host in [true,false] do
    for seat in [1,2] do
      for opening in [true,false] do
        for damage in [true,false] do
          for here in [0,1,2] do
            for peer in [1,2] do
              for (codes,seen) in contacts do
                let r : JumpWindow.Party.Replay :=
                  ⟨host == (seat == 1),opening,damage,here < 2,peer == 2,false,[2,3],seen⟩
                let ok := JumpWindow.Party.permitted r
                out.putStrLn s!"JL {bit host} {seat} {bit opening} {bit damage} {here} {peer} {codes} {bit ok}"
  for tutorial in [true,false] do
    for enabled in [true,false] do
      for ally in [true,false] do
        for x in [0,2147483647,2147483648,4294967295] do
          for y in [0,2147483647,2147483648,4294967295] do
            let n : Nat := match Rolls.Cruler.select tutorial enabled ally x y with
              | .shield => 1
              | .hammer => 2
              | .jump => 3
            out.putStrLn s!"CR {bit tutorial} {bit enabled} {bit ally} {x} {y} {n}"
  for first in [0,1,13,20] do
    for current in [1,6,7,8,13,19,20,21,26,27] do
      for receipt in [0:30] do
        out.putStrLn s!"U {first} {current} {receipt} {bit (SharedControl.fresh first current receipt)}"
  for first in [0,1,13] do
    for current in [13,40] do
      for receipt in [0,1,12,13,14,39,40,41] do
        for accepted in [0,14] do
          for now in [19,20,519,520,521] do
            let ok := SharedControl.turnFresh first current receipt accepted 20 now
            out.putStrLn s!"UT {first} {current} {receipt} {accepted} 20 {now} {bit ok}"
  let phases : List Transitions.Phase := [.prepared,.committed,.applied,.verified,.failed]
  for host in [true,false] do
    for p in phases do
      for q in phases do
        let cmd := Transitions.decision host p q
        out.putStrLn s!"X {bit host} {Transitions.code p} {Transitions.code q} {Transitions.wire cmd}"
  for start in [1,7] do
    for now in [1,2,8,13,14,601,602,608] do
      for stamp in [0,1,2,6,7,8,13,600,601,607] do
        out.putStrLn s!"Z {start} {now} {stamp} {bit (Transitions.current start now stamp)}"
  for result in [0:4] do
    for pending in [0,1,3] do
      for same in [true,false] do
        for held in [true,false] do
          for rolled in [true,false] do
            let ok := Victory.canRelease result pending same held rolled
            out.putStrLn s!"VR {result} {pending} {bit same} {bit held} {bit rolled} {bit ok}"
  for word in [0,1,15,65535,2147483647,4294967295] do
    for count in [1:33] do
      out.putStrLn s!"FR {word} {count} {Kismet.forcedRank word count}"
  for waiting in [true,false] do
    for time in [0,1,999,1000,1001,12500,300000] do
      for deadline in [0,1,999,1000,1001,12500,300000] do
        out.putStrLn s!"QT {bit waiting} {time} {deadline} {Kismet.visibleTime waiting time deadline}"
  for prior in ["-", "p0", "s1,p10"] do
    for grade in [CombatChoice.Grade.perfect, .success, .failedPress, .expired] do
      for track in [0,1,10,255,256] do
        let token := CombatChoice.token grade track
        let right := CombatChoice.observed prior grade track
        for actual in [prior, right, right ++ ",p0", "p0", "s0", "f0"] do
          let ok := CombatChoice.history prior actual grade track
          out.putStrLn s!"QH {prior} {actual} {token} {bit ok}"
  let win : Victory.Evidence := ⟨"A@1",1,4,"AF1",1⟩
  let cases := [win, {win with world := "A@2"}, {win with encounter := 2},
    {win with turn := 5}, {win with damage := "AF0"}, {win with result := 2}]
  for host in [true,false] do
    for held in [true,false] do
      for peer in [true,false] do
        for (other,i) in cases.zipIdx do
          for k in [Victory.key win, "verdict.A@1.1.5.1"] do
            let ok := Victory.agree host held peer k win other
            out.putStrLn s!"VA {bit host} {bit held} {bit peer} {i} {k} {bit ok}"
  for guest in [true,false] do
    for idle in [true,false] do
      for count in [0,1,2] do
        for serial in [2,3,4] do
          for load in [1,2] do
            for ticket in [0,3,4,9,10] do
              let ok := Transitions.Interaction.canPrepare guest idle count 2 1 serial load ticket 10
              out.putStrLn s!"J {bit guest} {bit idle} {count} {serial} {load} {ticket} {bit ok}"
  for hosts in [1,2] do
    for seat in [1,2,3] do
      let k := HostImpact.sample seat
      let owner := decide (seat ≤ hosts)
      let r : HostImpact.Report := ⟨k,owner,true⟩
      let cases := [some r, none, some {r with fromHost := !owner}, some {r with connected := false},
        some {r with key := {k with world := "A@2"}}, some {r with key := {k with target := 3}},
        some {r with key := {k with revision := 1}}, some {r with key := {k with ordinal := 2}},
        some {r with key := {k with guestOpening := 12}}, some {r with key := {k with seat := 4-seat+1}}]
      for (report,i) in cases.zipIdx do
        for loss in [0,1,200,999,1000,1001] do
          let result := HostImpact.orderHit k report hosts 1000 loss
          let hp := result.map (fun d => d.before-d.loss) |>.getD 0
          out.putStrLn s!"HI {hosts} {seat} {i} {loss} {hp}"
  out.putStrLn "END"

def main (args : List String) : IO Unit := do
  let [dest] := args | throw (IO.userError "Supply an output path")
  IO.FS.withFile dest .write vectors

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

def vectors (out : IO.FS.Handle) : IO Unit := do
  combatCases out
  let ns := [0,1,2,3,2147483646,2147483647]
  for n in ns do
    for completed in ns do
      for heard in ns do
        if completed > n || heard > n then continue
        for next in ns do
          for done in ns do
            let ok := Campaign.canAdvance ⟨n,completed,heard⟩ next done
            out.putStrLn s!"A {n} {completed} {heard} {next} {done} {bit ok}"
  for layout in [Layout.pair,.twoHost,.twoGuest] do
    for p in [0:4] do
      out.putStrLn s!"P {layout.hosts}+{layout.guests} {p} {bit (owns layout .host p)} {bit (owns layout .guest p)}"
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
  out.putStrLn "END"

def main (args : List String) : IO Unit := do
  let [dest] := args | throw (IO.userError "Supply an output path")
  IO.FS.withFile dest .write vectors

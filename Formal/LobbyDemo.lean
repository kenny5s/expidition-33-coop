import Coop

/-! Offline acceptance trace. Run with lake env lean --run LobbyDemo.lean.
All saves, names, latency samples and permits in this file are synthetic. -/
open Coop Coop.Room Coop.Prompts
namespace Walkthrough

def ensure (b : Bool) (what : String) : IO Unit :=
  unless b do throw (IO.userError s!"Failed check — {what}")

def expect {α : Type} (o : Option α) (what : String) : IO α := do
  let some x := o | throw (IO.userError s!"Unexpected rejection — {what}")
  return x

def act (s : State) (sender : PC) (a : Room.Action) : IO State :=
  expect (Room.step s sender a) (reprStr a)

def original : Profiles.Store := {current := ⟨⟨0,71,92⟩,.solo,5⟩}
def p1 : Pad := ⟨0,0⟩
def p2 : Pad := ⟨1,0⟩
def p3 : Pad := ⟨1,1⟩

def sample : Rules := {title := "Lanterns", capacity := 7, verifier := some 30}

def makeLobby : IO State := do
  ensure (hostSave 1 77 original (some original.current) [0]).isNone "non-host backup"
  ensure (hostSave 0 77 original none [0]).isNone "missing solo backup"
  let wrong := {original.current with file.index := 0}
  ensure (hostSave 0 77 original (some wrong) [0]).isNone "wrong index"
  let d ← expect (hostSave 0 77 original (some original.current) [0,1,2,3,4]) "start host"
  let saved := {d.store with current.file.data := 81}
  ensure (Profiles.enter saved .solo (some original.current)).isNone "stale receipt"
  let solo ← expect (Profiles.enter saved .solo (some saved.current)) "return to solo"
  ensure (solo.backups == [saved.current,original.current]) "both save modes retained"
  ensure (configure host d {sample with title := "   "}).isNone "blank title"
  ensure (configure host d {sample with capacity := 0}).isNone "zero seats"
  let openRoom ← expect (configure host d {sample with verifier := none, availableOnly := false}) "public room"
  let guest ← act openRoom 2 (.connect none)
  let reserved ← act guest 2 (.pressY 0)
  ensure (Room.step reserved 0 .start).isNone "cannot launch while typing"
  ensure (Room.step reserved 2 (.enterName 0 ⟨"  ", .physical⟩)).isNone "empty name"
  let free ← act reserved 2 (.enterName 0 ⟨"Guest", .controller⟩)
  let future ← act free 2 (.assign ⟨2,0⟩ (.hero 5))
  ensure (controllers future (.hero 5)).isEmpty "reserved hero is still locked"
  let room ← expect (configure host d sample) "private lobby"
  ensure (slots room == List.replicate 7 .pressY) "empty lobby slots"
  ensure (Room.step room 1 (.connect none)).isNone "missing verifier approval"
  ensure (Room.step room 1 (.connect (some ⟨76,1,30⟩))).isNone "wrong lobby"
  ensure (Room.step room 1 (.connect (some ⟨77,2,30⟩))).isNone "wrong client"
  ensure (Room.step room 1 (.connect (some ⟨77,1,31⟩))).isNone "wrong verifier"
  let mut s := room
  for pc in [1,2,3,4,5] do
    s ← act s pc (.connect (some ⟨77,pc,30⟩))
  let players : List (Pad × Name) := [
    (p1, ⟨"Aster",.controller⟩), (p2, ⟨"Bryn",.physical⟩), (p3, ⟨"Cole",.controller⟩),
    (⟨2,0⟩, ⟨"Drew",.controller⟩), (⟨3,0⟩, ⟨"Eli",.physical⟩),
    (⟨4,0⟩, ⟨"Faye",.physical⟩), (⟨5,0⟩, ⟨"Grey",.controller⟩)]
  for (p,n) in players do
    ensure (Room.step s p.pc (.enterName p.port n)).isNone "Y required"
    s ← act s p.pc (.pressY p.port)
    ensure (Room.step s p.pc (.pressY p.port)).isNone "duplicate reservation"
    s ← act s p.pc (.enterName p.port n)
  ensure (Room.step s 0 (.pressY 1)).isNone "full lobby"
  ensure ((controllers s .party).map Seat.pad == [p1]) "default P1"
  ensure (Room.step s 1 (.assign p2 .party)).isNone "party cannot span PCs"
  ensure (Room.step s 1 (.assign p1 (.hero 0))).isNone "cannot claim another PC's pad"
  s ← act s host (.unassign p1 .party)
  for p in [p2,p3] do
    s ← act s p.pc (.assign p .party)
    s ← act s p.pc (.assign p (.hero 1))
  ensure (Room.step s 2 (.assign ⟨2,0⟩ (.hero 1))).isNone "hero cannot span PCs"
  s ← act s host (.assign p1 (.hero 0))
  for pc in [2,3,4] do s ← act s pc (.assign ⟨pc,0⟩ (.hero pc))
  ensure (Room.step s 5 (.assign ⟨5,0⟩ (.hero 5))).isNone "strict lobby availability"
  ensure (Room.step s 5 .start).isNone "only the host starts"
  s ← act s host .start
  ensure (!s.grants.any fun g => g.pad.pc == 5) "join with zero roles"
  s ← act s 5 (.assign ⟨5,0⟩ (.hero 5))
  ensure (controllers s (.hero 5)).isEmpty "locked assignment is dormant"
  s ← act s 0 (.unlock 5)
  ensure ((controllers s (.hero 5)).length == 1) "unlock activates an in-game assignment"
  return s

def labels (h : HUD) : List String :=
  h.owners.flatMap fun (_,seats) => seats.filterMap fun x => x.name.map Name.text

def ping : PC → Option Nat
  | 0 => some 0 | 1 => some 164 | 2 => some 55 | 3 => some 27 | 4 => some 78 | _ => none

def mkBatch (s : State) (serial : Nat) (prompt : Prompt) : Batch :=
  let id := key s serial ⟨12,18,serial,prompt,200,400⟩
  ⟨id,s.clients.map (fun pc => ⟨pc,id⟩),[],[],false⟩

def report (b : Batch) (p : Pad) (role : Role) (i : Input) (time := 310) : Report :=
  ⟨b.id,p.pc,p,role,time,i⟩

def exercise (s : State) (l : Log) (p : Prompt) (r : Role) (i : Input) : IO Log := do
  let b := mkBatch s l.serial p
  let h := hud s (.cue p) ping
  ensure (labels h == ["Bryn","Cole"]) "show every assigned person"
  ensure (h.latency.length == 6 && h.latency.getLast? == some (5,none)) "retain unknown latency"
  ensure (offset s p 1 164 == 0 && offset s p 4 164 == 82) "observer delay"
  ensure (offset s p 4 900 == 120) "bounded observer delay"
  let win := report b p2 r i
  let miss := report b p3 r .closed 400
  let raw : Round := ⟨b.id,b.ready,[]⟩
  ensure (submit s {raw with ready := b.ready.drop 1} win).isNone "all clients ready"
  ensure (submit s raw {win with sender := 2}).isNone "wrong machine"
  ensure (submit s raw {win with localMs := 400}).isNone "close boundary"
  ensure (submit s raw {miss with localMs := 399}).isNone "premature timeout"
  ensure (submit s raw {win with id.serial := 80}).isNone "stale input"
  ensure (submit s raw {win with input := .strike .b}).isNone "wrong button or prompt"
  let partialBatch := {b with events := [miss]}
  ensure (commit s l partialBatch host 9000).isNone "a silent pad never misses by timeout"
  let closed := {b with events := [miss,report b p2 r .closed 401]}
  ensure (result s (closed.answers s) r == some .closed) "both pads explicitly closed"
  let complete := {b with events := [miss,win,win,report b p3 r i]}
  ensure (complete.answers s == [win,miss]) "one accepted winner, duplicates ignored"
  ensure (commit s l complete host 399).isNone "cannot cut off a jump or attack window"
  ensure (commit s l complete 1 500).isNone "only host settles"
  ensure (commit s l {complete with interrupted := true} host 500).isNone "interrupted"
  let ko := {complete with pending := [.knockout 2]}
  ensure (commit s l (ko.complete [.revive 2]) host 500).isNone "revival outstanding"
  let changed ← act s 1 .disconnect
  ensure (commit changed l complete host 500).isNone "disconnect invalidates cue"
  let tail : Tail := ⟨480,800,960,2880,.fit 1440,[1,2]⟩
  let cues : List PlayedCue := [⟨1,960,some 1000,some 960⟩,⟨2,2000,some 2400,some 2360⟩]
  let done : List Finished := s.clients.map fun pc => ⟨pc,b.id,complete.answers s,2400,cues⟩
  let releaseAt := release s l complete host 500 tail
  ensure (releaseAt 2399 done).isNone "reaction display unfinished"
  ensure (releaseAt 2400 (done.drop 1)).isNone "missing screen acknowledgment"
  ensure (releaseAt 2400 (done.map fun f => {f with answers := []})).isNone "different decisions"
  let missing := done.map fun f => {f with played := cues.map fun c => {c with sound := none}}
  ensure (releaseAt 9000 missing).isNone "a pending sound still blocks after the deadline"
  ensure (releaseAt 9000 (done.map fun f => {f with played := cues.drop 1})).isNone "missing cue"
  let next ← expect (releaseAt 2400 done) "synchronized release"
  ensure (commit s next complete host 500).isNone "no double commit"
  let entry ← expect next.history.head? "accepted receipt"
  let cursor ← expect (consume b.id l.serial host entry) "deliver receipt"
  ensure (consume b.id cursor host entry).isNone "ignore duplicate receipt"
  IO.println s!"{repr p}  |  {labels h}  |  {repr i}  |  agreed at {tail.releaseAt} ms after close"
  return next

end Walkthrough

open Walkthrough

def main : IO Unit := do
  let s ← makeLobby
  IO.println s!"{s.rules.title}  |  {s.clients.length} PCs  |  {s.seats.length} named controllers"
  for (pc,rtt) in (hud s .idle ping).latency do
    IO.println s!"PC {pc}    {(rtt.map (fun n => s!"{n} ms")).getD "pending"}"
  ensure (labels (hud s (.turn 1) ping) == ["Bryn","Cole"]) "active character control"
  let l ← exercise s {} (.attack 1 .a) (.hero 1) (.strike .a)
  let l ← exercise s l (.defense [0,1,2] [0,1,2]) .party .parry
  let l ← exercise s l (.defense [0,1,2] [2]) .party .jump
  let l ← exercise s l (.defense [1] [1]) (.hero 1) .dodge
  let individual ← act s host (.setDefense .individual)
  let split := mkBatch individual l.serial (.defense [0,1] [0,1])
  let first := report split p1 (.hero 0) .jump
  let second := report split p2 (.hero 1) .parry
  ensure (commit individual l {split with events := [first]} host 500).isNone "other player pending"
  ensure (commit individual l {split with events := [first,second]} host 500).isSome "both owners ready"
  let track := showBeat (showBeat (showBeat {} 1 90 100) 2 220 200) 3 250 300
  ensure (track.live == [1] && track.replay == [2,3]) "keep late reactions ordered"
  IO.println "Lobby and timing checks passed."

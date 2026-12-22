import Coop.Transitions

open Coop.Transitions

-- Read only the local dual-game driver's changing observations. No paths,
-- commands, save data or IDs are imported from the log into the game.
structure Head where
  serial : Nat := 1
  key : String := ""
  host : Option Phase := none
  guest : Option Phase := none
  previous : Option String := none

def Head.complete (h : Head) : Bool :=
  h.host == some .verified && h.guest == some .verified

def observeHead (h : Head) (host : Bool) (serial : Nat) (key phase : String) : Except String Head := do
  -- One observer may have moved to the next event while the other
  -- republishes its last verified ticket with a new world or battle frame.
  -- This is a stutter only until that observer sends its next preparation.
  if serial + 1 == h.serial && h.previous == some key && phase == "v" &&
      (if host then h.host else h.guest).isNone then return h
  let h : Head ← if serial == h.serial + 1 && h.complete then
    pure { serial, previous := some h.key } else pure h
  unless h.serial == serial && (h.key == "" || h.key == key) do
    throw s!"Unexpected serial or key at {serial} {key}"
  let own := if host then h.host else h.guest
  let other := if host then h.guest else h.host
  let some next := [Phase.prepared,.committed,.applied,.verified].find? (fun p => code p == phase)
    | throw s!"Stopped or unknown phase {phase}"
  unless own == some next || (own.isNone && next == .prepared) do
    let some a := own | throw "Missing preparation"
    let some b := other | throw "Peer has not prepared"
    let cmd := issue host true ⟨serial,key,a⟩ ⟨serial,key,b⟩
    unless (consume host a cmd).1 == next do
      throw s!"Unauthorized change at {serial} {key} to {phase}"
  return if host then { h with host := some next, key } else { h with guest := some next, key }

private def exampleTrace (steps : List (Bool × String)) : Bool :=
  match steps.foldlM (fun h (host,p) => observeHead h host 1 "map.Test@1.arrive" p) ({} : Head) with
  | .ok h => h.complete
  | .error _ => false

#guard exampleTrace [(false,"p"),(true,"p"),(true,"c"),(false,"d"),(true,"v"),(false,"v")]
#guard !exampleTrace [(true,"p"),(false,"p"),(false,"d"),(true,"c"),(true,"v"),(false,"v")]
#guard !exampleTrace [(true,"p"),(false,"p"),(true,"c"),(false,"d"),(true,"v")]

private def overlap : Head :=
  { serial := 3, previous := some "tower", key := "battle", host := some .prepared }
#guard (observeHead overlap false 2 "tower" "v").toOption.any (fun h =>
  h.serial == 3 && h.guest.isNone && h.host == some .prepared && !h.complete)
#guard (observeHead overlap true 2 "tower" "v").toOption.isNone
#guard (observeHead overlap false 2 "other" "v").toOption.isNone
#guard (observeHead overlap false 2 "tower" "d").toOption.isNone
#guard (observeHead overlap false 1 "tower" "v").toOption.isNone
#guard (observeHead {overlap with guest := some .prepared} false 2 "tower" "v").toOption.isNone

-- Stronger completion criterion for the isolated first-trial fixture.
-- A verified prefix can still end in a stuck dialogue or mismatched world.
private def tower := "Level_Side_CleasTower@1"

private def victoryRoute (turn : String) : List String :=
  [s!"map.{tower}.arrive",s!"tower.{tower}.1.0.25",s!"battle.{tower}.1",
    s!"verdict.{tower}.1.{turn}.1",s!"rewards.{tower}.1",s!"result.{tower}.1.1",
    s!"towerexit.{tower}.1.0.25.1"]

private def positive (s : String) : Bool :=
  s.toNat?.any fun n => n > 0 && toString n == s

private def slot (s : String) : Bool := positive s && s.toNat?.any (· ≤ 32)

private def decisions (lastTurn : Nat) (keys : List String) : Bool := Id.run do
  let mut prior := 0
  for key in keys do
    let kind :: world :: "1" :: turn :: body := key.splitOn "." | return false
    let some n := turn.toNat? | return false
    if world != tower || !positive turn || n < prior || n > lastTurn then return false
    prior := n
    match kind, body with
    | "pick", actor :: action :: skill :: targets =>
      if !positive actor || !action.toNat?.any (· ≤ 255) || skill == "None" || skill.isEmpty ||
          targets.isEmpty || targets.length > 32 || !targets.all positive then return false
    | "forced", [actor,team,target] =>
      if !slot actor || !["p","e"].contains team || !slot target then return false
    | "forced", actor :: "skill" :: label :: allow :: targets =>
      if !slot actor || label.isEmpty || label.length > 160 || label == "None" ||
          !["0","1"].contains allow || targets.length > 32 || !targets.all slot then return false
    | "grade", [h,g,seat,ordinal,result] =>
      if !positive h || !positive g || !["1","2","3"].contains seat || !positive ordinal ||
          !ordinal.toNat?.any (· ≤ 128) || !["p","s","f","m"].contains (result.take 1) ||
          !(result.drop 1).toNat?.any (· ≤ 255) then return false
    | _, _ => return false
  return true

private def returned (keys : List String) (host guest : List String) : Bool :=
  match host with
  | [world,"W",_,"last","turn",turn,"hits",count] =>
    let route := victoryRoute turn
    world == tower && host == guest && turn.toNat?.isSome && count.toNat?.isSome &&
      keys.length ≥ 7 && keys.take 3 == route.take 3 && keys.drop (keys.length-4) == route.drop 3 &&
      decisions (turn.toNat?.getD 0) ((keys.drop 3).take (keys.length-7))
  | _ => false

private def exampleWorld := [tower,"W","Hero","last","turn","8","hits","14"]
#guard returned (victoryRoute "8") exampleWorld exampleWorld
#guard !returned ((victoryRoute "8").take 6) exampleWorld exampleWorld
#guard !returned (victoryRoute "8") exampleWorld [tower,"M","conflict"]
#guard !returned (victoryRoute "7") exampleWorld exampleWorld
private def inserted (k : String) :=
  (victoryRoute "8").take 3 ++ [k] ++ (victoryRoute "8").drop 3
#guard returned (inserted s!"pick.{tower}.1.4.2.5.Recovery.1") exampleWorld exampleWorld
#guard returned (inserted s!"forced.{tower}.1.4.2.e.1") exampleWorld exampleWorld
#guard returned (inserted s!"forced.{tower}.1.4.2.skill.Recovery_C.1.1") exampleWorld exampleWorld
#guard !returned (inserted s!"forced.{tower}.1.4.2.p.0") exampleWorld exampleWorld
#guard !returned (inserted s!"forced.{tower}.1.4.2.skill.Recovery_C.2") exampleWorld exampleWorld
#guard returned (inserted s!"grade.{tower}.1.4.11.12.2.1.p0") exampleWorld exampleWorld
#guard !returned (inserted s!"grade.{tower}.1.9.11.12.2.1.p0") exampleWorld exampleWorld
#guard !returned (inserted s!"grade.{tower}.1.4.11.12.2.1.p256") exampleWorld exampleWorld
#guard !returned (inserted s!"result.{tower}.1.1") exampleWorld exampleWorld

def main (args : List String) : IO Unit := do
  let path :: flags := args | throw (IO.userError "Supply a private DualRuns session log")
  unless flags == [] || flags == ["--tower-victory"] do throw (IO.userError "Unknown option")
  let mut head : Head := {}
  let mut keys := []
  let mut host := []
  let mut guest := []
  for line in (← IO.FS.readFile path).splitOn "\n" do
    let words := (line.replace "\r" "").splitOn " "
    if !flags.isEmpty && (words.contains "conflict" || words.contains "scriptError") then
      throw (IO.userError "Campaign conflict during trial")
    let _ :: who :: fields := words | continue
    if who != "Host" && who != "Guest" then continue
    let "script" :: rest := fields.dropWhile (· != "script") | do
      if head.complete && head.key == s!"towerexit.{tower}.1.0.25.1" then
        if who == "Host" then host := fields else guest := fields
      continue
    let [n,p,k] := rest | throw (IO.userError "Truncated script observation")
    let some serial := n.toNat? | throw (IO.userError "Bad serial")
    match observeHead head (who == "Host") serial k p with
    | .error msg => throw (IO.userError msg)
    | .ok next =>
      if next.complete && (!head.complete || head.serial != serial) then
        keys := k :: keys
        IO.println s!"Confirmed {serial} {k}"
      head := next
  unless head.complete do throw (IO.userError s!"Incomplete event {head.serial} {head.key}")
  if !flags.isEmpty then
    unless returned keys.reverse host guest do
      throw (IO.userError "Missing first trial victory or matching return to exploration")
    IO.println "Both bridges returned to exploration after the first trial."
  IO.println s!"Consecutive events verified by both bridges {head.serial}"

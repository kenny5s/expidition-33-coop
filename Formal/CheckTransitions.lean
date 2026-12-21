import Coop.Transitions

open Coop.Transitions

-- Read only the local dual-game driver's changing observations. No paths,
-- commands, save data or IDs are imported from the log into the game.
structure Head where
  serial : Nat := 1
  key : String := ""
  host : Option Phase := none
  guest : Option Phase := none

def Head.complete (h : Head) : Bool :=
  h.host == some .verified && h.guest == some .verified

def observeHead (h : Head) (host : Bool) (serial : Nat) (key phase : String) : Except String Head := do
  let h : Head ← if serial == h.serial + 1 && h.complete then pure { serial } else pure h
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

def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "Supply a private DualRuns session log")
  let mut head : Head := {}
  for line in (← IO.FS.readFile path).splitOn "\n" do
    let _ :: who :: fields := (line.replace "\r" "").splitOn " " | continue
    if who != "Host" && who != "Guest" then continue
    let "script" :: rest := fields.dropWhile (· != "script") | continue
    let [n,p,k] := rest | throw (IO.userError "Truncated script observation")
    let some serial := n.toNat? | throw (IO.userError "Bad serial")
    match observeHead head (who == "Host") serial k p with
    | .error msg => throw (IO.userError msg)
    | .ok next =>
      if next.complete && (!head.complete || head.serial != serial) then
        IO.println s!"Confirmed {serial} {k}"
      head := next
  unless head.complete do throw (IO.userError s!"Incomplete event {head.serial} {head.key}")
  IO.println s!"Consecutive events verified by both bridges {head.serial}"

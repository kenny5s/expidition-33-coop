import Coop.Transitions
import Coop.Combat.TraceHit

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

-- The dual inventory fixture selects the second item on the host, then
-- returns to the overview. A matching page alone cannot count as a pass.
private def menuKey (detail : String) := s!"menu.{tower}.{detail}"

private def inventoryReturned (keys host guest : List String) : Bool := Id.run do
  let [arrival,opened,panel,one,two,back] := keys | return false
  if arrival != s!"map.{tower}.arrive" || opened != menuKey "open" || panel != menuKey "items" ||
      host != [tower,"V","inventory.1"] || guest != host then return false
  let ["menu",w,"row","1","1",n,f,"1",first] := one.splitOn "." | return false
  let ["menu",v,"row","2","2",m,g,"1",second] := two.splitOn "." | return false
  return w == tower && v == w && n == m && positive n && n.toNat?.any (· ≥ 2) &&
    f == g && f.length == 16 && f.toList.all (fun c => c.isDigit || ('A' ≤ c && c ≤ 'F')) &&
    !first.isEmpty && !second.isEmpty && first != second &&
    back == menuKey s!"back.row.2.2.{n}.{f}.1.{second}"

private def sampleInventory := [s!"map.{tower}.arrive",menuKey "open",menuKey "items",
  menuKey "row.1.1.3.0123456789ABCDEF.1.A",menuKey "row.2.2.3.0123456789ABCDEF.1.B",
  menuKey "back.row.2.2.3.0123456789ABCDEF.1.B"]
private def overview := [tower,"V","inventory.1"]
#guard inventoryReturned sampleInventory overview overview
#guard !inventoryReturned (sampleInventory.take 5) overview overview
#guard !inventoryReturned sampleInventory overview [tower,"V","inventory.1.items"]
#guard !inventoryReturned (sampleInventory.set 3 (menuKey "row.1.1.3.0123456789ABCDE0.1.A")) overview overview
#guard !inventoryReturned (sampleInventory.set 4 (menuKey "row.2.2.3.0123456789ABCDEF.0.B")) overview overview
#guard !inventoryReturned (sampleInventory.set 5 (menuKey "back.row.1.1.3.0123456789ABCDEF.1.A")) overview overview

-- Follow Up on the reviewed build has one actual effect on track zero.
-- The sampling code runs in the private driver, never in the player package.
private def effectTrace (lines : List String) : Option String := do
  let mut events := []
  for line in lines do
    let row := (line.replace "\r" "").splitOn " "
    match row with
    | ["add","4",t] => events := ("add",t) :: events
    | ["queue","4",t,"from","1"] => events := ("queue",t) :: events
    | ["pending","4",t,"map","tick",tick] =>
      guard (positive tick)
      events := ("pending",t) :: events
    | ["effect",t] => events := ("effect",t) :: events
    | ["dispatch","4",t] => events := ("dispatch",t) :: events
    | "FAIL" :: _ | "probe" :: _ | "effect" :: _ | "pending" :: _ | _ :: "4" :: _ => none
    | _ => pure ()
  let [("add",a),("queue",q),("pending",p),("effect",e),("dispatch",d)] := events.reverse | none
  let ["1",fraction] := a.splitOn "." | none
  guard (!fraction.isEmpty && fraction.toList.all Char.isDigit && a == q && a == p && a == e && a == d)
  return a

private def fixture := ["add 4 1.016", "queue 4 1.016 from 1","pending 4 1.016 map tick 42",
  "effect 1.016", "dispatch 4 1.016"]
#guard effectTrace fixture == some "1.016"
#guard (effectTrace (fixture.eraseIdx 2)).isNone
#guard (effectTrace (fixture ++ ["effect 1.016"])).isNone
#guard (effectTrace (fixture.set 3 "effect 1.017")).isNone
#guard (effectTrace (fixture.set 2 "effect 1.016")).isNone
#guard (effectTrace (fixture.set 2 "pending 4 1.016 queue tick 42")).isNone

-- The private checkpoint has two observed Follow Up paths. A normal
-- hit produces reason 1 alone. A critical is followed by reason 6,
-- with a second independent shared roll. This is fixture-specific.
private def history (observed : List (Nat × Bool)) : Option String :=
  match observed with
  | [(1,false)] => some "010"
  | [(1,true),(6,false)] => some "011060"
  | [(1,true),(6,true)] => some "011061"
  | _ => none

#guard history [(1,false)] == some "010"
#guard history [(1,true),(6,true)] == some "011061"
#guard history [(1,true),(6,false)] == some "011060"
#guard (history [(1,true)]).isNone
#guard (history [(1,false),(6,true)]).isNone
#guard (history [(6,false),(1,true)]).isNone

open Coop.Combat.Live in
private def firstTurn (folder : System.FilePath) (hits : String) :
    IO (List Contact × List String) := do
  let files := (← folder.readDir).toList.filter fun f => f.fileName.endsWith ".e33trace"
  let [file] := files | throw (IO.userError "Expected exactly one private combat recording")
  let text := (← IO.FS.readFile file.path).replace "\r" ""
  let "E33TRACE 2 23765773" :: rows := text.splitOn "\n" | throw (IO.userError "Unexpected build")
  -- These runs stop at turn two. Check the completed attack prefix
  -- without claiming to have observed the rest of the battle.
  let mut audit : Audit := {}
  let mut links : Links := {}
  let mut events := []
  for line in rows do
    let fields := line.splitOn " "
    if ["scope","hook","ready",""].contains (fields.headD "") then continue
    let r ← IO.ofExcept (parseRow fields)
    links ← IO.ofExcept (links.observe audit r)
    audit ← IO.ofExcept (observe audit r.toRow)
    if ["sequence.start","notify","sequence.effect","sequence.end","turn.manager"].contains r.tag then
      events := r.tag :: events
  let contacts := links.contacts.toList
  let some code := history (contacts.map fun c => (c.reason,c.critical))
    | throw (IO.userError "Unexpected Follow Up critical path")
  let sequence := ["turn.manager","sequence.start","notify","sequence.effect"] ++
    (if contacts.length == 2 then ["notify"] else []) ++ ["sequence.end","turn.manager"]
  unless events.reverse == sequence && hits == toString contacts.length &&
      audit.pending.isEmpty && links.pending.isEmpty && links.locked.isEmpty &&
      links.verified == contacts.length do throw (IO.userError "Incomplete Follow Up damage trace")
  let state := (← IO.FS.readFile (folder / "state.txt")).trim.splitOn " "
  let _ :: w :: "B" :: "2" :: actor :: summary :: actors := state
    | throw (IO.userError "Missing second turn snapshot")
  unless w == tower && actor == "choose:BP_Verso_Battle2_C.2.Verso:-:0" &&
      (summary.splitOn "#").length == 2 &&
      ((summary.splitOn "#")[1]?).any (·.startsWith (code ++ ":t1:")) && actors.length == 8 do
    throw (IO.userError "Snapshot disagrees with shared rolls")
  return (contacts,actors.dropLast)

private def checkEffects (path : String) (keys : List String) (hostHits guestHits : String) : IO Unit := do
  let [_,_,_,pick,grade] := keys | throw (IO.userError "Expected pick and grade")
  unless path.endsWith ".log" && keys.take 3 == (victoryRoute "2").take 3 &&
      pick == s!"pick.{tower}.1.1.7.5.FollowUp.3" && grade.startsWith "grade." &&
      decisions 1 [pick,grade] do throw (IO.userError "Different trial or skill")
  let base := path.take (path.length - 4)
  let trace : String → IO String := fun (side : String) => do
    let lines ← IO.FS.readFile (base ++ "/" ++ side ++ "-mail/attack.txt")
    let some key := effectTrace (lines.splitOn "\n")
      | throw (IO.userError s!"Missing or out-of-order effect on {side}")
    return key
  let host ← trace "host"
  let guest ← trace "join"
  unless host == guest do throw (IO.userError "Different effect times")
  let left ← firstTurn (base ++ "/host-mail") hostHits
  let right ← firstTurn (base ++ "/join-mail") guestHits
  unless left == right do throw (IO.userError "Different shared contacts or second turn stats")
  IO.println s!"Both traces confirm {hostHits} shared damage notification(s) and equal turn two actor stats."
  IO.println s!"Both observers found effect 4 pending at {host} and dispatched it once."

def main (args : List String) : IO Unit := do
  let path :: flags := args | throw (IO.userError "Supply a private DualRuns session log")
  let inventory := flags == ["--inventory"]
  let effect := flags == ["--effect"]
  unless flags == [] || flags == ["--tower-victory"] || inventory || effect do throw (IO.userError "Unknown option")
  let mut head : Head := {}
  let mut keys := []
  let mut host := []
  let mut guest := []
  let mut observedHost := ""
  let mut observedGuest := ""
  let mut matched := false
  let mut live := false
  for line in (← IO.FS.readFile path).splitOn "\n" do
    let words := (line.replace "\r" "").splitOn " "
    if !flags.isEmpty && (words.contains "conflict" || words.contains "scriptError") then
      throw (IO.userError "Campaign conflict during trial")
    if effect && (words.drop 1).take 7 == ["Matched","choice",tower,"encounter","1","turn","2"] then
      matched := !observedHost.isEmpty && observedHost == observedGuest
    if effect && matched && words[1]? == some "campaignhost" then
      live := (words.drop 2).take 4 == ["live","/","campaignjoin","live"]
    let _ :: who :: fields := words | continue
    if who != "Host" && who != "Guest" then continue
    if effect && fields[2]? == some "BP_Battle_SkillScript_Verso_Followup_C" &&
        (fields[3]? != some "0" || fields[9]? != some "0") then
      let graded := head.serial == 5 &&
        (if who == "Host" then head.host else head.guest) == some .verified
      let count := fields[9]?.getD ""
      let prior := if who == "Host" then observedHost else observedGuest
      unless graded && fields[3]? == some "1" && ["1","2"].contains count &&
          (prior.isEmpty || prior == count) &&
          fields[5]? == some "a" && fields[6]? == some ((head.key.splitOn ".").getLast?.getD "") do
        throw (IO.userError "Early or mismatched Follow Up effect")
      if who == "Host" then observedHost := count else observedGuest := count
    let "script" :: rest := fields.dropWhile (· != "script") | do
      if head.complete && (head.key == s!"towerexit.{tower}.1.0.25.1" ||
          (inventory && head.key.startsWith (menuKey "back.row."))) then
        if who == "Host" then host := fields else guest := fields
      continue
    let [n,p,k] := rest | throw (IO.userError "Truncated script observation")
    if inventory && p != "v" && (k.startsWith (menuKey "row.") || k.startsWith (menuKey "back.row.")) then
      let detail := k.drop (menuKey "").length
      let row := if detail.startsWith "back." then detail.drop 5 else detail
      unless fields.take 3 == [tower,"V","inventory.1." ++ row] do
        throw (IO.userError "Prepared inventory key disagrees with actual highlight")
    let some serial := n.toNat? | throw (IO.userError "Bad serial")
    match observeHead head (who == "Host") serial k p with
    | .error msg => throw (IO.userError msg)
    | .ok next =>
      if next.complete && (!head.complete || head.serial != serial) then
        keys := k :: keys
        IO.println s!"Confirmed {serial} {k}"
      head := next
  unless head.complete do throw (IO.userError s!"Incomplete event {head.serial} {head.key}")
  if inventory then
    unless inventoryReturned keys.reverse host guest do
      throw (IO.userError "Missing matching menu highlights or return to overview")
    IO.println "Both bridges verified both enabled highlights and returned to the overview."
  else if effect then
    unless matched && live do throw (IO.userError "Missing approved hits or live second turn")
    checkEffects path keys.reverse observedHost observedGuest
  else if !flags.isEmpty then
    unless returned keys.reverse host guest do
      throw (IO.userError "Missing first trial victory or matching return to exploration")
    IO.println "Both bridges returned to exploration after the first trial."
  IO.println s!"Consecutive events verified by both bridges {head.serial}"

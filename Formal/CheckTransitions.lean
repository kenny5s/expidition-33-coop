import Coop.Transitions
import Coop.Combat.TraceHit
import Coop.JumpWindow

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
    | "jump", [h,g,seat,beat,actors] =>
      if !positive beat || !beat.toNat?.any (· ≤ 64) then return false
      let selected := actors.splitOn "-"
      let ids := selected.filterMap String.toNat?
      if !positive h || !positive g || !["1","2","3"].contains seat || selected.length > 3 ||
          !selected.all slot || !(ids.Pairwise (· < ·)) then return false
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

private def nextTower := "Level_Side_CleasTower@2"
private def reloadTravel := s!"travel.{tower}.Level_Side_CleasTower.Level.SpawnPoint.Generic.Dynamic"

-- A new arrival needs both a completed first trial and two independent
-- observations of the new exploration world after the command cleared.
private def reloaded (keys h g h₂ g₂ : List String) : Bool :=
  keys.getLast? == some s!"map.{nextTower}.arrive" && keys.dropLast.getLast? == some reloadTravel &&
    returned keys.dropLast.dropLast h g &&
    h₂.length == 3 && h₂ == g₂ && h₂.take 2 == [nextTower, "W"]

private def exampleWorld := [tower,"W","Hero","last","turn","8","hits","14"]
private def nextWorld := [nextTower,"W","Hero"]
private def reloadRoute := victoryRoute "8" ++ [reloadTravel,s!"map.{nextTower}.arrive"]
#guard reloaded reloadRoute exampleWorld exampleWorld nextWorld nextWorld
#guard !reloaded reloadRoute exampleWorld exampleWorld nextWorld []
#guard !reloaded reloadRoute exampleWorld exampleWorld exampleWorld exampleWorld
#guard !reloaded (reloadRoute.drop 1) exampleWorld exampleWorld nextWorld nextWorld
#guard !reloaded reloadRoute exampleWorld [] nextWorld nextWorld
#guard !reloaded (victoryRoute "8") exampleWorld exampleWorld nextWorld nextWorld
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
#guard !returned (inserted s!"jump.{tower}.1.4.11.12.2.0.2-3") exampleWorld exampleWorld
#guard !returned (inserted s!"jump.{tower}.1.4.11.12.2.65.2-3") exampleWorld exampleWorld
#guard returned (inserted s!"jump.{tower}.1.4.11.12.2.1.2-3") exampleWorld exampleWorld
#guard !returned (inserted s!"jump.{tower}.1.4.11.12.2.2.3-3") exampleWorld exampleWorld
#guard !returned (inserted s!"jump.{tower}.1.4.11.12.0.1.2") exampleWorld exampleWorld
#guard !returned (inserted s!"jump.{tower}.1.4.11.12.1.1.1-2-3-4") exampleWorld exampleWorld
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

-- Private Team overview. P1 cycles Verso from Follow slot to P1 then
-- P2, and hands Party to P2. A role request carries its full predecessor.
private def roleEdits := [menuKey "roles.1.0000001.5", menuKey "roles.2.0000101.5",
  menuKey "roles.3.0000201.7"]

private def rolesReturned (keys host guest : List String) : Bool :=
  (keys.drop 2).take 3 == roleEdits &&
    inventoryReturned (keys.take 2 ++ keys.drop 5) host guest

private def sampleRoles := sampleInventory.take 2 ++ roleEdits ++ sampleInventory.drop 2
#guard rolesReturned sampleRoles overview overview
#guard !rolesReturned sampleInventory overview overview
#guard !rolesReturned (sampleRoles.set 3 (menuKey "roles.2.0000001.5")) overview overview
#guard !rolesReturned (sampleRoles.set 4 (menuKey "roles.3.0000201.6")) overview overview

private def checkRoles (path : String) (rows : List String) (availableOnly : Bool) : IO Unit := do
  unless path.endsWith ".log" && rows.contains "PASS Automatic guest download matched both private host files." do
    throw (IO.userError "Missing verified guest save")
  let base := path.take (path.length - 4)
  for role in ["host","join"] do
    let text ← IO.FS.readFile (base ++ "/" ++ role ++ "-mail/inventory.txt")
    let mut remaining := (text.replace "\r" "").splitOn "\n"
    let restricted := remaining.any (·.startsWith "roles 0 0000001 Roles 0    Gustave    Unavailable ")
    if availableOnly && !restricted then throw (IO.userError s!"Missing unavailable hero on {role}")
    let extra := if role == "host" && restricted then
      ["host tried unavailable Gustave","host unavailable edit refused"] else []
    for label in extra ++ ["roles 1 0000101 Roles 1    Verso    P1 ", "roles 2 0000201 Roles 2    Verso    P2 ",
        "roles 3 0000202 Roles 3    Party    P2 ", "PASS inventory "] do
      let _ :: rest := remaining.dropWhile (fun x => !x.startsWith label)
        | throw (IO.userError s!"Missing or out-of-order {role} HUD evidence for {label}")
      remaining := rest
    IO.println s!"Verified both Verso assignments and Party on the {role} overview."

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
private def auditHits (folder : System.FilePath) : IO (Audit × Links × List String) := do
  let files := (← folder.readDir).toList.filter fun f => f.fileName.endsWith ".e33trace"
  let [file] := files | throw (IO.userError "Expected exactly one private combat recording")
  let text := (← IO.FS.readFile file.path).replace "\r" ""
  let "E33TRACE 2 23765773" :: rows := text.splitOn "\n" | throw (IO.userError "Unexpected build")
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
  return (audit,links,events)

open Coop.Combat.Live in
private def firstTurn (folder : System.FilePath) (hits : String) :
    IO (List Contact × List String) := do
  -- These runs stop at turn two. Check the completed attack prefix
  -- without claiming to have observed the rest of the battle.
  let (audit,links,events) ← auditHits folder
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

private def skipOrders (log : List String) : Option (List String) := do
  let mut choice := ""
  let mut orders := []
  for row in log do
    match (row.replace "\r" "").splitOn " " with
    | [_, "Matched", "choice", world, "encounter", "1", "turn", turn, hero] =>
      guard (world == tower && choice.isEmpty && slot turn && turn == toString (orders.length+1))
      choice := turn ++ " " ++ hero
    | ["Test","host","approves","skip",turn,hero] =>
      guard (choice == turn ++ " " ++ hero)
      orders := choice :: orders
      choice := ""
    | _ => pure ()
  guard (choice.isEmpty && !orders.isEmpty)
  return orders.reverse

private def skipEvidence (orders : List String) (log : List String) : Bool := Id.run do
  let mut pending := orders.flatMap fun k => ["ready " ++ k,"skip " ++ k]
  for row in log do
    let text := row.replace "\r" ""
    if text.isEmpty then continue
    if text.startsWith "enemy " then
      if !pending.isEmpty then return false
      continue
    if pending.head? != some text then return false
    pending := pending.drop 1
  return pending.isEmpty

private def exampleSkip := [s!"1 Matched choice {tower} encounter 1 turn 1 Verso","Test host approves skip 1 Verso"]
#guard skipOrders exampleSkip == some ["1 Verso"]
#guard skipOrders (exampleSkip ++ exampleSkip) == none
#guard skipOrders ["Test host approves skip 1 Verso"] == none
#guard skipEvidence ["1 Verso"] ["ready 1 Verso","skip 1 Verso"]
#guard !skipEvidence ["1 Verso"] ["ready 1 Verso","skip 1 Sciel"]
#guard !skipEvidence ["1 Verso"] ["ready 1 Verso","enemy 45","skip 1 Verso"]
#guard !skipEvidence ["1 Verso"] ["ready 1 Verso","skip 1 Verso","skip 1 Verso"]

-- Check both per-game logs as well as the relay. These logs are sampled,
-- so a missing phase makes a trial inconclusive even if the game continued.
private structure Opening where
  turn : String
  action : String
  seat : String
  target : String
  reaction : String
  damage : String
  deriving BEq

private def defenseTrace (rows : List String) (orders : List String) (seat : String)
    (count : Nat) (move : String) : Option (List Opening) := do
  guard (skipEvidence orders rows)
  let mut opened := none
  let mut waiting := none
  let mut history := "-"
  let mut reactions := ""
  let mut confirmed : List Opening := []
  for row in rows do
    let "enemy" :: t :: turn :: action :: targets :: heroes :: target :: cue :: phase :: events :: [] :=
      (row.replace "\r" "").splitOn " " | continue
    guard (positive t)
    if phase == "-" then continue
    let key := (turn,action)
    if phase == "w" then
      -- A guest may retarget the same pending attack before the mutual
      -- echo. Its last proposed target must be the one actually admitted.
      guard ((waiting.isNone || waiting.map Prod.fst == some key) &&
        cue == s!":s{seat}:-" && history == events && targets == target && heroes == target)
      waiting := some (key,target)
      opened := none
      reactions := ""
      continue
    guard (phase == "a" && slot target && targets == target && heroes == target)
    let ["act",enemy,skill,"0"] := action.splitOn ":" | none
    guard (enemy.startsWith "BP_EnemyBattle_" && skill != "-")
    match opened with
    | none =>
      guard (waiting == some (key,target) && cue == s!":s{seat}:-" && events == history)
      waiting := none
      opened := some (key,target)
    | some prior =>
      guard ((key,target) == prior)
      let before := if history == "-" then "-#" else history
      let defended := confirmed.isEmpty && !move.isEmpty
      reactions := (if reactions.isEmpty then "" else reactions ++ ",") ++
        (if defended then move else "h") ++ target
      guard (cue == s!":s{seat}:{reactions}")
      guard (if defended then events == history else [before ++ "010",before ++ "011"].contains events)
      confirmed := ⟨turn,action,seat,target,reactions,events⟩ :: confirmed
      history := events
      if confirmed.length == count then return confirmed.reverse
  none

-- A two-hit Luster opener and one unrelated attack cannot stand in for
-- three successive Luster cameras, even with three matching receipts.
private def fullCombo (n : Nat) (events : List Opening) : Bool := Id.run do
  let a :: b :: tail := events | return false
  let luster := "act:BP_EnemyBattle_Luster_C.0.GO_Luster:Seq.SEQ_"
  let close := luster ++ "EnemyAttack5_CloseSide_Luster_"
  let repeats (x y : Opening) := x.turn == y.turn && x.action == y.action && x.target == y.target &&
    y.reaction == x.reaction ++ ",h" ++ x.target
  if a.turn != toString n || b.turn != a.turn then return false
  if a.action == close ++ "1:0" then
    let [c] := tail | return false
    return b.action == close ++ "2:0" && c.action == close ++ "3:0" && c.turn == a.turn &&
      a.target != b.target && a.target != c.target && b.target != c.target
  if !repeats a b then return false
  if a.action == luster ++ "LusterMeleeCombo:0" then
    let [c] := tail | return false
    return repeats b c
  if a.action != luster ++ "LusterMeleeCombo_Simple:0" then return false
  if tail.isEmpty then return true
  let [c,d] := tail | return false
  return c.turn == toString (n+1) && repeats c d &&
    c.action == "act:BP_EnemyBattle_Ramasseur_C.1.FB_Ramasseur:Seq.SEQ_RamasseurCombo_Simple:0"

private def validateImpact (log : List String) (events : List Opening) (trial : String := "1/25") : Bool := Id.run do
  let mut h := ""
  let mut g := ""
  let mut proposal := ""
  let mut left := events
  let mut receipts : List (String × String) := []
  let mut confirmed := []
  let mut stage := 0
  let mut live := false
  for row in log do
    let line := (row.replace "\r" "").splitOn " "
    if line[1]? == some "campaignhost" then
      live := (line.drop 2).take 4 == ["live","/","campaignjoin","live"]
    if (line.drop 1).take 2 == ["Verified","hit"] then
      let [_,_,_,serial,"in",world,"encounter","1,","reciprocal","releases",pair] := line | return false
      if world != tower then return false
      confirmed := (serial,pair) :: confirmed
    if !line.contains "receipt" then continue
    let _ :: who :: turn :: enemy :: skill :: effect :: seat :: phase :: reaction :: _ ::
        "hits" :: hitCount :: "trial" :: selection :: "receipt" :: seq :: decision :: ticket :: rest := line
      | return false
    if selection != trial then return false
    let [own,peer] := ticket.splitOn "/" | return false
    if !positive own then return false
    if decision == "r" then
      let pair := if who == "Host" then ticket else peer ++ "/" ++ own
      -- A persisted release can outlive a camera or a target. Ignore
      -- repeats of that exact ticket without counting another release.
      if receipts.head? == some (seq,pair) then continue
      if stage == 3 && who == "Host" && ticket == h ++ "/" ++ g &&
          seq == toString (receipts.length+1) then continue
    let event :: remaining := left | return false
    if seq != toString (receipts.length+1) || hitCount != seq || turn != event.turn ||
        s!"act:{enemy}:{skill}:{effect}" != event.action || seat != "s" ++ event.seat ||
        phase != "a" || reaction != event.reaction then return false
    let evidence := rest.head?.getD ""
    match who,decision with
    | side,"p" =>
      if stage != 0 || peer != "0" || (!proposal.isEmpty && proposal != evidence) then return false
      let fields := evidence.splitOn ","
      if fields.length != 12 || fields[0]? != some seq || fields[2]? != some event.target then return false
      proposal := evidence
      if side == "Host" && h.isEmpty then h := own
      else if side == "Guest" && g.isEmpty then g := own
      else return false
      if !h.isEmpty && !g.isEmpty then stage := 1
    | "Guest","a" =>
      if stage != 1 || own != g || peer != h || evidence != proposal then return false
      stage := 2
    | "Host","r" =>
      if stage != 2 || own != h || peer != g then return false
      stage := 3
    | "Guest","r" =>
      if stage != 3 || own != g || peer != h then return false
      receipts := (seq,h ++ "/" ++ g) :: receipts
      left := remaining
      stage := 0
      proposal := ""
      h := ""
      g := ""
    | _,_ => return false
  return left.isEmpty && !events.isEmpty && confirmed == receipts && live

private def exampleImpact := Opening.mk "2" "act:BP_EnemyBattle_A:Seq.X:0" "1" "5" "h5" "-#010"
private def impactFixture (guestRelease : String) : List String :=
  let line := " 2 BP_EnemyBattle_A Seq.X 0 s1 a h5 xaaaa hits 1 trial 1/25 receipt 1 "
  let data := " 1,3,5,0,7,9,2.0,1.0,0,0,0,0.0.0.0.0"
  ["t Host" ++ line ++ "p 41/0" ++ data, "t Guest" ++ line ++ "p 12/0" ++ data,
   "t Guest" ++ line ++ "a 12/41" ++ data, "t Host" ++ line ++ "r 41/12",
   s!"t Verified hit 1 in {tower} encounter 1, reciprocal releases 41/12",
   "t Guest" ++ line ++ "r " ++ guestRelease,
   "t campaignhost live / campaignjoin live"]

#guard validateImpact (impactFixture "12/41") [exampleImpact]
#guard !validateImpact (impactFixture "12/40") [exampleImpact]
#guard !validateImpact (impactFixture "12/41") [{ exampleImpact with seat := "2" }]
#guard !validateImpact (impactFixture "12/41") [exampleImpact,exampleImpact]
#guard !validateImpact ((impactFixture "12/41").drop 1) [exampleImpact]

private def firstMove (a b : Opening) : Option Nat := do
  guard (a.turn == b.turn && a.damage == "-" && b.damage.startsWith "-#")
  let luster := "act:BP_EnemyBattle_Luster_C.0.GO_Luster:Seq.SEQ_"
  let close := luster ++ "EnemyAttack5_CloseSide_Luster_"
  if a.action == close ++ "1:0" then
    guard (b.action == close ++ "2:0" && a.target != b.target)
    return 1420
  guard ([luster ++ "LusterMeleeCombo:0",luster ++ "LusterMeleeCombo_Simple:0"].contains a.action &&
    b.action == a.action && b.target == a.target && b.reaction == a.reaction ++ ",h" ++ a.target)
  return 2033

private def validPress (line : String) (a : Opening) (due : Nat) : Bool := Id.run do
  let [code,seat,target,ms] := line.trim.splitOn " " | return false
  let [integer,frac] := ms.splitOn "." | return false
  let some t := (integer ++ frac).toNat? | return false
  return code ++ target == a.reaction && seat == a.seat && target == a.target &&
    frac.length == 3 && t < due*1000 && (due-115)*1000 ≤ t

private def checkDefense (combo : Bool) (move path : String) (keys : List String) (rows : List String) : IO Unit := do
  unless path.endsWith ".log" && keys == (victoryRoute "1").take 3 &&
      rows.contains "PASS Automatic guest download matched both private host files." do
    throw (IO.userError "Missing first trial or host checkpoint")
  let seat := if rows.contains "PASS P2 defends all." then "2" else "1"
  unless (seat == "1") == rows.contains "PASS All three slots assigned to P1." do
    throw (IO.userError "Missing or conflicting defender assignment")
  let count := (rows.filter fun row => ((row.splitOn " ").drop 1).take 2 == ["Verified","hit"]).length
  unless (if combo then [2,3,4].contains count else count == 1) do
    throw (IO.userError "Incomplete enemy sequence")
  let some orders := skipOrders rows | throw (IO.userError "Missing or reordered skip approval")
  let base := path.take (path.length - 4)
  let read := fun (side : String) => do
    let text ← IO.FS.readFile (base ++ "/" ++ side ++ "-mail/defense.txt")
    let some event := defenseTrace (text.splitOn "\n") orders seat (count + (if move.isEmpty then 0 else 1)) move
      | throw (IO.userError s!"Incomplete skip or enemy observations on {side}")
    return event
  let host ← read "host"
  let guest ← read "join"
  unless host.head?.any (fun x => x.turn == toString (orders.length+1)) &&
      (!combo || fullCombo (orders.length+1) host) do
    throw (IO.userError "Incomplete or unexpected move sequence")
  let mut contacts := host
  if !move.isEmpty then
    let [a,b] := host | throw (IO.userError "Missing defense and follow-up contact")
    let some due := firstMove a b | throw (IO.userError "Unexpected defense sequence")
    let input := fun side => System.FilePath.mk (base ++ "/" ++ side ++ "-mail/defense-input.txt")
    let (owner,viewer) := if seat == "1" then ("host","join") else ("join","host")
    let press ← IO.FS.readFile (input owner)
    if (← (input viewer).pathExists) || !validPress press a due then
      throw (IO.userError "Expected one owner-only timed press")
    contacts := [b]
    IO.println s!"Verified timed input on {owner} for {a.reaction} before contact on {b.target}."
  unless host == guest && validateImpact rows contacts do
    throw (IO.userError "Different openings or incomplete reciprocal hit evidence")
  IO.println s!"Both games skipped {orders.length} agreed choices, P{seat} assigned, reciprocal releases for {contacts.length} enemy hit(s)."

-- A synthetic first-choice native jump window, with the counter vetoed.
-- A nested attempt is optional. A missing or reordered veto is not.
private def jumpFixture (nested auto : Bool) : List String :=
  ["begin","held at sound"] ++
    (if nested then ["request nested","nested held"] else []) ++
    (if (Coop.JumpWindow.beginEvents auto).contains .attempt then ["nested held"] else []) ++
    ["confirmed opening","manual held","awaiting expiry","PASS expired without counter"]

private def checkJump (path : String) (keys rows : List String) (pair : Bool) : IO Unit := do
  unless path.endsWith ".log" && keys == (victoryRoute "1").take 3 &&
      rows.contains "PASS Automatic guest download matched both private host files." &&
      rows.any (fun s => ((s.splitOn " ").drop 1).take 7 ==
        ["Matched","choice",tower,"encounter","1","turn","1"]) do
    throw (IO.userError "Missing host checkpoint or shared first choice")
  let base := path.take (path.length - 4)
  for role in ["host","join"] do
    let text ← IO.FS.readFile (base ++ "/" ++ role ++ "-mail/jump.txt")
    let events := (text.replace "\r" "").trim.splitOn "\n"
    let nested := pair && role == "join"
    let auto := decide ((events.filter (· == "nested held")).length > (if nested then 1 else 0))
    unless events == jumpFixture nested auto do
      throw (IO.userError s!"Missing or reordered native jump events on {role}")
    IO.println s!"Verified early veto, manual hold and expiry on {role}. Nested test = {nested}. Additional nested attempt = {auto}."

-- Limit this check to Hexga's completed turn. Never certify a later
-- Cruler jump or the whole trial on the strength of these two receipts.
private def hexgaTrace (rows orders : List String) (seat : String) : Option (List Opening) := do
  let actor := "BP_EnemyBattle_Hexga_C.0.SC_Hexga"
  let action := s!"act:{actor}:Seq.SEQ_Hexga_Skill_2:"
  let turn := toString (orders.length+1)
  -- Prove the prefix through effect three from the local action logs.
  -- Confirm the exit separately on the relay, which samples both worlds.
  let observed := rows.takeWhile (fun l => match l.splitOn " " with
    | "enemy" :: _ :: n :: move :: _ => n == turn && move.startsWith ("act:" ++ actor ++ ":")
    | _ => !l.startsWith "FAIL ")
  guard (skipEvidence orders observed)
  let mut contact := []
  let mut pending : Option String := none
  let mut damage := "-"
  let mut cue := "-"
  let mut step := 0
  for row in observed do
    let ["enemy",_,n,move,a,b,t,response,phase,hits] := row.splitOn " " | continue
    if phase == "-" then continue
    guard (turn == n && move == action ++ toString step && a == t && b == t && slot t)
    if phase == "w" then
      guard (step == 0 && response == s!":s{seat}:-" && hits == "-")
      pending := some t
      continue
    guard (phase == "a" && pending == some t)
    if step == 1 || step == 3 then
      let prior := if step == 1 then "-#" else damage
      guard (hits == prior ++ "010" || hits == prior ++ "011")
      damage := hits
      cue := (if step == 1 then "" else cue ++ ",") ++ "h" ++ t
      contact := Opening.mk n move seat t cue hits :: contact
    guard (response == s!":s{seat}:{cue}" && hits == damage)
    step := step + 1
  guard (step == 4)
  return contact.reverse

private def checkHexga (path : String) (keys rows : List String) : IO Unit := do
  unless path.endsWith ".log" && keys == [s!"map.{tower}.arrive", s!"tower.{tower}.1.6.25", s!"battle.{tower}.1"] &&
      rows.contains "PASS Automatic guest download matched both private host files." do
    throw (IO.userError "Missing host download or seventh trial")
  let some orders := skipOrders rows | throw (IO.userError "Missing skips")
  for peer in ["Host","Guest"] do
    unless rows.any (fun row =>
      let f := (row.splitOn " ").filter (· != "")
      (f.drop 1).take 6 == [peer,toString (orders.length+1),"BP_EnemyBattle_Hexga_C.0.SC_Hexga","-","0","-0"] &&
      (f.drop 9).take 7 == ["hits","2","trial","7/25","receipt","2","r"]) do
      throw (IO.userError s!"Missing Hexga completion on {peer}")
  let seat := if rows.contains "PASS P2 defends all." then "2" else "1"
  let base := path.take (path.length - 4)
  let read := fun (side : String) => do
    let text ← IO.FS.readFile (base ++ "/" ++ side ++ "-mail/defense.txt")
    let some trace := hexgaTrace ((text.replace "\r" "").splitOn "\n") orders seat
      | throw (IO.userError s!"Missing Hexga effects on {side}")
    return trace
  let left ← read "host"
  let right ← read "join"
  unless left == right && validateImpact rows left "7/25" do
    throw (IO.userError "Hexga contacts or receipts did not match")
  IO.println "Hexga only. Verified native hits on effects one and three and both reciprocal releases."

-- Limit the certificate to the shared prefix through Gault's turn.
-- Later Cruler choices, input and counter release have separate evidence.
private def approachOrders (rows : List String) : Option (List String) := do
  let mut orders := []
  let mut pending := ""
  for row in rows do
    let n := orders.length + (if orders.length < 12 then 1 else 2)
    match row.splitOn " " with
    | [_, "Matched", "choice", world, "encounter", "1", "turn", t, hero] =>
      guard (pending.isEmpty && t == toString n && world == tower)
      pending := t ++ " " ++ hero
    | ["Test","host","approves","skip",t,hero] =>
      guard (pending == t ++ " " ++ hero)
      orders := pending :: orders
      pending := ""
    | _ => pure ()
  guard (pending.isEmpty && orders.length == 18)
  return orders.reverse

private def approachTrace (rows orders : List String) (seat : String) : Option (List Opening) := do
  let first := rows.takeWhile (!·.startsWith "ready 14 ")
  let initial ← hexgaTrace first (orders.take 12) seat
  let last ← initial.getLast?
  let middle := rows.drop first.length
  guard (skipEvidence (orders.drop 12) middle)
  let action := "act:BP_EnemyBattle_Gault_C.2.YF_GaultA:Seq.SEQ_GaultA_Attack2:"
  let mut pending := ""
  let mut launched := false
  let mut contact : Option Opening := none
  for row in middle do
    if !row.startsWith "enemy " then continue
    let ["enemy",_,"20",move,a,b,t,response,phase,hits] := row.splitOn " " | failure
    if phase == "-" then
      guard (move == "act:BP_EnemyBattle_Gault_C.2.YF_GaultA:-:0" &&
        hits == ((contact.map (·.damage)).getD last.damage))
      continue
    guard (contact.isNone && a == t && b == t && slot t)
    if phase == "w" then
      guard (!launched && move == action ++ "0" && response == s!":s{seat}:-" && hits == last.damage)
      pending := t
      continue
    guard (phase == "a" && pending == t)
    if !launched then
      guard (move == action ++ "0" && response == s!":s{seat}:-" && hits == last.damage)
      launched := true
    else
      guard (move == action ++ "1" && response == s!":s{seat}:h{t}" &&
        (hits == last.damage ++ "010" || hits == last.damage ++ "011"))
      contact := some ⟨"20",move,seat,t,"h" ++ t,hits⟩
  return initial ++ [← contact]

private def checkApproach (path : String) (keys rows : List String) : IO Unit := do
  unless path.endsWith ".log" && keys.take 3 == [s!"map.{tower}.arrive", s!"tower.{tower}.1.6.25", s!"battle.{tower}.1"] &&
      rows.contains "PASS Automatic guest download matched both private host files." do
    throw (IO.userError "Missing transfer or trial seven")
  let relay := rows.takeWhile (fun row => match row.splitOn " " with
    | _ :: peer :: turn :: _ => !((peer == "Host" || peer == "Guest") && turn.toNat?.any (· > 20))
    | _ => true)
  let some orders := approachOrders relay | throw (IO.userError "Missing pre-Gault approvals")
  let base := path.take (path.length - 4)
  let seat := if rows.contains "PASS P2 defends all." then "2" else "1"
  let read := fun (side : String) => do
    let text ← IO.FS.readFile (base ++ "/" ++ side ++ "-mail/defense.txt")
    let observed := ((text.replace "\r" "").splitOn "\n").takeWhile (fun row => match row.splitOn " " with
      | "enemy" :: _ :: t :: _ | "ready" :: t :: _ => !t.toNat?.any (· > 20)
      | _ => true)
    let some trace := approachTrace observed orders seat
      | throw (IO.userError s!"Missing Hexga or Gault contact on {side}")
    return trace
  let left ← read "host"
  let right ← read "join"
  unless left == right && validateImpact relay left "7/25" do
    throw (IO.userError "Different pre-Cruler contacts or incomplete hit approvals")
  IO.println "Verified 18 hero skips and three paired releases through turn 20. No later outcome certified."

private def onceEach (rows : List String) (prefixText : String) (heroes : List String) : Bool :=
  let events := rows.filter (·.startsWith prefixText)
  events.length == heroes.length && heroes.all (fun h => events.contains (prefixText ++ h))

#guard onceEach ["window 7","window 5","window 6"] "window " ["5","6","7"]
#guard !onceEach ["window 7","window 5","window 5"] "window " ["5","6","7"]

private def checkEvade (path : String) (keys rows : List String) : IO Unit := do
  checkApproach path keys rows
  let seat := if rows.contains "PASS P2 defends all." then "2" else "1"
  let base := path.take (path.length - 4)
  let actor := "BP_EnemyBattle_Cruler_C.1.GO_Cruler"
  let seq := "Seq.SEQ_Cruler_JumpAOE"
  let read := fun (side peer : String) => do
    let text ← IO.FS.readFile (base ++ "/" ++ side ++ "-mail/defense.txt")
    let parts := (text.replace "\r" "").splitOn "\n"
    let [attempt] := parts.filter (·.startsWith "jump input ") | throw (IO.userError "Missing jump input")
    let ["jump","input",ms,ids] := attempt.splitOn " " | throw (IO.userError "Bad jump input")
    let heroes := ids.splitOn ","
    unless ms.toNat?.any (fun n => n ≥ 3160 && n < 3400) && heroes.length ≥ 2 && heroes.length ≤ 3 &&
        heroes.all slot && heroes.eraseDups == heroes do throw (IO.userError "Invalid jump time or target list")
    let evades := String.intercalate "," (heroes.map ("d" ++ ·))
    let mut seen := false
    let mut contact := ""
    let mut opened := ""
    let mut damage := ""
    for row in parts do
      if row == attempt then
        unless !opened.isEmpty do throw (IO.userError "Jump before opening")
        seen := true
      let ["enemy",_,turn,move,a,b,_,response,"a",hits] := row.splitOn " " | continue
      unless move.startsWith s!"act:{actor}:{seq}:" do continue
      unless a == ids && b == ids do throw (IO.userError "Changed Cruler targets")
      if move == s!"act:{actor}:{seq}:0" && response == s!":g{seat}:-" then
        opened := turn
        damage := hits
      if move == s!"act:{actor}:{seq}:2" then
        unless seen && turn == opened && response == s!":g{seat}:{evades}" && damage == hits do
          throw (IO.userError "Different group contact or changed damage")
        contact := turn
    unless !contact.isEmpty && rows.any (fun row => ((row.splitOn " ").drop 1).take 8 ==
        [peer,contact,actor,seq,"2","g" ++ seat,"a",evades]) do throw (IO.userError "Missing matching relay result")
    return (contact,ids,damage)
  let h ← read "host" "Host"
  let g ← read "join" "Guest"
  unless h == g do throw (IO.userError "Different Cruler jump or targets")
  IO.println s!"Verified paired group evades on turn {h.1}. No counter inferred."

-- The local trace object IDs can differ across games. Check the shape
-- on each side and compare the shared draws, outcomes and effect paths.
open Coop.Combat.Live in
private def counterReceipts (folder : System.FilePath) (count : Nat) : IO (List Contact) := do
  let (audit,links,_) ← auditHits folder
  let hits := links.contacts.toList.filter (·.reason == 11)
  let first :: _ := hits | throw (IO.userError "No completed counters")
  let actors := hits.map Contact.source
  unless audit.pending.isEmpty && links.pending.isEmpty && links.locked.isEmpty &&
      hits.length == count && actors.eraseDups == actors && !actors.contains 0 &&
      first.target > 0 && !actors.contains first.target && hits.all (·.target == first.target) do
    throw (IO.userError "Expected a completed counter per attacker against one opponent")
  return hits.map fun hit => { hit with source := 0, target := 0 }

-- The Cruler driver uses the normal third-stage trial, native jump
-- inputs on both games in the older recordings. New recordings must
-- distinguish an assigned input from the spectator's observed replay.
private def checkCruler (path : String) (keys rows : List String) (replay : Bool) : IO Unit := do
  let [arrive,trial,battle,jump] := keys | throw (IO.userError "Unexpected Cruler route")
  let ["jump",_,_,turn,_,_,seat,"1",targets] := jump.splitOn "." | throw (IO.userError "No first-beat jump")
  let heroes := targets.splitOn "-"
  unless path.endsWith ".log" && arrive == s!"map.{tower}.arrive" && trial == s!"tower.{tower}.1.6.25" &&
      battle == s!"battle.{tower}.1" && decisions 32 [jump] && heroes.length ≥ 2 &&
      rows.contains "PASS Automatic guest download matched both private host files." do
    throw (IO.userError "Missing shared checkpoint or wrong group jump")
  let base := path.take (path.length - 4)
  for (who,role) in [("Host","host"),("Guest","join")] do
    let text ← IO.FS.readFile (base ++ "/" ++ role ++ "-mail/defense.txt")
    let parts := (text.replace "\r" "").splitOn "\n"
    let [input] := parts.filter (fun s => s.startsWith "jump input " || s.startsWith "jump replay ")
      | throw (IO.userError "Expected exactly one jump observation")
    let ["jump",source,time,ids] := input.splitOn " " | throw (IO.userError "Malformed jump input")
    unless ["success sound ","window ","counter sound ","released "].all
        (fun prefixText => onceEach parts prefixText heroes) do
      throw (IO.userError s!"Missing or repeated jump window, sound or native release on {who}")
    let owner := (who == "Host") == (seat == "1")
    let requests := parts.filter (·.startsWith "counter request ")
    unless source == (if replay && !owner then "replay" else "input") &&
        time.toNat?.any (fun n => 3160 ≤ n && n < 3400) &&
        (ids.splitOn ",").length == heroes.length && heroes.all (ids.splitOn ",").contains &&
        requests == (if owner then [s!"counter request {heroes.length}"] else []) &&
        !parts.any (·.startsWith "FAIL") do throw (IO.userError s!"Wrong Cruler input on {who}")
    let valid := rows.any fun line => Id.run do
      let _ :: peer :: n :: enemy :: seq :: _ :: control :: "a" :: results :: tail := line.splitOn " " | return false
      let evades := results.splitOn ","
      return peer == who && n == turn && enemy.startsWith "BP_EnemyBattle_Cruler_C." &&
        seq == "Seq.SEQ_Cruler_JumpAOE" && control == "g" ++ seat &&
        evades.length == heroes.length && heroes.all (fun i => evades.contains ((if replay then "j" else "d") ++ i)) &&
        tail.dropWhile (· != "script") == ["script","4","p",jump]
    unless valid do throw (IO.userError s!"Missing live group contacts on {who}")
  if replay then
    let h ← counterReceipts (base ++ "/host-mail") heroes.length
    let g ← counterReceipts (base ++ "/join-mail") heroes.length
    unless h == g do throw (IO.userError "Different counter rolls, thresholds or effect paths")
    IO.println s!"Verified {h.length} matching counter completions and rolls per game."
  IO.println "Both games confirmed Cruler's jump contacts and one verified Party counter decision."

def main (args : List String) : IO Unit := do
  let path :: flags := args | throw (IO.userError "Supply a private DualRuns session log")
  let evade := flags == ["--evade"]
  let approach := flags == ["--approach"]
  let hexga := flags == ["--hexga"]
  let cruler := flags == ["--cruler"] || flags == ["--cruler-replay"]
  let roles := flags == ["--roles"] || flags == ["--roles-available"]
  let inventory := roles || flags == ["--inventory"]
  let effect := flags == ["--effect"]
  let jump := flags == ["--jump"] || flags == ["--jump-pair"]
  let move := if flags == ["--parry"] then "p" else if flags == ["--dodge"] then "d" else ""
  let defense := flags == ["--defense"] || flags == ["--combo"] || !move.isEmpty
  let reload := flags == ["--tower-reload"]
  unless flags == [] || reload || flags == ["--tower-victory"] || inventory || effect || defense || jump || cruler || hexga || approach || evade do throw (IO.userError "Unknown option")
  let mut head : Head := {}
  let mut keys := []
  let mut host := []
  let mut guest := []
  let mut hostAfter := []
  let mut guestAfter := []
  let mut observedHost := ""
  let mut observedGuest := ""
  let mut matched := false
  let mut live := false
  let rows := ((← IO.FS.readFile path).replace "\r" "").splitOn "\n"
  for line in rows do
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
      if reload && head.complete && head.key == s!"map.{nextTower}.arrive" then
        if who == "Host" then hostAfter := fields else guestAfter := fields
      else if head.complete && ((head.key == s!"towerexit.{tower}.1.0.25.1" &&
          (!reload || fields.take 2 == [tower, "W"])) ||
          (inventory && head.key.startsWith (menuKey "back.row."))) then
        if who == "Host" then host := fields else guest := fields
      continue
    let [n,p,k] := rest | throw (IO.userError "Truncated script observation")
    if roles && k.startsWith (menuKey "roles.") && fields.take 3 != overview then
      throw (IO.userError "Role change outside the team overview")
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
    if roles then
      unless rolesReturned keys.reverse host guest do
        throw (IO.userError "Missing committed role edits or menu return")
      checkRoles path rows (flags == ["--roles-available"])
    else unless inventoryReturned keys.reverse host guest do
      throw (IO.userError "Missing matching menu highlights or return to overview")
    IO.println "Both bridges verified both enabled highlights and returned to the overview."
  else if effect then
    unless matched && live do throw (IO.userError "Missing approved hits or live second turn")
    checkEffects path keys.reverse observedHost observedGuest
  else if defense then
    checkDefense (flags == ["--combo"]) move path keys.reverse rows
  else if evade then
    checkEvade path keys.reverse rows
  else if approach then
    checkApproach path keys.reverse rows
  else if hexga then
    checkHexga path keys.reverse rows
  else if cruler then
    checkCruler path keys.reverse rows (flags == ["--cruler-replay"])
  else if jump then
    checkJump path keys.reverse rows (flags == ["--jump-pair"])
  else if reload then
    unless reloaded keys.reverse host guest hostAfter guestAfter do
      throw (IO.userError "Missing first trial victory, matching return or second exploration world")
    IO.println "Both bridges confirmed victory, returned to exploration and entered the second world."
  else if !flags.isEmpty then
    unless returned keys.reverse host guest do
      throw (IO.userError "Missing first trial victory or matching return to exploration")
    IO.println "Both bridges returned to exploration after the first trial."
  IO.println s!"Consecutive events verified by both bridges {head.serial}"

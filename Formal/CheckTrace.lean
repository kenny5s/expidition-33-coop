import Coop.Combat.Live

open Coop.Combat.Live

def number (s : String) : Except String Nat := do
  if s.length > 10 then throw "oversized number"
  let some n := s.toNat? | throw "expected a natural number"
  return n

def parseRow (fields : List String) : Except String Row := do
  let [n,t,tag,k,src,dst,r,c,i] := fields | throw "expected nine fields"
  let reason ← number r
  let crit ← number c
  if reason > 255 || crit > 1 then throw "invalid damage metadata"
  return ⟨← number n,← number t,tag,← number k,← number src,← number dst,reason,crit == 1,← number i⟩

def checkTrace (text : String) (verbose requireRevival requireBattle : Bool) : IO UInt32 := do
  if !text.endsWith "\n" then throw <| IO.userError "Truncated record"
  let header :: lines := ((text.replace "\r\n" "\n").splitOn "\n").dropLast
    | throw <| IO.userError "Wrong trace format or model build"
  let session := header == "E33TRACE 2 23765773"
  unless session || header == "E33TRACE 1 23765773" do throw <| IO.userError "Wrong trace format or model build"
  let mut hooks : Std.HashSet String := {}
  let mut seen : Std.HashSet String := {}
  let mut scopes := 0
  let mut starts := false
  let mut manager := 0
  let mut turns := TurnCoverage.idle
  let mut last := ""
  let mut totals : Std.HashMap String Nat := {}
  let mut audit : Audit := {}
  let mut ready := false
  let mut sealed := false
  for line in lines do
    if sealed || line.length > 300 then throw <| IO.userError "Unexpected data after footer or oversized record"
    match line.splitOn " " with
    | ["scope",count,mode,detail,origin,missing] =>
      unless session && (scopes == 0 || ready) && count.toNat? == some audit.count &&
          ["manual","auto"].contains mode && ["core","effects","passives"].contains detail &&
          (if scopes == 0 then ["manual","world","manager","late"] else ["change","discovery"]).contains origin &&
          missing.toNat?.isSome do throw <| IO.userError "Invalid hook scope"
      scopes := scopes+1
      ready := false
      hooks := {}
      IO.println s!"After {count} events, {mode} {detail} ({origin}), {missing} unavailable."
    | ["hook",tag] =>
      if session && (ready || scopes == 0) then throw <| IO.userError "Hook outside scope"
      unless core.contains tag || notes.contains tag || tag == "cancel" || passive tag ||
          (session && (boundaries.contains tag || extraProbe tag)) do
        throw <| IO.userError "Unknown hook"
      if hooks.contains tag || hooks.size ≥ 300 then throw <| IO.userError "Duplicate or excessive hooks"
      hooks := hooks.insert tag
      seen := seen.insert tag
    | ["ready"] =>
      if ready || !core.all hooks.contains then throw <| IO.userError "Missing core hook or duplicate ready"
      ready := true
      if session && !["Resurrect","ResurrectInternal","OnDeathPublic","cancel"].all hooks.contains then
        audit := {audit with windows := {}}
    | ["end",count,status] =>
      if count.toNat? != some audit.count || status != "ok" then
        throw <| IO.userError s!"Incomplete recording at event {audit.count}, footer {status}"
      sealed := true
    | fields =>
      if !ready || audit.count ≥ 50000 then throw <| IO.userError "Outside recording window"
      let r ← IO.ofExcept (parseRow fields)
      unless hooks.contains r.tag do throw <| IO.userError s!"Unregistered hook at #{r.seq}"
      if r.seq == 1 then
        starts := ["battle.start","battle.new","battle.trigger"].contains r.tag
        manager := r.target
      if (r.tag.startsWith "battle." || r.tag == "turn.manager" || r.tag == "turn.skip") && r.target != manager then
        turns := .incomplete
      turns := turns.step r.tag r.target
      last := r.tag
      if boundaries.contains r.tag || extraProbe r.tag then
        totals := totals.insert r.tag (totals.getD r.tag 0 + 1)
      if verbose then IO.println line
      match observe audit r with
      | .ok next => audit := next
      | .error problem =>
        IO.eprintln s!"Trace rejected at #{r.seq} tick {r.tick} damage {r.key} ({r.tag}) / {problem}"
        return 1
  if !ready || !sealed then throw <| IO.userError "Not finalized. Press F6 to end the recording."
  let listeners := seen.toList.filter passive
  if session then
    for tag in totals.keys.mergeSort do IO.println s!"{tag} {totals.getD tag 0}"
    if !starts || last != "battle.stop" || !totals.contains "turn.start" || turns != .ended then
      IO.println "Partial battle coverage. Check the start, actor and manager turns, turn ends and stop marker."
      if requireBattle then return 2
  else if requireBattle then
    IO.eprintln "A v2 recording with battle markers is required."
    return 2
  IO.println s!"{audit.count} events, {audit.hits} completed damage objects ({audit.rawHits} raw, {audit.committed} committed, {audit.shield} absorbed)."
  IO.println s!"{listeners.length} passive hooks, {audit.callbacks} passive returns, {audit.modifiers} required modifier calls. {audit.skipped} returns outside modeled paths."
  if seen.contains "cancel" then
    IO.println s!"Of the returns outside modeled paths, {audit.earlyReasons.getD 0 0} followed Cancel(0)."
    for code in audit.earlyReasons.keys.mergeSort do
      if code != 0 then IO.println s!"Cancel({code}) early returns {audit.earlyReasons.getD code 0}."
  if seen.contains "Resurrect" then IO.println s!"Resurrect returns {audit.reviveRequests}."
  if seen.contains "ResurrectInternal" then IO.println s!"ResurrectInternal returns {audit.internalReturns}."
  if !audit.pending.isEmpty || audit.hits == 0 then
    for (id,s) in audit.pending.toList.take 5 do
      IO.eprintln s!"Unfinished damage {id} from #{s.first} / {s.phases}"
    IO.eprintln "Inconclusive. Capture a whole attack and wait for the return before stopping."
    return (2 : UInt32)
  for (actor,w,completion) in audit.queued do
    IO.println s!"Queued revival pattern for actor {actor}. Request #{w.request}, death #{w.death}, Cancel(0) count {w.exits}, internal completion #{completion}."
  if requireRevival && audit.queued.isEmpty then
    IO.eprintln "Inconclusive. No same-actor request, death, Cancel(0) exit and internal completion in order."
    return (2 : UInt32)
  IO.println "Matched the observable order for completed paths. Passive coverage depends on the classes loaded during capture."
  return 0

def main (args : List String) : IO UInt32 := do
  let path :: flags := args | throw <| IO.userError "CheckTrace.lean FILE [--verbose] [--require-queued-revival] [--require-battle]"
  unless flags.all (["--verbose","--require-queued-revival","--require-battle"].contains ·) && flags.eraseDups == flags do
    throw <| IO.userError "Unexpected argument"
  try
    if (← (System.FilePath.mk path).metadata).byteSize > 16777216 then
      throw <| IO.userError "Trace exceeds 16 MiB"
    return ← checkTrace (← IO.FS.readFile path) (flags.contains "--verbose") (flags.contains "--require-queued-revival") (flags.contains "--require-battle")
  catch err =>
    IO.eprintln s!"Inconclusive / {err}"
    return (2 : UInt32)

import Coop.Combat.Live
import Coop.Rolls

open Coop.Combat.Live

def number (s : String) : Except String Nat := do
  if s.length > 10 then throw "oversized number"
  let some n := s.toNat? | throw "expected a natural number"
  return n

structure Observation extends Row where
  sample : Option (Nat × Int) := none
  outcome : Option Bool := none
  shared : Option Nat := none

def parseRow (fields : List String) : Except String Observation := do
  let [n,t,tag,k,src,dst,r,c,i] := fields.take 9 | throw "expected nine fields"
  let reason ← number r
  let crit ← number c
  if reason > 255 || crit > 1 then throw "invalid damage metadata"
  let row : Row := ⟨← number n,← number t,tag,← number k,← number src,← number dst,reason,crit == 1,← number i⟩
  let extra := fields.drop 9
  let (values,shared) ← match extra.reverse with
    | word :: "shared" :: rest => do
        let w ← number word
        if w ≥ Coop.Rolls.modulus || rest.isEmpty then throw "invalid shared roll"
        pure (rest.reverse,some w)
    | _ => pure (extra,none)
  match tag, values with
  | _, [] => return ⟨row,none,none,none⟩
  | "probe.damage.RollCriticalHit", [flag] =>
    unless flag == "0" || flag == "1" do throw "invalid critical result"
    return ⟨row,none,some (flag == "1"),shared⟩
  | "probe.damage.GetCriticalRollToBeat", [n,t,flag] =>
    let draw ← number n
    let some goal := t.toInt? | throw "invalid critical threshold"
    if draw > 100000000 || goal.natAbs > 10000000000 || !(flag == "0" || flag == "1") then
      throw "invalid critical sample"
    -- The original double comparison resolves ties in the rounded values.
    if ((draw : Int) < goal && flag != "1") || ((draw : Int) > goal && flag != "0") then
      throw "inconsistent critical sample"
    if let some w := shared then
      let expected := (Coop.Rolls.numerator w * 1000000 + Coop.Rolls.modulus) / (2 * Coop.Rolls.modulus)
      if expected != draw then throw "wrong shared roll value"
    return ⟨row,some (draw,goal),some (flag == "1"),shared⟩
  | _, _ => throw "unexpected extra fields"

def checkTrace (text : String) (verbose requireRevival requireBattle : Bool)
    (capture : Option (IO.Ref (Array Observation)) := none) : IO UInt32 := do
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
  let mut rows := #[]
  let mut pendingRolls : Std.HashMap Nat (Nat × Bool) := {}
  let mut verified := 0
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
      if capture.isSome then rows := rows.push r
      unless hooks.contains r.tag do throw <| IO.userError s!"Unregistered hook at #{r.seq}"
      if let some w := r.shared then
        let some outcome := r.outcome | throw <| IO.userError "Missing roll outcome"
        if r.sample.isSome then
          if pendingRolls.contains r.target then throw <| IO.userError "Duplicate shared roll"
          pendingRolls := pendingRolls.insert r.target (w,outcome)
        else
          unless pendingRolls[r.target]? == some (w,outcome) do
            throw <| IO.userError "Shared roll did not match the game result"
          pendingRolls := pendingRolls.erase r.target
          verified := verified + 1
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
      match observe audit r.toRow with
      | .ok next => audit := next
      | .error problem =>
        IO.eprintln s!"Trace rejected at #{r.seq} tick {r.tick} damage {r.key} ({r.tag}) / {problem}"
        return 1
  if !ready || !sealed then throw <| IO.userError "Not finalized. Press F6 to end the recording."
  unless pendingRolls.isEmpty do throw <| IO.userError "Unconfirmed shared roll"
  IO.println s!"Confirmed shared critical rolls {verified}"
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
  if let some dest := capture then dest.set rows
  return 0

def readTrace (path : String) : IO String := do
  if (← (System.FilePath.mk path).metadata).byteSize > 16777216 then
    throw <| IO.userError "Trace exceeds 16 MiB"
  IO.FS.readFile path

-- Process-local IDs and polling ticks cannot identify the same object or
-- instant on two PCs. Compare only the ordered callback and damage fields.
def comparePair (first second : String) (requireShared : Bool) : IO UInt32 := do
  let a ← IO.mkRef #[]
  let b ← IO.mkRef #[]
  IO.println "Host"
  let host ← readTrace first
  let hostCode ← checkTrace host false false true (some a)
  unless hostCode == 0 do return hostCode
  IO.println "Guest"
  let guest ← readTrace second
  let guestCode ← checkTrace guest false false true (some b)
  unless guestCode == 0 do return guestCode
  let profile := fun (s : String) => ((s.replace "\r\n" "\n").splitOn "\n").filter
    (fun line => line.startsWith "scope " || line.startsWith "hook ")
  if profile host != profile guest then
    IO.eprintln "Inconclusive. Different recording scopes or hook sets."
    return 2
  let x ← a.get
  let y ← b.get
  let showRow := fun (r : Observation) => match r.sample, r.outcome with
    | some (draw,goal), some pass => s!"{r.tag} draw {draw} threshold {goal} passed {pass} (millionths)"
    | _, some critical => s!"{r.tag} critical {critical}"
    | _, _ => s!"{r.tag} reason {r.reason} critical {r.crit}"
  let evidence := fun (r : Observation) =>
    (r.tag,r.reason,r.crit,r.outcome,r.shared,if r.shared.isSome then r.sample else none)
  IO.println s!"Event counts {x.size} / {y.size}"
  let hits := fun (r : Observation) => r.tag == "notify"
  let samples := fun (r : Observation) => r.sample.isSome
  let draws := x.filter samples
  let other := y.filter samples
  IO.println s!"Critical comparisons sampled {draws.size} / {other.size}"
  for l in draws, r in other, i in [:draws.size] do
    if l.sample != r.sample then
      IO.println s!"First differing critical inputs at sample {i+1}. Host #{l.seq} {showRow l}. Guest #{r.seq} {showRow r}."
      break
  let u := x.filter hits
  let v := y.filter hits
  IO.println s!"Damage notifications {u.size} / {v.size}"
  for l in u, r in v, i in [:u.size] do
    if evidence l != evidence r then
      IO.println s!"First differing damage notification {i+1}. Host #{l.seq} {showRow l}. Guest #{r.seq} {showRow r}."
      break
  for l in x, r in y, i in [:x.size] do
    if evidence l != evidence r then
      IO.println s!"First differing event #{i+1}. Host {showRow l}. Guest {showRow r}."
      return 1
  if x.size != y.size then
    IO.println s!"One recording ended before event #{min x.size y.size + 1}."
    return 1
  if requireShared && !x.any (fun r => r.shared.isSome) then
    IO.eprintln "Inconclusive. No matching shared roll observed."
    return 2
  IO.println "Same ordered callback names, reasons and critical flags. Actor identities and damage amounts are outside this comparison."
  return 0

def main (args : List String) : IO UInt32 := do
  if let "--compare" :: first :: second :: opts := args then
    unless opts == [] || opts == ["--require-shared-rolls"] do throw <| IO.userError "Unexpected comparison argument"
    try return ← comparePair first second (!opts.isEmpty)
    catch err =>
      IO.eprintln s!"Inconclusive / {err}"
      return 2
  let path :: flags := args | throw <| IO.userError "CheckTrace.lean FILE [--verbose] [--require-queued-revival] [--require-battle]"
  unless flags.all (["--verbose","--require-queued-revival","--require-battle"].contains ·) && flags.eraseDups == flags do
    throw <| IO.userError "Unexpected argument"
  try
    return ← checkTrace (← readTrace path) (flags.contains "--verbose") (flags.contains "--require-queued-revival") (flags.contains "--require-battle")
  catch err =>
    IO.eprintln s!"Inconclusive / {err}"
    return (2 : UInt32)

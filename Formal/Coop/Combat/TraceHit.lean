import Coop.Combat.Live
import Coop.Rolls

/-! Join the critical getter and lock markers to their own damage object.
A marker uses the process-local object ID in Row.target. Damage callbacks
use the same ID in Row.key, even when several hits interleave. -/
namespace Coop.Combat.Live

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

/-- Observable projection only. The threshold is rounded for display.
Trace IDs require an independent association with stable actor identities. -/
structure Contact where
  source : Nat
  target : Nat
  reason : Nat
  word : Nat
  millionths : Int
  critical : Bool
  phases : List String
  deriving DecidableEq, Repr

structure Sample where
  word : Nat
  millionths : Int
  critical : Bool
  deriving Inhabited

structure Links where
  pending : Std.HashMap Nat Sample := {}
  locked : Std.HashMap Nat Sample := {}
  notified : Std.HashMap Nat Nat := {}
  verified : Nat := 0
  contacts : Array Contact := #[]

/-- Supply the pre-observation Audit, since finish removes its segment.
Canceled or partial paths can confirm a draw without confirming an impact. -/
def Links.observe (s : Links) (a : Audit) (r : Observation) : Except String Links := do
  if let some w := r.shared then
    let some outcome := r.outcome | throw "Missing roll outcome"
    let k := r.target
    if a.closed.contains k || s.locked.contains k then throw "Reused shared damage object"
    if let some (_,threshold) := r.sample then
      if s.pending.contains k then throw "Duplicate shared roll"
      return {s with pending := s.pending.insert k ⟨w,threshold,outcome⟩}
    let some sample := s.pending[k]? | throw "Shared roll did not match the game result"
    if sample.word != w || sample.critical != outcome then throw "Shared roll did not match the game result"
    if a.pending[k]?.any (fun seg => seg.rawSeen || seg.committed) then
      throw "Shared critical locked after damage processing began"
    return {s with pending := s.pending.erase k, locked := s.locked.insert k sample,
                   verified := s.verified + 1}
  let k := r.key
  let some sample := s.locked[k]? | return s
  if r.crit != sample.critical then throw "Shared critical changed after lock"
  if r.tag == "notify" then
    return {s with notified := s.notified.insert k r.reason}
  if r.tag != "finish" then return s
  let next := {s with locked := s.locked.erase k, notified := s.notified.erase k}
  let some seg := a.pending[k]? | return next
  if !seg.rawSeen || !seg.committed || seg.cancelReason.isSome then return next
  if s.notified[k]? != some r.reason || !agrees seg then
    throw "Inconsistent shared damage completion"
  let hit : Contact := ⟨seg.source,seg.target,r.reason,sample.word,sample.millionths,
    r.crit,seg.phases⟩
  return {next with contacts := next.contacts.push hit}

end Coop.Combat.Live

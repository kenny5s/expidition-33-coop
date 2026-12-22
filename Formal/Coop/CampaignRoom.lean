import Coop.Campaign

namespace Coop.Campaign

/-- One current profile and roster confirmation per authenticated guest
stream. A missing response leaves the read pending, an explicit refusal
prevents capture. Repeated reports cannot fill another stream's entry. -/
def approved (isolated : Bool) (reports : List Bool) : Bool :=
  isolated && decide (1 ≤ reports.length ∧ reports.length ≤ 5) && reports.all id

theorem admission_requires_every_profile {session image auth roster isolated reports s}
    (start : admit session image auth roster (approved isolated reports) = some s) :
    auth = true ∧ roster = true ∧ isolated = true ∧
    1 ≤ reports.length ∧ reports.length ≤ 5 ∧ (∀ r ∈ reports, r = true) ∧
    ready s .host = false ∧ ready s .guest = false ∧ Sound s := by
  obtain ⟨a,b,h,_,_,c,d,e⟩ := startup_disarmed start
  simp only [approved, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true, id_eq] at h
  obtain ⟨⟨p,lo,hi⟩,all⟩ := h
  exact ⟨a,b,p,lo,hi,all,c,d,e⟩

/-- One independent authenticated history per guest. Every link must
install the same snapshot. Membership and the load ticket are fixed at
capture. The sender of a receipt is determined by its own channel. -/
structure Transfer where
  ticket : Ticket
  revision : Nat
  guests : List Nat
  trace : Nat → List Event

def Transfer.link (t : Transfer) (pc : Nat) : Machine :=
  run (init t.ticket.session t.ticket.save) (t.trace pc)

/-- The host withholds the completion bit from every connection until
its own load and all guest load acknowledgments have arrived. -/
def releaseAll (t : Transfer) (revision : Nat) (members : List Nat) : Bool :=
  decide (revision = t.revision ∧ members = t.guests ∧ members.Nodup ∧
    members ≠ [] ∧ members.length ≤ 5 ∧ 0 ∉ members) &&
  members.all fun pc => (t.link pc).ticket == t.ticket && ready (t.link pc) .host

theorem every_guest_installed {t revision members}
    (released : releaseAll t revision members = true)
    {pc} (present : pc ∈ t.guests) :
    revision = t.revision ∧ members = t.guests ∧
    (t.link pc).ticket = t.ticket ∧ (t.link pc).checked = true ∧
    (t.link pc).installed = some t.ticket.save ∧
    (t.link pc).guestDone = true ∧ (t.link pc).hostDone = true ∧
    0 < t.ticket.epoch := by
  simp only [releaseAll, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    beq_iff_eq] at released
  obtain ⟨⟨rev,rfl,_⟩,all⟩ := released
  obtain ⟨ticket,go⟩ := all pc present
  obtain ⟨h,g,c,i,n⟩ := ready_agreement _ (t.trace pc) .host
    (init_sound t.ticket.session t.ticket.save) go
  unfold Transfer.link at ticket
  rw [ticket] at i n
  exact ⟨rev,rfl,ticket,c,i,g,h,n⟩

theorem slow_guest_blocks {t : Transfer} {pc}
    (present : pc ∈ t.guests) (slow : (t.link pc).guestDone = false)
    (revision : Nat) (members : List Nat) : releaseAll t revision members = false := by
  cases eq : releaseAll t revision members with
  | false => rfl
  | true =>
    obtain ⟨_,_,_,_,_,done,_⟩ := every_guest_installed eq present
    simp [slow] at done

private def sample (slow : Bool) : Transfer :=
  let t : Ticket := ⟨9,1,⟨0,33,101⟩⟩
  ⟨t,4,[1,2,3,4,5],fun pc =>
    [.beginLoad .host t.save true, .verified t, .install t true, .world .host t] ++
      if slow && pc == 5 then [] else [.world .guest t,.ack .host t]⟩

example : releaseAll (sample false) 4 [1,2,3,4,5] = true := by decide
example : releaseAll (sample true) 4 [1,2,3,4,5] = false := by decide
example : releaseAll (sample true) 4 [1,2,3,4,4] = false := by decide
example : releaseAll (sample false) 5 [1,2,3,4,5] = false := by decide

end Coop.Campaign

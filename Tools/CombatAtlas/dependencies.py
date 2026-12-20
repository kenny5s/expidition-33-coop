"""Index potential consumers of earlier combat results. All times are sequence ticks."""
from collections import defaultdict, Counter
import re


def join(values):
    return " | ".join(sorted(set(v for v in values if v)))


def parts(value):
    return set(value.split(" | ")) if value else set()


def inside(tick, bounds):
    for side in ("LowerBound", "UpperBound"):
        b = bounds.get(side, {"Type": 2})
        if b["Type"] == 2:
            continue
        t = b["Value"]["Value"]
        if tick == t and b["Type"] == 0:  # exclusive
            return False
        if (side == "LowerBound" and tick < t) or (side == "UpperBound" and tick > t):
            return False
    return True


def action_keys(items, start, end):
    """Keep exact track/section identity. Never number a secondary lane as the primary."""
    tracks = {x["name"]: x["fields"] for x in items if x["type"] == "MovieSceneByteTrack"}
    rows = []
    for section in items:
        if section["type"] != "MovieSceneByteSection":
            continue
        fields = section["fields"]
        curve = fields.get("ByteCurve", {})
        if (curve.get("Enum") or {}).get("ObjectName") != "Class'BattleSequenceKeyframeType'":
            continue
        track = tracks.get(section["outer"], {})
        lane = track.get("PropertyBinding", {}).get("PropertyName", "")
        linked = any(r["ObjectName"].rstrip("'").split(".")[-1] == section["name"]
                     for r in track.get("Sections", []))
        enabled = linked and not track.get("bIsEvalDisabled") and fields.get("bIsActive", True)
        bounds = fields.get("SectionRange", {}).get("Value", {})
        for t, code in zip(curve.get("Times", []), curve.get("Values", []), strict=True):
            tick = t["Value"]
            if code not in (1, 2):
                continue
            state = "active"
            if not enabled:
                state = "disabled"
            elif not start <= tick < end or not inside(tick, bounds):
                state = "outside"
            rows.append((tick, lane, section["name"], code, state))
    return sorted(rows)


class Graph:
    """Walk entry points, including latent continuations. Only prune a recognized switch."""
    def __init__(self, items):
        self.fn = {x["name"]: x for x in items if x["type"] == "Function"}
        self.pc = {name: {s[0]: i for i, s in enumerate(x["steps"])} for name, x in self.fn.items()}
        self.local = {}

    def delayed(self, calls):
        """A nested timer can insert an unkeyed effect, e.g. a follow-up sword hit."""
        todo = list(calls)
        seen = set()
        while todo:
            call = todo.pop()
            if call in seen:
                continue
            seen.add(call)
            if call in {"Delay", "RetriggerableDelay", "DelayUntilNextTick", "K2_SetTimer", "K2_SetTimerDelegate"}:
                return True
            if call in self.fn:
                if call not in self.local:
                    self.local[call] = self.walk(call)[0]
                todo.extend(self.local[call])
        return False

    def walk(self, handler, index=None):
        pending = [(handler, 0)]
        visited = set()
        calls, delegates = set(), set()
        bound = defaultdict(set)
        uses = set()
        branch = False
        unresolved = False
        variable = None
        while pending:
            name, i = pending.pop()
            fn = self.fn[name]
            previous = {}
            while i < len(fn["steps"]) and (name, i) not in visited:
                visited.add((name, i))
                pc, op, dest, entry, targets, _, _ = fn["steps"][i]
                fact = fn["facts"].get(str(pc), {})
                if name == handler and fact.get("index"):
                    variable = fact["index"]
                if "slot" in fact:
                    bound[fact["slot"]].add(fact["handler"])
                if "BindActionEffectEvent" in targets:
                    if fact.get("direct"):
                        delegates.add(fact["direct"])
                    elif fact.get("use"):
                        uses.add(fact["use"])
                    else:
                        unresolved = True
                for call in targets:
                    if call.startswith("ExecuteUbergraph_"):
                        if entry in self.pc.get(call, {}):
                            pending.append((call, self.pc[call][entry]))
                        else:
                            unresolved = True
                    else:
                        calls.add(call)
                if op in ("Jump", "JumpIfNot", "PushExecutionFlow"):
                    if dest not in self.pc[name]:
                        unresolved = True
                    elif (op == "JumpIfNot" and index is not None and variable and
                          previous.get("operand") == variable and previous.get("result") == fact.get("test")):
                        branch = True
                        if (index == previous["literal"]) != previous["equal"]:
                            pending.append((name, self.pc[name][dest]))
                            break
                    else:
                        pending.append((name, self.pc[name][dest]))
                if op == "ComputedJump":
                    unresolved = True
                if op in ("Jump", "ComputedJump", "PopExecutionFlow", "Return", "EndOfScript"):
                    break
                previous = fact
                i += 1
        for slot in uses:
            if not bound[slot] or None in bound[slot]:
                unresolved = True
            delegates.update(x for x in bound[slot] if x)
        return calls, delegates, branch, unresolved


# These are candidate consumers of state, not an inferred execution order.
# Separate actual damage APIs from status modifiers and presentation calls.
damage = {"PerformStandardHit", "PerformStandardHitOnCharacter", "DealDamages", "ReceiveDamage"}
patterns = {
    "target": r"Acquire.*Target|SelectTarget|ChooseTarget|GetAllAlive|GetAllHeroes|GetTargetCharacter|RedirectTarget",
    "life": r"Dead|Death|Killed|KillCharacter|Resur|Resure|Reviv|IsAlive|Interrupt|RemoveCharacter|KickCharacter",
    "counter": r"Parry|Parried|Counter|Dodge|Defense|GradientAttack|Jumpable",
    "status": r"Shield|BreakBar|Apply.*Status|ApplyAlteration|ActivateBuff|RemoveBuff|GainAP|LoseAP|SetAP|Heal|RecoverHP|SetHP|Stun",
}
rules = {kind: re.compile(regex, re.I) for kind, regex in patterns.items()}


def kinds(calls):
    result = {kind for kind, pattern in rules.items() if any(pattern.search(c) for c in calls)}
    if calls & damage:
        result.add("hit")
    return result


def dispatch(graphs, parents, setup):
    bindings = defaultdict(set)
    partial = set()
    for a in setup:
        if not a["sequences"]:
            continue
        graph = graphs.get(a["asset"])
        if not graph or a["handler"] not in graph.fn:
            continue
        _, callbacks, _, unresolved = graph.walk(a["handler"])
        for seq in parts(a["sequences"]):
            if unresolved or len(callbacks) > 1:
                partial.add(seq)
            for cb in callbacks:
                owner = next((p for p in parents(a["asset"]) if p in graphs and cb in graphs[p].fn), None)
                if owner:
                    bindings[seq].add((owner, cb, a["handler"]))
                else:
                    partial.add(seq)
    return bindings, partial

def action_points(seq, keys, bindings, partial, graphs):
    active = [row for row in keys if row[-1] == "active"]
    ticks = Counter(row[0] for row in active)
    lanes = {row[1] for row in active}
    # An out-of-range key or a second track could change the dispatched index.
    single = lanes == {"BattleKeyframes"} and len(keys) == len(active) and len(ticks) == len(active)
    single = single and all(row[3] == 2 for row in active)
    owners = {(p, h) for p, h, _ in bindings}
    precise = single and len(owners) == 1 and not partial
    for i, (tick, lane, section, _, _) in enumerate(active):
        calls = set()
        branch = False
        uncertain = not precise
        for p, h in sorted(owners):
            reached, _, selected, unresolved = graphs[p].walk(h, i if single else None)
            branch |= selected
            uncertain |= unresolved
            calls.update(reached)
            if graphs[p].delayed(reached):
                calls.add("Delay")
        evidence = ("unbound" if not owners else "ambiguous" if uncertain else
                    "index branch" if branch else "bound")
        signals = kinds(calls)
        if uncertain or "Delay" in calls or not signals:
            signals.add("unknown")
        yield point(seq, tick, lane, i if single else None, evidence, signals,
                    join(h for _, h in owners), calls, join(p for p, _ in owners), section,
                    join(fn for _, _, fn in bindings))


def point(seq, tick, channel, index, evidence, signals, handler, calls, actor, section, setup):
    hz = seq["ticks_per_second"]
    return dict(sequence=seq["sequence"], time_ms=round((tick-seq["start_tick"])*1000/hz, 3),
                signals=join(signals), evidence=evidence, channel=channel, action_index=index,
                handler=handler, calls=join(c for c in calls if kinds({c}) or c == "Delay"),
                setup=setup, tick=tick, actor=actor, section=section, asset=seq["asset"])


def event_point(seq, event, graphs, parents):
    calls = parts(event["calls"])
    signals = kinds(calls)
    # Direct calls on the sequence director can be visible only in handlers.
    signals.update(kinds(parts(event["handlers"])) - {"hit"})
    for actor in parts(event["actor_paths"]):
        for handler in parts(event["handlers"]):
            graph = next((graphs[p] for p in parents(actor) if p in graphs and handler in graphs[p].fn), None)
            if graph and graph.delayed({handler}):
                calls.add("Delay")
                signals.add("unknown")
    if not signals:
        if event["category"] in ("Presentation", "Audio"):
            return None
        signals.add("unknown")
    return point(seq, event["tick"], "event", None, "event" if "unknown" not in signals else "unresolved",
                 signals, event["handlers"], calls, event["actor_paths"], event["section"], event["event"])


def dependencies(seq, points):
    """Connect a hit to the first possible use of each kind up to the next hit.

    One hit callback is an atomic beat. Different callbacks at the same tick
    have no known order. A terminal hit needs an external boundary observation.
    """
    hz = seq["ticks_per_second"]
    if not hz or hz != int(hz) or hz <= 0:
        raise ValueError(f"Unsupported clock for {seq['sequence']}")
    by_tick = defaultdict(list)
    for row in points:
        by_tick[row["tick"]].append(row)
    ticks = sorted(by_tick)
    for i, start in enumerate(ticks):
        sources = [p for p in by_tick[start] if "hit" in parts(p["signals"])]
        if not sources:
            continue
        first = {}
        if any("unknown" in parts(s["signals"]) for s in sources):
            first["unknown"] = (start, sources)
        for tick in ticks[i:]:
            uses = defaultdict(list)
            for row in by_tick[tick]:
                if tick == start and len(sources) == 1 and row is sources[0]:
                    continue
                for kind in parts(row["signals"]):
                    uses[kind].append(row)
            for kind, rows in uses.items():
                first.setdefault(kind, (tick, rows))
            if "hit" in uses and tick > start:
                break
        if not first:
            # No numeric promise about the next script, turn or interrupt.
            first["boundary"] = (None, [])
        for kind, (end, consumers) in sorted(first.items()):
            dt = None if end is None else end-start
            yield dict(sequence=seq["sequence"], consumer=kind,
                       gap_ms=round(dt*1000/hz, 3) if dt is not None else None,
                       from_ms=sources[0]["time_ms"], to_ms=consumers[0]["time_ms"] if consumers else None,
                       from_tick=start, to_tick=end, ticks_per_second=int(hz),
                       source_calls=join(p["handler"] for p in sources),
                       consumer_calls=join(p["handler"] for p in consumers),
                       evidence=join(p["evidence"] for p in sources+consumers),
                       team_candidate=bool(seq["all_hero_handlers"]), asset=seq["asset"])


def reactions(passives):
    for row in passives:
        handlers = parts(row["handlers"])
        markers = " ".join([row["event_folders"], *handlers])
        triggers = set()
        for name, token in (("death", r"death|killed|dying|fatal|laststand"),
                            ("revival", r"reviv|resur|resure"), ("kill", r"onkill|enemykilled")):
            if re.search(token, markers, re.I):
                triggers.add(name)
        calls = parts(row["effect_calls"])
        yield dict(passive=row["passive"], id=row["id"], possible_trigger=join(triggers) or "review",
                   effects=join(kinds(calls)) or "unknown", calls=row["effect_calls"],
                   handlers=row["handlers"], event_folders=row["event_folders"], asset=row["asset"])


# These scenarios illustrate the policy. They are not observations of a link.
# Each tuple is RTT, processing, skew, input lead (ms), maximum playback rate (%).
profiles = {
    "fast": (30, 25, 10, 80, 100),
    "baseline": (100, 80, 20, 100, 100),
    "stress": (150, 110, 40, 100, 125),
}


def forecast(edges, profile):
    rtt, processing, skew, lead, rate = profile
    if any(e["consumer"] in ("unknown", "boundary") for e in edges):
        return "review"
    for e in edges:
        required = rtt + processing + skew + (lead if e["consumer"] in ("hit", "counter") else 0)
        if required*e["ticks_per_second"]*rate >= (e["to_tick"]-e["from_tick"])*100000:
            return "hold"
    return "fits"


def plans(edges):
    grouped = defaultdict(list)
    for e in edges:
        grouped[e["from_tick"]].append(e)
    for tick, group in grouped.items():
        first = min(group, key=lambda e: e["to_tick"] if e["to_tick"] is not None else tick)
        hits = [e for e in group if e["consumer"] == "hit"]
        yield dict(sequence=first["sequence"], from_ms=first["from_ms"], first_gap_ms=first["gap_ms"],
                   first_use=join(e["consumer"] for e in group if e["to_tick"] == first["to_tick"]),
                   next_hit_ms=hits[0]["gap_ms"] if hits else None,
                   **{k: forecast(group, p) for k, p in profiles.items()},
                   hit_only=forecast(hits, profiles["baseline"]) if hits else "review",
                   team_candidate=first["team_candidate"], from_tick=tick, asset=first["asset"])



def mine(tables, tracks, actors, parents):
    graphs = {path: Graph(items) for path, items in actors.items()}
    bindings, partial = dispatch(graphs, parents, tables["enemy_actions"])
    selected = {s["asset"]: s for s in tables["sequences"] if s["group"] in ("Enemies", "Gestrals")}
    events = defaultdict(list)
    for e in tables["events"]:
        if e["state"] == "keyed" and e["asset"] in selected:
            row = event_point(selected[e["asset"]], e, graphs, parents)
            if row:
                events[e["asset"]].append(row)
    for path, seq in selected.items():
        keys = tracks[path]
        name = seq["sequence"]
        actions = list(action_points(seq, keys, bindings[name], name in partial, graphs))
        points = sorted(events[path]+actions, key=lambda p: p["tick"])
        edges = list(dependencies(seq, points))
        tables["decision_points"].extend(points)
        tables["deadlines"].extend(edges)
        tables["plans"].extend(plans(edges))
        tables["coverage"].append(dict(sequence=name, action_keys=len(actions),
            excluded_keys=len(keys)-len(actions), event_points=len(events[path]),
            unbound=sum(p["evidence"] == "unbound" for p in actions),
            ambiguous=sum(p["evidence"] == "ambiguous" for p in actions),
            unknown=sum("unknown" in parts(p["signals"]) for p in points),
            hit_ticks=len({p["from_tick"] for p in edges}), edges=len(edges), asset=path))
    tables["deadlines"].sort(key=lambda e: (e["gap_ms"] is None, e["gap_ms"], e["sequence"], e["from_tick"], e["consumer"]))
    tables["plans"].sort(key=lambda e: (e["first_gap_ms"] is None, e["first_gap_ms"], e["sequence"], e["from_tick"]))
    tables["reactions"].extend(reactions(tables["lifecycle"]))

"""Generate private Lean examples from read-only SQLite. No strings from assets enter Lean."""
from collections import Counter, defaultdict
from fractions import Fraction
from pathlib import Path
import sqlite3
import sys

# RTT, processing, skew, input lead, assumed maximum playback rate (%).
profiles = [(30, 25, 10, 80, 100), (100, 80, 20, 100, 100), (150, 110, 40, 100, 125)]
kinds = {"hit", "target", "counter", "life", "status", "unknown", "boundary"}


def natural(n):
    if type(n) is not int or not 0 <= n < 2**63:
        raise ValueError("Invalid tick or rate")
    return n


def fits(edge, profile):
    k, gap, hz = edge
    rtt, processing, skew, lead, rate = profile
    if k in ("unknown", "boundary"):
        return False
    # Independent check with rational durations rather than rounded CSV values.
    needed = rtt + processing + skew + (lead if k in ("hit", "counter") else 0)
    return needed < Fraction(gap, hz) * 1000 * Fraction(100, rate)


def expected(batch, profile):
    if not batch or any(e[0] in ("unknown", "boundary") for e in batch):
        return "review"
    return "fits" if all(fits(e, profile) for e in batch) else "hold"


def generate(folder, dest):
    db = sqlite3.connect((folder / "catalog.sqlite").resolve().as_uri()+"?mode=ro", uri=True)
    groups = defaultdict(list)
    build, = db.execute("SELECT steam_build FROM provenance").fetchone()
    sql = """SELECT asset, from_tick, consumer, to_tick, ticks_per_second
             FROM deadlines ORDER BY asset, from_tick, consumer"""
    for asset, start, kind, end, hz in db.execute(sql):
        if kind not in kinds or (kind == "boundary") != (end is None) or natural(hz) == 0:
            raise ValueError("Invalid dependency")
        if type(start) is not int or (end is not None and type(end) is not int):
            raise ValueError("Invalid tick")
        gap = natural(end-start) if end is not None else 0
        groups[asset, start].append((kind, gap, hz))
    hits = set(db.execute("SELECT asset,tick FROM decision_points WHERE ' | '||signals||' | ' LIKE '% | hit | %'"))
    if not groups or groups.keys() != hits:
        raise ValueError("Expected a dependency group for each distinct hit tick")
    reports = db.execute("SELECT asset,from_tick,fast,baseline,stress,hit_only FROM plans").fetchall()
    if len(reports) != len(hits) or {(r[0],r[1]) for r in reports} != hits:
        raise ValueError("Missing or duplicate hit plan")
    for asset, start, *values in reports:
        edges = groups[asset, start]
        next_hit = [e for e in edges if e[0] == "hit"]
        labels = [expected(edges, p) for p in profiles] + [expected(next_hit, profiles[1])]
        if values != labels:
            raise ValueError(f"Wrong forecast at {asset}, tick {start}")

    # Deduplicate only structurally identical conjunctions. Every group is assigned
    # its full set of edges. The generated terms contain only whitelisted constructors
    # and natural numbers, even if the catalog is edited.
    cases = Counter(tuple(edges) for edges in groups.values())
    lines = ["import Coop.Deadline", "open Coop.Deadline", "set_option maxRecDepth 4096",
             "set_option maxHeartbeats 2000000"]
    for i, p in enumerate(profiles):
        lines.append(f"private def p{i} : Budget := ⟨{','.join(map(str,p))}⟩")
    checks = " && ".join(f"(plan row.1 p{i} == row.2[{i}]!)" for i in range(len(profiles)))
    checks += " && (plan (row.1.filter (fun e => decide (e.kind = .hit))) p1 == row.2[3]!)"
    lines.append(f"private def valid (row : List Edge × List Bool) : Bool := {checks}")
    batch, totals = [], [0]*len(profiles)
    def emit():
        lines.append("example : ([" + ",\n".join(batch) +
                     "] : List (List Edge × List Bool)).all valid = true := by decide +kernel")
        batch.clear()
    for edges, multiplicity in cases.items():
        bits = [all(fits(e, p) for e in edges) for p in profiles]
        for i, ok in enumerate(bits):
            totals[i] += int(ok)*multiplicity
        bits.append(expected([e for e in edges if e[0] == "hit"], profiles[1]) == "fits")
        terms = ",".join(f"⟨.{kind},{gap},{hz}⟩" for kind, gap, hz in edges)
        batch.append("(["+terms+"], ["+",".join(str(b).lower() for b in bits)+"])")
        if len(batch) == 16:
            emit()
    if batch:
        emit()
    dest.write_text("\n".join(lines)+"\n", encoding="utf8")
    # Replay the same verified deadlines in the isolated C# simulator. Keep
    # repeated groups for the scenario counts, with no asset paths or names.
    with dest.with_suffix(".shadow.txt").open("w", encoding="ascii") as out:
        print(len(groups)*len(profiles), file=out)
        for edges in groups.values():
            for profile in profiles:
                rtt, processing, skew, lead, rate = profile
                print(rtt+processing+skew, lead, rate, expected(edges, profile),
                      *(f"{kind},{ticks},{hz}" for kind,ticks,hz in edges), file=out)
    print(f"Steam {build}. {sum(map(len,groups.values()))} edges, {len(groups)} hit groups, {len(cases)} distinct plans.")
    # These are inventory totals, not proof counts. Only numeric deadline
    # records, never game text or executable scripts, enter generated Lean.
    inventory = db.execute("""
        SELECT (SELECT count(*) FROM skills WHERE type <> 'Item'),
               (SELECT count(*) FROM skills WHERE type = 'Item'),
               (SELECT count(*) FROM passives), (SELECT count(*) FROM pictos),
               (SELECT count(DISTINCT id) FROM weapon_effects), (SELECT count(*) FROM weapon_effects),
               (SELECT count(*) FROM enemies), (SELECT count(*) FROM enemies WHERE boss = 1),
               (SELECT count(*) FROM enemy_actions), (SELECT count(*) FROM animations),
               (SELECT count(*) FROM montages), (SELECT count(*) FROM sequences)""").fetchone()
    db.close()
    print(("Atlas inventory only. {} abilities, {} item actions, {} passives, {} Pictos, "
           "{} weapon IDs with {} effect links, {} enemies including {} boss rows, "
           "{} action handlers, {} animations, {} montages, {} sequences.").format(*inventory))
    print(f"Sequences contributing timing data: {len({asset for asset, _ in groups})}/{inventory[-1]}.")
    summary = Counter(expected(edges, profiles[1]) for edges in groups.values())
    print(f"Baseline groups: {summary['fits']} fit, {summary['hold']} hold, {summary['review']} review.")
    for p, n in zip(profiles, totals):
        print(f"RTT, processing, skew, lead (ms), rate (%) {p} -> {n}/{len(groups)} fit every listed deadline.")


if __name__ == "__main__":
    generate(Path(sys.argv[1]), Path(sys.argv[2]))

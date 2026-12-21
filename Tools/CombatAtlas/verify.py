"""Check all generated representations and a few known 23765773 combat paths."""
import csv
from collections import defaultdict
import json
from pathlib import Path
import sqlite3
import sys

out=Path(sys.argv[1])
manifest=json.loads((out/"manifest.json").read_text(encoding="utf-8"))
html=(out/"index.html").read_text(encoding="utf-8")
embedded=json.loads(html.split('id="catalog">',1)[1].split('</script>',1)[0])
assert embedded["meta"]==manifest
db=sqlite3.connect((out/"catalog.sqlite").resolve().as_uri()+"?mode=ro",uri=True)


def query(sql):
    return db.execute(sql).fetchall()


def scalar(sql):
    return query(sql)[0][0]


assert scalar("PRAGMA integrity_check")=="ok"
assert json.loads(scalar("SELECT summary FROM provenance"))==manifest
for name,size in manifest["rows"].items():
    if not size:
        continue
    rows=embedded["tables"][name]
    assert len(rows["rows"])==size==scalar(f'SELECT count(*) FROM "{name}"'),name
    with (out/"csv"/(name+".csv")).open(encoding="utf-8-sig",newline="") as f:
        reader=csv.reader(f)
        assert next(reader)==rows["fields"],name
        for row,record,sqlrow in zip(reader,rows["rows"],db.execute(f'SELECT * FROM "{name}" ORDER BY rowid'),strict=True):
            expected=["" if x is None else str(x) for x in record]
            assert row==["'"+v if v.lstrip().startswith(("=","-","+","@")) and isinstance(x,str) else v
                         for x,v in zip(record,expected)],name
            assert list(sqlrow)==record,name
for table in ["events","time_scaling","animation_links","party_attacks","decision_points",
              "deadlines","plans","coverage"]:
    assert not scalar(f"SELECT count(*) FROM {table} t LEFT JOIN sequences s ON s.asset=t.asset WHERE s.asset IS NULL")
assert not scalar("SELECT count(*) FROM pictos p LEFT JOIN passives s ON s.id=p.passive_id "
                  "WHERE p.link='explicit' AND s.id IS NULL")
assert not scalar("SELECT count(*) FROM events e JOIN sequences s USING(asset) WHERE e.state='keyed' "
                  "AND (e.time_ms IS NULL OR e.time_ms<0 OR e.tick>=s.end_tick OR "
                  "abs(e.time_ms-1000.0*(e.tick-s.start_tick)/s.ticks_per_second)>0.00051)")
assert scalar('SELECT count(*) FROM coverage') == scalar(
    """SELECT count(*) FROM sequences WHERE "group" IN ('Enemies','Gestrals')""")
assert not scalar("""SELECT count(*) FROM deadlines d JOIN sequences s USING(asset)
    WHERE d.from_tick<s.start_tick OR d.from_tick>=s.end_tick OR d.ticks_per_second<>s.ticks_per_second
       OR (d.consumer='boundary')<>(d.to_tick IS NULL) OR (d.to_tick IS NULL)<>(d.gap_ms IS NULL)
       OR d.to_tick<d.from_tick OR d.to_tick>=s.end_tick
       OR abs(d.gap_ms-1000.0*(d.to_tick-d.from_tick)/d.ticks_per_second)>0.00051""")
# Reconstruct the earliest consumers independently, including coincident
# callbacks, unknown source timing and a final hit with no subsequent marker.
points=defaultdict(list)
for key,asset,tick,signals in query("SELECT rowid,asset,tick,signals FROM decision_points ORDER BY tick"):
    points[asset].append((key,tick,set(signals.split(" | "))))
expected=set()
origins=set()
for asset,rows in points.items():
    for start in {t for _,t,kinds in rows if "hit" in kinds}:
        origins.add((asset,start))
        hits=[i for i,t,kinds in rows if t==start and "hit" in kinds]
        stop=min((t for _,t,kinds in rows if t>start and "hit" in kinds),default=None)
        earliest={}
        for i,t,kinds in rows:
            if t<start or (stop is not None and t>stop):
                continue
            for kind in kinds:
                if i in hits and len(hits)==1 and kind!="unknown":
                    continue
                earliest.setdefault(kind,t)
        for k,end in (earliest or {"boundary":None}).items():
            expected.add((asset,start,k,end))
actual=query("SELECT asset,from_tick,consumer,to_tick FROM deadlines")
assert len(actual)==len(expected) and set(actual)==expected
assert len(origins)==scalar("SELECT count(*) FROM plans")
assert origins==set(query("SELECT asset,from_tick FROM plans"))
assert scalar("SELECT count(*) FROM reactions")==scalar("SELECT count(*) FROM lifecycle")
if manifest["build"]=="23765773":
    assert sum(manifest["packages"].values())==4635
    assert manifest["packages"]["support"]==15
    assert manifest["packages"]["gear"]==351
    assert manifest["packages"]["engine"]==7
    assert scalar("SELECT count(*) FROM functions WHERE asset='/Game/Gameplay/Battle/Action_AddBuff' "
                  "AND handler IN ('SetParentAddAction','PreventAddBuff','WasPrevented')")==3
    assert manifest["rows"]["scan_issues"]==0
    assert scalar("SELECT count(*) FROM skills WHERE type!='Item'")==165
    assert scalar("SELECT count(*) FROM enemies")==434
    assert scalar("SELECT count(*) FROM pictos")==342
    assert scalar("SELECT count(*) FROM events")==13094
    assert scalar("SELECT count(*) FROM pictos WHERE id='SecondChance' AND triggers LIKE '%OnCharacterKilled%' "
                  "AND effect_calls LIKE '%Resurrect%'")==1
    assert scalar("SELECT count(*) FROM pictos WHERE id='DeathBombPhysical' AND effect_calls LIKE '%DealDamages%'")==1
    assert scalar("SELECT count(*) FROM functions WHERE handler='Resurrect' AND calls LIKE '%ShouldQueueRevive%'")>0
    assert scalar("SELECT distinct_hit_markers FROM party_attacks WHERE sequence='SEQ_Glaise_MultiAOE'")==3
    assert query("SELECT time_ms FROM events WHERE sequence='SEQ_Glaise_MultiAOE' AND state='keyed' "
                 "AND category='Hit path' ORDER BY tick")==[(1583.333,),(2950.0,),(5233.333,)]
    assert scalar("SELECT count(*) FROM time_scaling WHERE sequence='SEQ_Glaise_MultiAOE' AND speed<1")==3
    assert scalar("SELECT count(*) FROM enemy_actions WHERE handler='AttackAoe' AND all_heroes=1 "
                  "AND sequences LIKE '%SEQ_Portier_AOE_CrashingDown%'")>=1
    assert scalar("SELECT sum(action_keys) FROM coverage")==2062
    assert query("""SELECT action_index,signals FROM decision_points WHERE sequence='SEQ_MaskSadness_Attack'
        AND channel='BattleKeyframes' ORDER BY tick""")==[
        (0,"hit | status"),(1,"target"),(2,"hit | status"),(3,"target"),(4,"counter | hit | status")]
    assert query("""SELECT first_gap_ms,next_hit_ms,baseline,hit_only FROM plans
        WHERE sequence='SEQ_MaskSadness_Attack' AND from_tick=76000""")==[(66.667,566.667,"hold","fits")]
    assert scalar("""SELECT min(gap_ms) FROM deadlines WHERE consumer='target'
        AND sequence='SEQ_Portier_Skill_Alpha_DelayedAoe'""")==81.292
    assert scalar("""SELECT min(gap_ms) FROM deadlines WHERE consumer='hit'
        AND sequence='SEQ_Barbasucette_Skill_1_LolipopCombo_Alpha'""")==200
    assert not scalar("""SELECT count(*) FROM deadlines WHERE consumer='hit'
        AND sequence LIKE 'SEQ_MaelleTutorial_ParryTuto%' AND gap_ms<100""")
    assert scalar("""SELECT count(*) FROM decision_points WHERE sequence='SEQ_Simon_Skill_7_LightSpeed'
        AND calls LIKE '%Delay%' AND signals LIKE '%unknown%'""")>0
    assert scalar("SELECT count(*) FROM reactions WHERE id='SecondChance' AND effects LIKE '%life%'")==1
db.close()
print("Catalog integrity, CSV, viewer, timing and dependency checks passed.")

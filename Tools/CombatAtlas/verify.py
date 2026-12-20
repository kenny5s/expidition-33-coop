"""Check all generated representations and a few known 23765773 combat paths."""
import csv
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
for table in ["events","time_scaling","animation_links","party_attacks"]:
    assert not scalar(f"SELECT count(*) FROM {table} t LEFT JOIN sequences s ON s.asset=t.asset WHERE s.asset IS NULL")
assert not scalar("SELECT count(*) FROM pictos p LEFT JOIN passives s ON s.id=p.passive_id "
                  "WHERE p.link='explicit' AND s.id IS NULL")
assert not scalar("SELECT count(*) FROM events e JOIN sequences s USING(asset) WHERE e.state='keyed' "
                  "AND (e.time_ms IS NULL OR e.time_ms<0 OR e.tick>=s.end_tick OR "
                  "abs(e.time_ms-1000.0*(e.tick-s.start_tick)/s.ticks_per_second)>0.00051)")
if manifest["build"]=="23765773":
    assert sum(manifest["packages"].values())==4615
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
db.close()
print("Catalog integrity, relationships, CSV, viewer and timing checks passed.")

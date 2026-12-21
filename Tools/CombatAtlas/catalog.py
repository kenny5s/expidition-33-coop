"""Generate an offline evidence catalog from the private CombatAtlas scan cache."""
import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path
import re
import runpy
import sqlite3

ap = argparse.ArgumentParser()
ap.add_argument("cache", type=Path)
ap.add_argument("out", type=Path)
ap.add_argument("--build", required=True)
opt = ap.parse_args()
timing = runpy.run_path(str(Path(__file__).with_name("dependencies.py")))
tracks, actor_code = {}, {}
opt.out.mkdir(exist_ok=True, parents=True)
tables = defaultdict(list)
issues = tables["scan_issues"]
counts = Counter()
guid = re.compile(r"_\d+_[0-9A-Fa-f]{32}$")


def clean(o):
    return {guid.sub("", k): v for k,v in o.items()}


def records(group):
    with (opt.cache / (group + ".jsonl")).open(encoding="utf-8-sig") as f:
        for line in f:
            row = json.loads(line, object_hook=clean)
            if "error" in row:
                issues.append(dict(group=group, asset=row["path"], detail=row["error"]))
                continue
            counts[group] += 1
            yield row["path"], row["items"]


def base(path):
    return path.rsplit("/",1)[-1]


def path_of(ref):
    if not isinstance(ref,dict):
        return ""
    return (ref.get("AssetPathName") or ref.get("ObjectPath") or "").split(".")[0]


def label(v):
    if isinstance(v,dict):
        return v.get("LocalizedString") or v.get("SourceString") or v.get("CultureInvariantString") or ""
    return str(v or "")


def plain(v):
    return re.sub(r"\s+", " ", re.sub("<[^>]*>", "", label(v))).strip()


def joined(values):
    return " | ".join(dict.fromkeys(x for x in values if x and x != "None"))


def by_type(items, typ):
    return next((x for x in items if x.get("type")==typ),{})


def field(item):
    return item.get("Properties",{})


# Each entry point can dispatch into a shared Blueprint event graph at a
# different offset. Follow explicit jumps, possible branches and saved
# continuations. This is a may-call analysis, never an execution trace.
def analyze(items):
    funcs = {x["name"]:x["steps"] for x in items if x.get("type")=="Function"}
    indices = {name:{s[0]:i for i,s in enumerate(steps)} for name,steps in funcs.items()}
    results = {}
    for name,steps in funcs.items():
        if name.startswith("ExecuteUbergraph_"):
            continue
        seen = set()
        pending = [(name,0)]
        calls,keys,refs = {},{},{}
        while pending:
            f,i = pending.pop()
            code = funcs[f]
            while i < len(code) and (f,i) not in seen:
                seen.add((f,i))
                _,op,dest,entry,targets,literals,assets = code[i]
                for t in targets:
                    if t.startswith("ExecuteUbergraph_") and t in funcs and entry in indices[t]:
                        pending.append((t,indices[t][entry]))
                    elif not t.startswith("ExecuteUbergraph_"):
                        calls[t]=None
                keys.update(dict.fromkeys(literals))
                refs.update(dict.fromkeys(assets))
                if op in ("Jump","JumpIfNot","PushExecutionFlow") and dest in indices[f]:
                    pending.append((f,indices[f][dest]))
                if op in ("Jump","PopExecutionFlow","ComputedJump","Return","EndOfScript"):
                    break
                i+=1
        results[name]=(list(calls),list(keys),list(refs))
    return results


def trace(info, start, depth):
    calls,keys,refs = {},{},{}
    seen=set()
    todo=[(start,0)]
    while todo:
        name,d=todo.pop()
        if name in seen or name not in info:
            continue
        seen.add(name)
        c,k,r=info[name]
        calls.update(dict.fromkeys(c))
        keys.update(dict.fromkeys(k))
        refs.update(dict.fromkeys(r))
        if d<depth:
            todo.extend((t,d+1) for t in c if t in info)
    return list(calls),list(keys),list(refs)


def signal(name):
    if name.startswith("ExecuteUbergraph_"):return ""
    if re.search(r"resur|resure|reviv|death|kill|dead|fatal|laststand",name,re.I):return "Lifecycle"
    if re.search(r"parry|parri|dodge|counter|gradient|jumpable|defen[cs]e",name,re.I):return "Defense"
    if re.search(r"target|allalive|allheroes|allallies|allenemies",name,re.I):return "Targeting"
    if re.search(r"damage|perform.*hit|hit_|apply.*status|stun|breakbar|interrupt|receivehit",name,re.I):return "Damage / status"
    if re.search(r"gainap|loseap|setap|sethp|heal|recoverhp|shield|addbuff",name,re.I):return "Resources"
    return ""


def role(name, handlers):
    s = " ".join([name]+handlers)
    if re.search("Acquire|SelectTarget|ChooseTarget",s,re.I):return "Targeting"
    if re.search("Interrupt|Stun|Resur|Resure|Death",s,re.I):return "Branch cue"
    if re.search("Audio|SFX|Sound|Wwise|AkEvent",s,re.I):return "Audio"
    if re.search("Glow|Camera|Niagara|FX_|VFX|Shake|Particle|Trails?",s,re.I):return "Presentation"
    if re.search("Hit|Dam[a]?ge|ActionEffect|Impact|DealDmg|Attaque|AttackEffect",s,re.I):
        return "Hit candidate"
    if re.search("Parry|Counter|Gradient|Dodge|Jump|Defen[cs]|Anticip",s,re.I):return "Defense cue"
    if not name:return "Unresolved"
    return "Other"


def time_value(v):
    while isinstance(v,dict):
        v=v.get("Value")
    return v if isinstance(v,(int,float)) else None


def rate(v):
    return (v.get("Numerator") or 0)/(v.get("Denominator") or 1)


def sequence(path,items):
    scene=by_type(items,"MovieScene").get("fields",{})
    hz=rate(scene.get("TickResolution",{}))
    bounds=scene.get("PlaybackRange",{}).get("Value",{})
    start=time_value(bounds.get("LowerBound"))
    end=time_value(bounds.get("UpperBound"))
    if path.split("/")[3] in ("Enemies","Gestrals"):
        tracks[path]=timing["action_keys"](items,start,end)
    info=analyze(items)
    disabled=set()
    for track in (i["fields"] for i in items if i["type"]=="MovieSceneEventTrack"):
        if track.get("bIsEvalDisabled"):
            disabled.update(x["ObjectName"].rstrip("'").split(".")[-1] for x in track.get("Sections",[]))
    events=[]
    def relative_ms(t):
        if not hz or start is None or t is None:
            return None
        return round(1000*(t-start)/hz,3)
    speed_count=0
    for section in items:
        f=section.get("fields",{})
        if section["type"]=="MovieSceneSlomoSection":
            curve=f.get("FloatCurve") or {}
            for tick,value in zip(curve.get("Times",[]),curve.get("Values",[])):
                speed_count+=1
                tables["time_scaling"].append(dict(sequence=base(path),time_ms=relative_ms(time_value(tick)),
                    speed=value.get("Value"),tick=time_value(tick),interpolation=value.get("InterpMode"),
                    active=f.get("bIsActive",True),section=section["name"],asset=path))
        if section["type"]=="MovieSceneSkeletalAnimationSection":
            params=f.get("Params",{})
            bounds=f.get("SectionRange",{}).get("Value",{})
            anim=path_of(params.get("Animation"))
            tables["animation_links"].append(dict(sequence=base(path),animation=base(anim),
                start_ms=relative_ms(time_value(bounds.get("LowerBound"))),end_ms=relative_ms(time_value(bounds.get("UpperBound"))),
                rate=params.get("PlayRate",1),reversed=params.get("bReverse",False),active=f.get("bIsActive",True),
                section=section["name"],asset=path,animation_path=anim))
    for section in (i for i in items if i["type"]=="MovieSceneEventTriggerSection"):
        f=section["fields"]
        chan=f.get("EventChannel") or {}
        times,values=chan.get("KeyTimes",[]),chan.get("KeyValues",[])
        if len(times)!=len(values):
            issues.append(dict(group="sequences",asset=path,detail="Mismatched event keys and values"))
        for i,t in enumerate(times):
            frame=time_value(t)
            ref=values[i].get("Ptrs",{}).get("Function") if i<len(values) else None
            entry=(ref or {}).get("ObjectName","").rstrip("'").split(":")[-1]
            labels=info.get(entry,([],[],[]))[0]
            inner,_,refs=trace(info,entry,1)
            handlers=[v for v in inner if v not in labels]
            label_text=joined(labels)
            relative=round(1000*(frame-start)/hz,3) if hz and start is not None and frame is not None else None
            status="keyed"
            if section["name"] in disabled or f.get("bIsActive") is False:
                status="disabled"
            elif relative is None:
                status="no rate or offset"
            elif relative<0 or end is not None and frame>=end:
                status="outside playback"
            events.append(dict(sequence=base(path),time_ms=relative,category=role(label_text,handlers),
                event=label_text,handlers=joined(handlers),state=status,tick=frame,
                actors=joined(base(v) for v in refs if "EnemyBattle" in v),
                actor_paths=joined(v for v in refs if "EnemyBattle" in v),section=section["name"],
                entry=entry,asset=path))
    events.sort(key=lambda x:x["tick"] or 0)
    tables["events"].extend(events)
    hit=[e["time_ms"] for e in events if e["category"]=="Hit candidate" and e["state"]=="keyed"]
    tables["sequences"].append(dict(sequence=base(path),group=path.split("/")[3],duration_ms=round(
        1000*(end-start)/hz,3) if hz and None not in (start,end) else None,keys=len(events),
        hit_candidates=len(hit),candidate_ms=", ".join(str(x) for x in hit),speed_keys=speed_count,start_tick=start,end_tick=end,
        ticks_per_second=hz,display_fps=rate(scene.get("DisplayRate",{})),asset=path))


def normal(v):
    return v.split("::")[-1] if isinstance(v,str) else str(v)


raw={}
sources={}
gear={}
enums={}
for group in ("gear","tables"):
    for path,items in records(group):
        obj=items[0]
        name=base(path)
        if "Rows" in obj:
            raw[name]=obj["Rows"]
            sources[name]=path
        elif "StringTable" in obj:
            raw[name]=obj["StringTable"]["KeysToEntries"]
            sources[name]=path
        elif obj.get("Type")=="UserDefinedEnum":
            enums.update({name+"::"+x["Key"]:label(x["Value"]) for x in field(obj).get("DisplayNameMap",[])})
        else:
            gear[path]=field(obj)


def enum(v):
    return enums.get(v,v or "")


def stats(rows):
    return joined(f"{enum(t['Key'])} {t['Value']:g}" for t in rows if t.get("Value"))


for name,rows in raw.items():
    if name.startswith("DT_Balancing_"):
        for k,v in rows.items():
            tables["balance"].append(dict(group=name[13:],setting=k,value=v.get("FloatValue"),asset=sources[name]))
for k,v in raw["ST_Enemies_Skills"].items():
    tables["attack_text"].append(dict(key=k,cue=plain(v),asset=sources["ST_Enemies_Skills"]))
for p,items in records("sequences"):
    sequence(p,items)
seq_paths={x["asset"] for x in tables["sequences"]}

for path,items in records("animations"):
    f=by_type(items,"AnimSequence").get("fields",{})
    tables["animations"].append(dict(animation=base(path),length_s=f.get("SequenceLength"),
        target_fps=rate(f.get("TargetFrameRate",{})),rate_scale=f.get("RateScale",1),notify_count=len(f.get("Notifies",[])),asset=path))
    for n in f.get("Notifies",[]):
        tables["notifies"].append(dict(animation=base(path),notify=n.get("NotifyName"),
            link_value=n.get("LinkValue"),offset=n.get("TriggerTimeOffset"),duration=n.get("Duration"),asset=path))

for path,items in records("montages"):
    f=by_type(items,"AnimMontage").get("fields",{})
    tables["montages"].append(dict(montage=base(path),length_s=f.get("SequenceLength"),
        rate_scale=f.get("RateScale"),sections=joined(o.get("SectionName") for o in f.get("CompositeSections",[])),
        notify_count=len(f.get("Notifies",[])),asset=path))
    for n in f.get("Notifies",[]):
        tables["notifies"].append(dict(animation=base(path),notify=n.get("NotifyName"),
            link_value=n.get("LinkValue"),offset=n.get("TriggerTimeOffset"),duration=n.get("Duration"),asset=path))


# Never infer an actor from a matching filename prefix. Use the game table's
# soft class, its parent chain, and the class's actual package references.
blueprints={}
balance_keys={x["setting"] for x in tables["balance"]}
# Keep supporting component evidence separate from the combat handler index.
for path, items in records("support"):
    if not items:
        raise ValueError("Missing component " + path)
for group in ("engine","passives","actions","actors"):
    for path,items in records(group):
        if group=="actors":
            actor_code[path]=items
        info=analyze(items)
        parent=path_of({"ObjectPath":by_type(items,"BlueprintGeneratedClass").get("parent")})
        refs={v for x in items for v in x.get("refs",[])}
        calls,keys=set(),set()
        for x in items:
            for step in x.get("steps",[]):
                calls.update(step[4])
                keys.update(step[5])
                refs.update(step[6])
        seqs=sorted(refs & seq_paths)
        blueprints[path]=dict(parent=parent,seqs=seqs,calls=sorted(calls),keys=keys,
                              funcs=list(info))
        for dest in seqs:
            tables["sequence_links"].append(dict(owner=base(path),sequence=base(dest),asset=path,sequence_path=dest))
        for fn in info:
            c,k,r=trace(info,fn,0)
            sequences=[v for v in r if v in seq_paths]
            messages=[t for t in k if t in raw["ST_Enemies_Skills"]]
            tuning=[t for t in k if t in balance_keys]
            interactions=joined(t for t in c if signal(t))
            tables["functions"].append(dict(group=group,blueprint=base(path),handler=fn,
                signals=joined(signal(t) for t in [fn]+c),calls=interactions,sequences=joined(map(base,sequences)),
                cue_keys=joined(messages),balance_keys=joined(tuning),asset=path))
            if group=="actors" and (sequences or messages or interactions or
                re.search("skill|hit|attack|damage|buff|a[o0]e|heal|phase|actioneffect|performaction|counter|target|death|resur|resure|reviv|dodge|parry|interrupt|turnstart|turnend|stun|spawn|summon", fn, re.I)):
                tables["enemy_actions"].append(dict(blueprint=base(path),handler=fn,
                    announcement=joined(plain(raw["ST_Enemies_Skills"][v]) for v in messages),
                    sequences=joined(map(base,sequences)),effects=interactions,all_heroes="AcquireTargetAllHeroes" in c,cue_keys=joined(messages),
                    balance_keys=joined(tuning),asset=path))
        if group in ("actors","passives","actions","engine"):
            tables["blueprints"].append(dict(group=group,blueprint=base(path),parent=base(parent),
                handlers=len(info),references=joined(map(base,seqs)),signals=joined(signal(t) for t in sorted(calls)),
                balance_keys=joined(sorted(keys & balance_keys)),asset=path))


def parents(path):
    seen=set()
    while path in blueprints and path not in seen:
        seen.add(path)
        yield path
        path=blueprints[path]["parent"]


def related(paths,field_name):
    return [value for path in paths for value in blueprints.get(path,{}).get(field_name,[])]


for key,obj in raw["DT_jRPG_Enemies"].items():
    path=path_of(obj.get("EnemyActorClassSoft"))
    lineage=list(parents(path))
    actor_chain=[x for x in lineage if "jRPGTemplate" not in x]
    seqs=sorted(set(related(actor_chain,"seqs")))
    names=related(actor_chain,"funcs")
    tables["enemies"].append(dict(enemy=label(obj.get("EnemyDisplayName")),id=key,
        boss=obj.get("IsBoss"),level=obj.get("Level"),archetype=base(path_of(obj.get("EnemyArchetype"))),
        actor=base(path),ancestors=joined(map(base,lineage[1:])),linked_sequences=len(seqs),
        sequences=joined(map(base,seqs)),special_handlers=joined(t for t in names if signal(t) or
           re.search("Skill|Attack|Spawn|Summon|Phase|PerformAction|Passive|TurnStart",t,re.I)),
        hp_scale=obj.get("EnemyScaling",{}).get("HP"),speed_scale=obj.get("EnemyScaling",{}).get("Speed"),
        flying=obj.get("IsFlying"),affinities=joined(f"{enum(t['Key'])} = {enum(t['Value'])}" for t in obj.get("InitialElementalAffinities",[])),
        asset=path,source=sources["DT_jRPG_Enemies"]))


skills=dict(records("skills"))
unlocks=defaultdict(list)
graph_owners=defaultdict(list)
for key,character in raw["DT_jRPG_CharacterDefinitions"].items():
    owner=label(character.get("CharacterDisplayName")) or key
    graph=path_of(character.get("SkillGraph"))
    graph_owners[graph].append(owner)
    tables["characters"].append(dict(character=owner,id=key,skill_graph=base(graph),
        actor=base(path_of(character.get("CharacterActorSoftClass"))),asset=graph))
for path,items in skills.items():
    if items[0]["Type"]!="BP_DataAsset_SkillGraph_C":continue
    for node in field(items[0]).get("Nodes",[]):
        u=node.get("SkillUnlock",{})
        target=path_of(u.get("Skill"))
        if target:unlocks[target].append((path,u))
for path,items in skills.items():
    if items[0]["Type"]!="BP_DataAsset_Skill_C":continue
    v=field(items[0])
    graph,details=unlocks[path][0] if unlocks[path] else ("",{})
    script=path_of(v.get("SkillScript"))
    scripts=list(parents(script))
    name=v.get("name",v.get("Name"))
    owners=[o for g,_ in unlocks[path] for o in graph_owners[g]]
    folder=path.split("/Content/")[-1].split("/")[0]
    tables["skills"].append(dict(skill=label(name) or v.get("NameID"),character=joined(owners) or base(graph).removeprefix("DA_SkillGraph_") or folder,
        id=v.get("NameID"),type=enum(v.get("SkillType")),ap=v.get("APCost"),target=enum(v.get("TargetingType")),
        description=plain(v.get("Description")) or plain(v.get("ShortDescription")),
        unlock_cost=details.get("UnlockCost"),starting=details.get("IsStartingSkill"),
        graph=joined(base(g) for g,_ in unlocks[path]),
        script=base(script),owner_source="character graph" if owners else "skill graph" if graph else "asset folder",
        sequences=joined(base(s) for s in related(scripts,"seqs")),
        effect_calls=joined(t for t in related(scripts,"calls") if signal(t)),
        balance_keys=joined(sorted(set(related(scripts,"keys")) & balance_keys)),asset=path))
items=raw["DT_jRPG_Items_Composite"]
passives={}
for key,definition in raw["DT_PassiveEffects"].items():
    scripts=[path_of(o) for o in definition.get("BattleBuffs",[])]
    calls=related(scripts,"calls")
    handlers=related(scripts,"funcs")
    row=dict(passive=label(definition.get("Name")),id=key,cost=definition.get("LuminaCost"),
        description=plain(definition.get("Description")),steps=definition.get("LuminaUnlockStepsCount"),
        categories=joined(enum(v) for v in definition.get("Categories",[])),
        event_folders=joined(path.split("/")[-2] for path in scripts if "/" in path),
        handlers=joined(handlers),effect_calls=joined(t for t in calls if signal(t)),
        signals=joined(signal(t) for t in handlers+calls),
        balance_keys=joined(sorted(set(related(scripts,"keys")) & balance_keys)),asset=joined(scripts))
    tables["passives"].append(row)
    passives[key]=row
for key,picto in raw["DT_PictosDefinitions"].items():
    inventory=items.get(key,{})
    path=path_of(inventory.get("Pictos_Data"))
    keys=[o.get("Row",{}).get("RowName") for o in gear.get(path,{}).get("PassiveEffects",[])]
    effects=[passives[k] for k in keys if k in passives]
    if not effects:
        effects=[{}]
    for effect in effects:
        tables["pictos"].append(dict(picto=label(inventory.get("Item_DisplayName")),id=key,
            lumina=effect.get("passive"),passive_id=effect.get("id"),cost=effect.get("cost"),
            description=effect.get("description"),event_folder=effect.get("event_folders"),
            triggers=effect.get("handlers"),effect_calls=effect.get("effect_calls"),
            multipliers=stats(picto.get("BaseStatMultipliers",[])),link="explicit" if effect else "unresolved",
            blueprint=effect.get("asset"),asset=path))
for key,weapon in raw["DT_WeaponDefinitions"].items():
    for i in range(1,5):
        passive=weapon.get(f"Level{i}Lumina")
        if not passive or passive=="None":continue
        eff=passives.get(passive,{})
        tables["weapon_effects"].append(dict(weapon=label(items.get(key,{}).get("Item_DisplayName")) or key,
            id=key,slot=i,passive_id=passive,description=eff.get("description"),handlers=eff.get("handlers"),asset=eff.get("asset")))


# Join by the actual class reference and exact function name. Preserve the
# distinction between a candidate in a name and a reachable damage call.
by_handler={(x["asset"],x["handler"]):x["calls"] for x in tables["functions"] if x["group"]=="actors"}
damage_api={"PerformStandardHit","PerformStandardHitOnCharacter","DealDamages","ReceiveDamage"}
per_sequence = defaultdict(list)
for e in tables["events"]:
    calls=[]
    for actor in e["actor_paths"].split(" | "):
        for h in e["handlers"].split(" | "):
            for src in parents(actor):
                if (src,h) in by_handler:
                    calls.extend(by_handler[src,h].split(" | "))
                    break
    e["calls"]=joined(calls)
    if set(calls) & damage_api:
        e["category"]="Hit path"
    per_sequence[e["asset"]].append(e)
team_handlers=defaultdict(list)
for action in tables["enemy_actions"]:
    if action["all_heroes"]:
        for name in action["sequences"].split(" | "):
            if name:
                team_handlers[name].append(action)
for seq in tables["sequences"]:
    events=per_sequence[seq["asset"]]
    hits=[e for e in events if e["category"] in ("Hit path","Hit candidate") and e["state"]=="keyed"]
    seq["hit_candidates"]=len(hits)
    seq["candidate_ms"]=", ".join(str(e["time_ms"]) for e in hits)
    seq["hit_paths"]=sum(e["category"]=="Hit path" for e in hits)
    seq["resolved_keys"]=sum(bool(e["event"]) for e in events)
    team=team_handlers[seq["sequence"]]
    seq["all_hero_handlers"]=joined(x["handler"] for x in team)
    if team:
        markers=[e for e in hits if e["category"]=="Hit path"]
        times=sorted(set(e["time_ms"] for e in markers))
        gap=min([round(b-a,3) for a,b in zip(times,times[1:])],default=None)
        tables["party_attacks"].append(dict(sequence=seq["sequence"],blueprints=joined(x["blueprint"] for x in team),
            attack_handlers=seq["all_hero_handlers"],distinct_hit_markers=len(times),min_gap_ms=gap,
            marker_ms=", ".join(str(t) for t in times),speed_keys=seq["speed_keys"],
            hit_handlers=joined(x["handlers"] for x in markers),announcement=joined(x["announcement"] for x in team),
            asset=seq["asset"]))


tables["party_attacks"].sort(key=lambda x:(-(x["distinct_hit_markers"]>=2),x["min_gap_ms"] or 10**9,x["sequence"]))
tables["lifecycle"]=[x for x in tables["passives"] if re.search(
    r"death|dying|on kill|reviv|resur|resure|fatal|killed|last stand|preventdeath",
    " ".join(x[k] or "" for k in ["passive","description","handlers","effect_calls","event_folders"]),re.I)]
timing["mine"](tables, tracks, actor_code, parents)
metadata=dict(build=opt.build,packages=dict(sorted(counts.items())),
    rows={k:len(v) for k,v in tables.items()},explicit_pictos=sum(p["link"]=="explicit" for p in tables["pictos"]),
    enemies_with_sequences=sum(x["linked_sequences"]>0 for x in tables["enemies"]),
    party_multihit=sum(x["distinct_hit_markers"]>=2 for x in tables["party_attacks"]),
    keyed_hit_paths=sum(t["hit_paths"] for t in tables["sequences"]),
    event_classes=dict(Counter(x["category"] for x in tables["events"])),
    event_status=dict(Counter(x["state"] for x in tables["events"])))
for table,key in [("sequences","sequence"),("passives","id"),("pictos","id"),("enemies","id")]:
    if len({r[key] for r in tables[table]})!=len(tables[table]):
        raise ValueError(f"Ambiguous {table} {key}. Review this build before linking.")
for key in ["enemies","pictos","passives","skills","events","party_attacks","lifecycle"]:
    if not tables[key]:
        raise ValueError(f"No {key} rows. Check game version and mappings.")
if len(tables["events"])!=sum(x["keys"] for x in tables["sequences"]):
    raise ValueError("Incomplete event index")


def sql_type(values):
    types={type(v) for v in values if v is not None}
    if not types or str in types:return "TEXT"
    if float in types:return "REAL"
    if types<={int,bool}:return "INTEGER"
    raise ValueError(f"Unexpected column types {types}")


def cell(v):
    if isinstance(v,str) and v.lstrip().startswith(("=","@","-","+")):
        return "'"+v
    return v


def save():
    csv_dir=opt.out/"csv"
    csv_dir.mkdir(exist_ok=True)
    db=opt.out/"catalog.sqlite"
    conn=sqlite3.connect(":memory:")
    packed={}
    for table,rows in tables.items():
        if not rows:continue
        keys=list(rows[0])
        if not all(list(x)==keys for x in rows):raise ValueError(f"Inconsistent {table} columns")
        columns=", ".join(f'"{k}" {sql_type(row[k] for row in rows)}' for k in keys)
        conn.execute(f'CREATE TABLE "{table}" ({columns})')
        vals=[list(row.values()) for row in rows]
        slots=", ".join(["?"]*len(keys))
        conn.executemany(f'INSERT INTO "{table}" VALUES ({slots})',vals)
        for k in ("asset","sequence","id","blueprint","passive_id"):
            if k in keys:
                conn.execute(f'CREATE INDEX "{table}_{k}" ON "{table}" ("{k}")')
        with (csv_dir/(table+".csv")).open("w",encoding="utf-8-sig",newline="") as f:
            writer=csv.writer(f)
            writer.writerow(keys)
            writer.writerows([cell(v) for v in row] for row in vals)
        packed[table]=dict(fields=keys,rows=vals)
    conn.execute("CREATE TABLE provenance (steam_build TEXT, summary TEXT)")
    conn.execute("INSERT INTO provenance VALUES (?,?)",(opt.build,json.dumps(metadata)))
    conn.commit()
    disk=sqlite3.connect(db)
    conn.backup(disk)
    assert disk.execute("PRAGMA integrity_check").fetchone()==("ok",)
    disk.close()
    conn.close()
    template=Path(__file__).with_name("viewer.html").read_text(encoding="utf-8-sig")
    payload=json.dumps({"meta":metadata,"tables":packed},ensure_ascii=False,separators=(",",":")).replace("<",r"\u003c")
    (opt.out/"index.html").write_text(template.replace("/*DATA*/",payload),encoding="utf-8")
    (opt.out/"manifest.json").write_text(json.dumps(metadata,indent=2),encoding="utf-8")
    print(json.dumps(metadata,indent=2))


if __name__=="__main__":
    save()

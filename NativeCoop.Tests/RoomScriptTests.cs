using MoonSharp.Interpreter;
using NativeCoop;

internal static class RoomScriptTests
{
    // Real production Lua queue and command validation, simulated game clocks.
    sealed class Local
    {
        readonly Script lua=new();
        string? command;
        public RoomScript Script { get; }
        public int Applied,Finished;
        public char Hold;
        public readonly TaskCompletionSource Reached=new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly TaskCompletionSource Resume=new(TaskCreationOptions.RunContinuationsAsynchronously);

        public Local(int pc)
        {
            lua.Globals["rolls"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","rolls.lua")));
            lua.Globals["tx"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","transitions.lua")));
            lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"BridgeFixture.lua")));
            lua.Globals["guest"]=pc!=0;
            lua.Globals["stamp"]=100*pc+1;
            lua.DoString("""
                function StaticFindObject(path) return object(100,path) end
                tx.begin(pc,{map="Forest@2"},guest,stamp)
                local applied,finished=0,0
                tx.request("zone","Portal_1",function() applied=applied+1 end,function() finished=finished+1 end)
                function queue(kind,detail,snapshot)
                    assert(not tx.pending())
                    view=snapshot
                    tx.request(kind,detail,function() applied=applied+1 end,function() finished=finished+1 end)
                end
                function sample(order)
                    stamp=stamp+1
                    local n,t,op=order:match("^X(%d+)%.(%d+)%.([cdvr]) $")
                    tx.step({command=n and {serial=tonumber(n),tick=tonumber(t),op=op}},stamp)
                    assert(not tx.failed())
                    local row=view and view:gsub("TICK",tostring(stamp)):gsub("ROLE",guest and "G" or "H")
                        or "Forest@2 W Hero 0 0 0 0 0 0 0 0 +"..stamp
                    return row..tx.wire(stamp),applied,finished
                end
                """);
            Script=new(Read,s=>command=s);
        }

        public void Queue(string kind,string detail,string view) =>
            lua.Call(lua.Globals["queue"],kind,detail,view);

        State Read()
        {
            string? next=command;
            if (Hold!=0 && next!=null && next[^2]==Hold && !Resume.Task.IsCompleted)
            {
                Reached.TrySetResult();
                next=null;
            }
            var result=lua.Call(lua.Globals["sample"],next??"").Tuple;
            Applied=(int)result[1].Number;
            Finished=(int)result[2].Number;
            return State.Parse(result[0].String);
        }
    }

    internal static async Task Run(Action<bool,string> check,RoomConnection[] links,CancellationToken ct)
    {
        int size=links.Length;
        var games=Enumerable.Range(0,size).Select(pc=>new Local(pc)).ToArray();
        Task<RoomDecision>[] All() => links.Select((link,pc)=>link.DecideScript(games[pc].Script,ct)).ToArray();
        var first=await Task.WhenAll(All());
        check(first.All(id=>id==first[0] && id.Load==2 && id.Key=="script/1/map.Forest@2.arrive") &&
            links.All(l=>l.Ready),$"{size} TLS peers retire map arrival only after the next Lua queue head");
        games[0].Hold='c';
        games[^1].Hold='r';
        var zone=All();
        await games[0].Reached.Task.WaitAsync(ct);
        check(links.All(l=>!l.Ready) && games.All(g=>g.Applied==0),
            $"{size} peers cannot apply a zone before the host's Lua commit");
        games[0].Resume.SetResult();
        await games[^1].Reached.Task.WaitAsync(ct);
        check(links.All(l=>!l.Ready) && links[0].Room is {Ready:false,Decisions.Retiring:not null}
            && games.All(g=>g.Applied==1 && g.Finished==1) &&
            zone.All(t=>!t.IsCompleted),$"{size} peers remain blocked through final Lua retirement");
        games[^1].Resume.SetResult();
        var result=await Task.WhenAll(zone);
        check(result.All(id=>id==result[0] && id.Serial==first[0].Serial+1 &&
            id.Key=="script/2/zone.Forest@2.Portal_1") && links.All(l=>l.Ready) &&
            games.All(g=>g.Applied==1 && g.Finished==1),$"{size} peers release each local zone exactly once");
        const string row="row.1.2.3.0123456789ABCDEF.1.Potion";
        const string item="Forest@2 V TICK inventory.1."+row+" -";
        const string pick="Forest@2 B 1 choose:Hero:-:0 !ROLE:1:TICK:ep:aa:00:-:-:-:-:t1:- Boss:100:0:0:0 Hero:100:1:0:0";
        const string forced="Forest@2 B 1 act:Hero:-:0 !ROLE:1:TICK:ep:aa:00:-:-:-:- Boss:100:0:0:0 Hero:100:1:0:0";
        const string victory="Forest@2 V TICK verdict.1 !1:3:010:1";
        const string resultScreen="Forest@2 V TICK result.1 !1:3:010:1";
        int count=1;
        foreach(var (kind,detail,state) in new[]{
            ("menu","open",item),("menu",row,item),("menu","edit."+row,item),
            ("menu","close","Forest@2 W Hero 0 0 0 0 0 0 0 0 +TICK"),
            ("battle","1",pick),("pick","1.1.2.0.Strike.1",pick),
            ("forced","1.1.2.skill.Strike.0.1",forced),
            ("verdict","1.3.1",victory),("rewards","1",resultScreen),("result","1.1",resultScreen)})
        {
            foreach(var game in games) game.Queue(kind,detail,state);
            var receipts=await Task.WhenAll(All());
            count++;
            check(receipts.Distinct().Count()==1 && receipts[0].Key.StartsWith($"script/{count+1}/{kind}.Forest@2.{detail}/") &&
                games.All(g=>g.Applied==count && g.Finished==count) && links.All(l=>l.Ready),
                $"{size} streams compare local evidence and retire {kind} {detail} once");
        }
        static State View(string state,string key) => State.Parse(state.Replace("TICK","40").Replace("ROLE","H")+"|1:p:40:"+key);
        const string arrival="Forest@2 W Hero 0 0 0 0 0 0 0 0 +TICK";
        const string travel="travel.Forest@1.Forest.Level.SpawnPoint.Generic.Dynamic";
        var loaded=View(arrival,travel);
        check(RoomEvidence.Prepared(loaded,loaded,"Forest@1") &&
            !RoomEvidence.Prepared(loaded,loaded,null) && !RoomEvidence.Prepared(loaded,loaded,"Forest@2") &&
            !RoomEvidence.Prepared(loaded,loaded,"Camp@1") &&
            !RoomEvidence.Prepared(loaded,View(arrival.Replace("Hero","Other"),travel),"Forest@1"),
            "reload requires a previous grant and matching fresh exploration");
        foreach(var bad in new[]{travel.Replace("1","3"),travel.Replace(".Forest.Level",".Camp.Level"),travel+".Extra"})
            check(!RoomEvidence.Prepared(View(arrival,bad),View(arrival,bad),"Forest@1"),"reject wrong reload receipt "+bad);
        var plan=new RoomPlan(2,PadLayout.Pair);
        var view=new RoomView(1,plan,()=>{});
        var gate=new RoomGate(plan,[view]);
        LinkStatus Decide(State s,string permission)
        {
            view.Status=new("live",10,Permission:permission);
            return gate.Decide(s,[s]);
        }
        var again=State.Parse(arrival.Replace("TICK","44"));
        check(Decide(State.Parse(again.Text.Replace("@2","@1")),"L1.44 ").Permission!=null &&
            Decide(loaded,"X1.40.c ").Permission!=null && Decide(loaded,"X1.40.c ").Permission!=null &&
            Decide(again,"L2.44 ").Permission==null && gate.Flags==0,
            "travel readbacks repeat but cannot restore control before arrival");
        var wrongNext=State.Parse(again.Text+"|2:p:44:zone.Forest@2.Other");
        check(Decide(wrongNext,"X2.44.c ").Phase=="conflict" && gate.Failed &&
            Decide(again,"L2.44 ").Permission==null,"an unrelated next event cannot release reload");
        var final=View(victory,"verdict.Forest@2.1.3.1");
        string expected=RoomEvidence.Identity(final,true,2);
        check(expected!=RoomEvidence.Identity(View(victory.Replace("010","011"),final.Script!.Key),true,2),
            "one changed critical result changes room evidence even with the same event key");
        foreach(var wrong in new[]{("menu","bogus"),("forced","1.1.2.skill.Bad.0.1"),("grade","test"),("pick","test"),
            ("jump","test"),("verdict","1.2.1"),("fault","test"),("rewards","2"),("battle","1")})
        {
            try { RoomEvidence.Identity(View(victory,wrong.Item1+".Forest@2."+wrong.Item2),true,2); }
            catch(InvalidDataException) { continue; }
            throw new InvalidDataException("Missing specialized script evidence");
        }
        var changed=final;
        var script=new RoomScript(()=>changed,order=>{ if(order!=null) throw new Exception("Unexpected commit"); });
        string approved=script.Prepare(true,1,2);
        var ticket=new RoomDecision(Guid.NewGuid(),2,1,1,approved);
        if (!await script.Confirm(ticket,RoomPhase.Proposed,ct)) throw new Exception("Lost evidence");
        changed=View(victory.Replace("010","011"),final.Script.Key);
        bool stopped=false;
        try { await script.Confirm(ticket,RoomPhase.Applied,ct); }
        catch(InvalidDataException) { stopped=true; }
        check(stopped,"the game cannot commit after a silent change in damage history");
    }
}

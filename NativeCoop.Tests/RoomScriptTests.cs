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
                function sample(order)
                    stamp=stamp+1
                    local n,t,op=order:match("^X(%d+)%.(%d+)%.([cdvr]) $")
                    tx.step({command=n and {serial=tonumber(n),tick=tonumber(t),op=op}},stamp)
                    assert(not tx.failed())
                    return "Forest@2 W Hero 0 0 0 0 0 0 0 0 +"..stamp..tx.wire(stamp),applied,finished
                end
                """);
            Script=new(Read,s=>command=s);
        }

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
        foreach(string kind in new[]{"menu","forced","grade","pick","jump","verdict","fault"})
        {
            try { RoomScript.Identity(new(1,'p',1,kind+".Forest@2.test")); }
            catch(InvalidDataException) { continue; }
            throw new InvalidDataException("Missing specialized script evidence");
        }
    }
}

using MoonSharp.Interpreter;
using NativeCoop;

internal static class TransitionTests
{
    public static void Run(Action<bool,string> check,Action<Action,string> bad)
    {
        const string world="Forest@1 W Hero 0 0 0 0 0 0 0 0 +41";
        const string key="zone.Forest@1.Trigger_3";
        var state=State.Parse(world+"|1:p:41:"+key);
        var packet=new Packet(100,50,default,state);
        var trial=EncounterTests.Host;
        State Offer(string suffix)=>State.Parse(trial.Text+"|1:p:102:tower."+trial.MapKey+"."+suffix);
        check(!Transitions.Proposed(trial,'T') && !Transitions.Proposed(Offer("1.2.33"),'T') &&
            Transitions.Proposed(Offer("1.24.33"),'T') && !Transitions.Proposed(Offer("1.24.33"),'E') &&
            !Transitions.Proposed(state,'C'),"screen changes and unrelated queue heads cannot prepare guest interactions");
        foreach(int pads in new[]{0,1,2})
        {
            var sent=packet.Encode(pads,true);
            var read=Packet.Read(new MemoryStream(sent),default,pads,true).GetAwaiter().GetResult();
            check(read.State?.Wire==state.Wire && !state.Matches(state) && !State.Parse(world).Matches(state),
                "pending transition survives campaign transport without admitting controls "+pads);
        }
        bad(()=>packet.Encode(),"legacy protocol cannot carry a script");
        bad(()=>(packet with {Grant=41}).Encode(0,true),"pending event cannot carry a turn grant");
        foreach(var text in new[]{"1:p:40:map.a","0:p:41:map.a","1:r:41:map.a","01:p:41:map.a",
            "1:p:41:map.a|1:p:41:map.a","1:p:41:map.a/b","1:p:41:invoke.fn","1:p:41:map."+new string('x',385)})
            bad(()=>State.Parse(world+"|"+text),"malformed scripted receipt");
        var p=state.Script!;
        var h=new Transitions();
        var g=new Transitions();
        var c=p with {Phase='c',Tick=42};
        var d=p with {Phase='d',Tick=43};
        var v=p with {Phase='v',Tick=44};
        var next=p with {Serial=2,Tick=45};
        check(h.Step(true,p,null,0)==null && g.Step(false,p,p,0)==null &&
            h.Step(true,p,p,1)=="X1.41.c " && h.Step(true,p,p,252)==null &&
            g.Step(false,p,c,255)=="X1.41.d " && g.Step(false,d,c,256)==null &&
            h.Step(true,c,d,260)=="X1.42.v " && g.Step(false,d,v,280)=="X1.43.v " &&
            h.Step(true,v,v,300)=="X1.44.r " && h.Step(true,next,v,310)==null &&
            g.Step(false,v,next,320)=="X1.44.r " && h.Step(true,next,next,321)=="X2.45.c ",
            "duplicates do not refresh age and two queued events retire across a coalesced idle frame");
        foreach(var wrong in new[]{p with {Key="zone.Forest@1.Other"},p with {Tick=40},c,v,next,p with {Phase='x'}})
        {
            var stopped=new Transitions();
            stopped.Step(true,p,p,0);
            check(stopped.Step(true,p,wrong,1)==null && stopped.Failed && stopped.Step(true,p,p,2)==null,
                "transition conflicts latch even after a matching retransmission");
        }
        var guest=new Transitions();
        guest.Step(false,p,c,0);
        check(guest.Step(false,d,p with {Tick=44},1)==null && guest.Failed,
            "a newer sample cannot regress from committed to prepared");

        var lua=new Script();
        lua.Globals["tx"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","transitions.lua")));
        lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"BridgeFixture.lua")));
        lua.DoString("""
            hooks={}
            function StaticFindObject(path) return object(100,path) end
            function RegisterHook(path,callback) hooks[path:match(":(%w+)$")]=callback return 1,2 end
            function arg(val) return {get=function() return val end,set=function(_,x) val=x end} end
            function step(n,t,op,now) tx.step({command={serial=n,tick=t,op=op}},now or t+1) end
            function start(guest)
                tx.reset()
                tx.begin(pc,{map="Forest@1"},guest,1)
                tx.wire(1)
                step(1,1,guest and "d" or "c") step(1,2,"v") step(1,3,"r")
                assert(not tx.pending())
            end
            zone=object(8,"Zone_1")
            function zone:GetClass() return object(9,"Trigger_C") end
            calls=0
            function zone:TryExecuteGameActionOnOverlap()
                local eligible=arg(not invalid)
                hooks.ShouldExecuteGameActionOnOverlap(arg(self),eligible)
                if eligible:get() then
                    calls=calls+1
                    hooks.ChangeMapByName(nil,arg(fname("Camp")),arg({TagName=fname("West")}))
                end
            end
            """);
        void Lua(string code,string name)=>check(lua.DoString(code).Boolean,name);
        Lua("""
            start(true)
            zone:TryExecuteGameActionOnOverlap() zone:TryExecuteGameActionOnOverlap()
            assert(calls==0 and tx.wire(5)=="|2:p:5:zone.Forest@1.Trigger_C.Zone_1")
            step(2,4,"d") step(2,5,"c") step(3,5,"d") step(2,5,"d",12)
            assert(calls==0)
            step(2,12,"d") step(2,13,"d")
            assert(calls==1 and tx.wire(14):find("|2:d:",1,true))
            step(2,14,"v") step(2,15,"r")
            tx.leave()
            tx.begin(pc,{map="Camp@2"},true,17)
            assert(tx.wire(17)=="|3:p:17:travel.Forest@1.Camp.West")
            step(3,17,"d") step(3,18,"v") step(3,19,"r")
            return tx.wire(20)=="|4:p:20:map.Camp@2.arrive"
            ""","overlap predicate holds the parent, replays once and preserves nested travel evidence across worlds");
        Lua("""
            start(false)
            zone:TryExecuteGameActionOnOverlap()
            tx.wire(10) invalid=true
            step(2,10,"c") invalid=false step(2,11,"c")
            return calls==1 and tx.wire(12):find("|2:x:",1,true)==1
            ""","changed local eligibility cannot be forced by a valid commit or retried");
        Lua("""
            start(true)
            zone:TryExecuteGameActionOnOverlap() tx.wire(10)
            tx.leave() step(2,10,"d")
            return calls==1 and tx.wire(12):find("|2:x:",1,true)==1
            ""","uncommitted continuations cannot cross a world replacement");
        Lua("""
            start(false)
            local obj=object(24,"GameAction")
            function obj:GetClass() return object(25,"BP_GameActionInstance_Cinematic_C") end
            hooks.TriggerCinematic(nil,arg({Cinematic_LevelSequence_ID_91_4BF2F07945DDA6A45F872BB126F199C0=fname("CampIntro")}))
            hooks.ExecuteGameActionInternal(nil,arg(obj))
            assert(tx.wire(5)=="|2:p:5:cinema.Forest@1.CampIntro")
            step(2,5,"c") step(2,6,"v") step(2,7,"r")
            return tx.wire(8)=="|3:p:8:action.Forest@1.Cinematic"
            ""","nested cutscene and action receipts preserve local callback order");
        Lua("""
            start(true)
            tx.observe({mode="V",outcome="!1:2:040:1"})
            tx.observe({mode="W",outcome="!1:2:040:1"})
            assert(tx.wire(15)=="|2:p:15:result.Forest@1.1.1")
            tx.step(nil,616)
            return tx.wire(616):find("|2:x:",1,true)==1
            ""","result screen and return to world share one receipt with a bounded timeout");
    }
}

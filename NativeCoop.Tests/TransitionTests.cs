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
        check(h.Advance(true,p,null,0)==null && g.Advance(false,p,p,0)==null &&
            h.Advance(true,p,p,1)=="X1.41.c " && h.Advance(true,p,p,252)==null &&
            g.Advance(false,p,c,255)=="X1.41.d " && g.Advance(false,d,c,256)==null &&
            h.Advance(true,c,d,260)=="X1.42.v " && g.Advance(false,d,v,280)=="X1.43.v " &&
            h.Advance(true,v,v,300)=="X1.44.r " && h.Advance(true,next,v,310)==null &&
            g.Advance(false,v,next,320)=="X1.44.r " && h.Advance(true,next,next,321)=="X2.45.c ",
            "duplicates do not refresh age and two queued events retire across a coalesced idle frame");
        foreach(var wrong in new[]{p with {Key="zone.Forest@1.Other"},p with {Tick=40},c,v,next,p with {Phase='x'}})
        {
            var stopped=new Transitions();
            stopped.Advance(true,p,p,0);
            check(stopped.Advance(true,p,wrong,1)==null && stopped.Failed && stopped.Advance(true,p,p,2)==null,
                "transition conflicts latch even after a matching retransmission");
        }
        var guest=new Transitions();
        guest.Advance(false,p,c,0);
        check(guest.Advance(false,d,p with {Tick=44},1)==null && guest.Failed,
            "a newer sample cannot regress from committed to prepared");
        var lost=new Transitions();
        var idle=State.Parse(world);
        var loading=State.Parse("Forest@1 M loading");
        lost.Step(true,state,state,0);
        check(lost.Pending && lost.Step(true,loading,loading,1)==null && !lost.Failed &&
            lost.Step(true,idle,idle,2)==null && lost.Failed && lost.Pending,
            "loading is a stutter and two missing heads cannot reopen a turn");
        State Win(char phase,int tick,string mode="verdict.1",string outcome="!1:4:AF1:1") =>
            State.Parse($"Forest@1 V {tick} {mode} {outcome}|1:{phase}:{tick}:verdict.Forest@1.1.4.1");
        var ready=Win('p',2);
        var commit=Win('c',3);
        var rolled=Win('c',4,"result.1");
        var pending=new Transitions();
        var client=new Transitions();
        check(pending.Step(true,ready,ready,1)=="X1.2.c " &&
            client.Step(false,ready,ready,2)==null &&
            client.Step(false,ready,rolled,3)=="X1.2.d " &&
            pending.Step(true,commit,Win('d',3),4)=="X1.3.v ",
            "guest may see host result panel after missing the first committed sample");
        foreach(var stale in new[]{Win('p',2,"result.1"),Win('p',2,outcome:"!1:5:AF1:1"),
                Win('p',2,outcome:"!1:4:AF0:1"),Win('p',2,outcome:"!2:4:AF1:1")})
        {
            var denied=new Transitions();
            check(denied.Step(true,ready,stale,1)==null && denied.Failed,
                "a verdict key alone cannot admit a different turn, encounter, critical flag or screen");
        }
        var noEvidence=new Transitions();
        check(noEvidence.Step(false,ready,State.Parse(world+"|1:c:41:verdict.Forest@1.1.4.1"),1)==null &&
            !noEvidence.Failed && noEvidence.Step(false,ready,Win('c',42,"result.1","!1:4:AF0:1"),2)==null &&
            noEvidence.Failed,"a host commit must still carry matching outcome evidence");
        bad(()=>Win('p',1,outcome:"!1:4:AF1:2"),"a defeat cannot stand in for a victory");
        var quiet=State.Parse(ready.Text);
        check(!quiet.Matches(quiet),"a held victory cannot grant controls even without a queue header");
        var interaction=State.Parse(world+"|1:p:41:interact.Forest@1.Trigger_C.Zone_1");
        State Return(int tick,bool line,char? phase=null,string hits="AF1")
        {
            var sample=line ? $"Tower@1 V {tick} dialogue.towerreturn !1:4:{hits}:1" :
                $"Tower@1 W Hero 0 0 0 0 0 0 0 0 !1:4:{hits}:1 +{tick}";
            return State.Parse(sample+(phase==null?"":$"|1:{phase}:{tick}:towerexit.Tower@1.1.0.25.1"));
        }
        var ending=new Transitions();
        check(ending.Step(false,Return(5,true),Return(8,false,'p'),1)=="J1.1.5 " &&
            ending.Step(false,Return(6,true,'p'),Return(9,false,'c'),2)=="X1.6.d " &&
            new Transitions().Step(false,Return(6,true),Return(8,false,'p',"AF0"),0)==null &&
            new Transitions().Step(true,Return(5,true,'p'),Return(6,true,'p'),0)==null &&
            new Transitions().Step(true,Return(5,false,'p'),Return(6,true,'p'),0)=="X1.5.c ",
            "tower dialogue follows a matched host return to exploration, never a different outcome or another line");
        var gate=new Transitions();
        check(gate.Step(false,idle,interaction,0)=="J1.1.41 " &&
            gate.Step(false,idle,interaction,251)==null &&
            new Transitions().Step(true,idle,interaction,0)==null &&
            new Transitions().Step(false,State.Parse(world.Replace("@1","@2")),interaction,0)==null &&
            new Transitions().Step(false,idle,state,0)==null,
            "a fresh host intent invites one local check without sending a zone name or Lua target");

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
            local original=require
            installed=0 released=0
            function require(k)
                if k~="UEHelpers" then return original(k) end
                local api=original(k).GetGameplayStatics()
                function api:SetGamePaused(w,on)
                    assert(w==world)
                    if on then installed=installed+1 else released=released+1 end
                    paused=on
                end
                return {GetGameplayStatics=function() return api end}
            end
            bm=pc.AC_jRPG_BattleManager
            function bm:GetBattleEndState() return self.status end
            function fight(guest)
                start(guest)
                installed,released,paused=0,0,false
                bm.status,bm.PendingResurrects=1,{}
                tx.observe({mode="B",combat={encounter=1}})
                assert(tx.wire(5)=="|2:p:5:battle.Forest@1.1")
                step(2,5,guest and "d" or "c") step(2,6,"v") step(2,7,"r")
            end
            function attempt()
                hooks.PreStopBattleSystems(arg(bm))
                tx.observe({mode="V",screen="verdict.1",outcome="!1:4:AF1:1"})
            end
            function pc:IsInBattleBeginTransition() return false end
            function prompt(id)
                local z=object(id,"Zone_"..id)
                function z:GetClass() return object(950,"Trigger_C") end
                function z:IsOverlappingActor(a) return a==pawn and not self.gone end
                function z:allowed()
                    local out=arg(not self.invalid)
                    hooks.ShouldExecuteGameActionOnInteract(arg(self),out)
                    return out:get()
                end
                function z:TryRegisterInteract()
                    if self:allowed() then prompts=prompts+1 end
                    hooks.TryRegisterInteract(arg(self))
                end
                function z:ExecuteGameActionOnInteract()
                    if self:allowed() then invoked=invoked+1 end
                    hooks.ExecuteGameActionOnInteract(arg(self))
                end
                function z:OnInteractionRequested(person,instant)
                    assert(person==pawn and not instant)
                    self:ExecuteGameActionOnInteract()
                    sounds=sounds+1
                end
                z:TryRegisterInteract()
                return z
            end
            function zoneTest(guest)
                start(guest)
                tx.observe({mode="W"})
                invoked,sounds,prompts=0,0,0
                interactZone=prompt(101)
                assert(prompts==0)
                tx.step(nil,6)
                assert(prompts==1 and not tx.pending())
            end
            function prepare(load,serial,tick)
                tx.step({interact={load=load,serial=serial,tick=tick}},10)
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
            fight(false)
            local f={mode="B",round=3,action="choose:Monoco:-:0",combat={encounter=1,cue=":t1:-"}}
            tx.turn(f,true,10) tx.turn(f,true,11)
            assert(paused and tx.turnHeld() and installed==1 and released==0)
            tx.turn(f,false,12)
            assert(not paused and not tx.turnHeld() and released==1)
            tx.turn(f,true,13)
            assert(installed==1)
            f.round=4
            tx.turn(f,true,14)
            assert(tx.turnHeld() and installed==2)
            f.action="act:Monoco:Lancelier:0" f.combat.cue=":q1:-"
            tx.turn(f,false,15)
            assert(tx.failed() and paused and released==1)
            tx.reset()
            return not paused and released==2
            ""","a new player turn waits for admission and cannot skip ahead through a physical input");
        Lua("""
            fight(true)
            local f={round=2,action="act:Enemy:Combo:0",combat={encounter=1,cue=":s1:-"}}
            tx.turn(f,true,11)
            f.combat.cue=":q2:-" tx.turn(f,true,12)
            f.action="choose:Hero:-:0" f.combat.cue=":t1:-" tx.turn(f,false,13)
            tx.turn(f,true,14)
            return installed==0 and not tx.failed()
            ""","defense, attack QTEs and admitted turns never install the turn pause");
        Lua("""
            fight(false)
            tx.freeze() tx.freeze()
            assert(tx.failed() and installed==1 and paused and released==0)
            tx.reset()
            assert(released==1 and not paused)
            start(true) paused=true tx.freeze() tx.reset()
            return paused and released==1 and installed==1
            ""","terminal disagreement holds game time once and never borrows another pause");
        Lua("""
            zoneTest(false)
            interactZone:OnInteractionRequested(pawn,false)
            assert(invoked==0 and sounds==1 and tx.wire(8)=="|2:p:8:interact.Forest@1.Trigger_C.Zone_101")
            step(2,8,"d") assert(invoked==0)
            step(2,9,"c") step(2,10,"c")
            return invoked==1 and sounds==1 and prompts==1
            ""","host registration stays local and commit repeats only the inner action once");
        Lua("""
            zoneTest(true)
            prepare(2,2,9) prepare(1,1,9) prepare(1,2,3) prepare(1,2,10)
            assert(not tx.pending())
            prepare(1,2,9)
            assert(invoked==0 and sounds==0 and tx.wire(10)=="|2:p:10:interact.Forest@1.Trigger_C.Zone_101")
            step(2,10,"c") assert(invoked==0)
            step(2,11,"d") step(2,12,"d")
            return invoked==1 and sounds==1 and prompts==1
            ""","guest independently finds a unique local prompt for a fresh offer and waits for commit");
        Lua("""
            zoneTest(true)
            interactZone:OnInteractionRequested(pawn,false)
            assert(not tx.pending() and invoked==0)
            prepare(1,2,9) tx.wire(10) step(2,10,"d")
            return invoked==1 and sounds==1
            ""","a simultaneous guest button cannot start an action or duplicate its outer interaction");
        Lua("""
            zoneTest(true)
            local other=prompt(102)
            prepare(1,2,9) assert(not tx.pending() and prompts==2)
            other.gone=true prepare(1,2,9)
            tx.wire(10) interactZone.gone=true step(2,10,"d")
            return invoked==0 and tx.wire(11):find("|2:x:",1,true)==1
            ""","ambiguous local zones stay idle and leaving a prepared zone invalidates the action");
        Lua("""
            zoneTest(false)
            interactZone:OnInteractionRequested(pawn,false)
            tx.wire(8) interactZone.invalid=true step(2,8,"c")
            return invoked==0 and tx.wire(9):find("|2:x:",1,true)==1
            ""","engine eligibility is rechecked after the wait");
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
        Lua("""
            for _,guest in ipairs({true,false}) do
                fight(guest)
                attempt() attempt()
                assert(installed==1 and paused and tx.holding() and
                    tx.wire(10)=="|3:p:10:verdict.Forest@1.1.4.1")
                step(3,10,guest and "c" or "d") step(3,10,"v")
                assert(paused and released==0)
                step(3,11,guest and "d" or "c") step(3,11,guest and "d" or "c")
                assert(released==1 and not paused and not tx.holding() and tx.reportingVictory())
                tx.observe({mode="V",screen="verdict.1",outcome="!1:4:AF1:1"})
                hooks.RollBattleRewards(arg(bm))
                assert(not tx.reportingVictory())
                tx.observe({mode="V",screen="result.1",outcome="!1:4:AF1:1"})
                step(3,12,"v") step(3,13,"r")
                assert(tx.wire(14)=="|4:p:14:rewards.Forest@1.1")
                step(4,14,guest and "d" or "c") step(4,15,"v") step(4,16,"r")
                assert(tx.wire(17)=="|5:p:17:result.Forest@1.1.1")
            end
            return true
            ""","both roles hold once, release once and retain reward and result receipts including hex damage");
        Lua("""
            fight(true) attempt() tx.wire(9)
            bm.PendingResurrects={actor} step(3,9,"d")
            assert(paused and tx.wire(10):find("|3:x:",1,true))
            tx.reset() tx.reset()
            return not paused and released==1
            ""","a pending revival invalidates admission and disconnect releases our pause once");
        Lua("""
            fight(false) hooks.PreStopBattleSystems(arg(bm))
            hooks.RollBattleRewards(arg(bm))
            assert(paused and tx.wire(9):find("|3:x:",1,true))
            tx.reset()
            return released==1
            ""","synchronous reward path stops the stream instead of pretending a pause vetoed it");
        Lua("""
            fight(true) paused=true hooks.PreStopBattleSystems(arg(bm)) tx.reset()
            return installed==0 and released==0 and paused
            ""","never claim or clear a preexisting pause");
        Lua("""
            fight(true)
            hooks.PreStopBattleSystems(arg(object(203,"other")))
            for _,state in ipairs({0,2,3}) do bm.status=state hooks.PreStopBattleSystems(arg(bm)) end
            return not tx.pending() and not paused and installed==0
            ""","unrelated managers, reserve team, defeat and escape never trigger the victory hold");
        Lua("""
            fight(false) attempt() tx.wire(10)
            tx.observe({mode="V",screen="verdict.1",outcome="!1:4:AF0:1"})
            step(3,10,"c")
            return paused and tx.wire(11):find("|3:x:",1,true)==1
            ""","new damage observations invalidate a pending verdict");
    }
}

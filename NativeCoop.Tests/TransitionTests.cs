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
        var portal=p with {Key="portal.Forest@1.4_Camp.4_West"};
        foreach(string detail in new[]{"portal.Forest@2.4_Camp.4_West","portal.Forest@1.4_Camp.4_East"})
        {
            var pair=new Transitions();
            check(pair.Advance(true,portal,portal with {Key=detail},0)==null && pair.Failed &&
                pair.FirstConflict=="Map portal 1 after 0 verified","portal load and spawn must match before commitment");
        }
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
        foreach(var label in new[]{"rewards","pick","grade"})
        {
            var held=new Transitions();
            held.Advance(true,p,p,1);
            held.Advance(true,c,d,2);
            held.Advance(true,v,v,3);
            var start=next with {Key=$"{label}.Forest@1.1.1"};
            var wrong=start with {Key=$"{label}.Forest@1.1.2"};
            held.Advance(true,start,wrong,4);
            string expected=label switch {"rewards"=>"Rewards","pick"=>"Attack target",_=>"QTE"};
            check(held.Failed && held.Verified==1 && held.FirstConflict==$"{expected} 2 after 1 verified" &&
                held.Advance(true,start,start,10)==null && held.Advance(true,null,null,900)==null &&
                Lobby.ConnectionNote(new("scriptError",30,FirstConflict:held.FirstConflict)).Contains(expected),
                "first divergent "+label+" remains visible after retransmit, silence and matching screens");
        }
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
        lua.Globals["rolls"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","rolls.lua")));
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
            function portalTest(guest,allowed)
                start(guest)
                pc.Pawn=pawn
                gate=object(301,"Path_4")
                gate.LevelDestination={DataTable=object(302,"Levels"),RowName=fname("Camp")}
                gate.DestinationSpawnPointTag={TagName=fname("West.Main")}
                gate.ReturnSpawnPointTag={TagName=fname("Forest")}
                gate.ConditionToEnterLevel={}
                gate.GameActionOnConditionFailed={GameActionInline=object(303,"Failed")}
                gate.allowed,gate.fallback,gate.writes,gate.failures=allowed,true,0,0
                function gate:GetClass() return object(304,"BP_jRPG_MapTeleportPoint_C") end
                function gate:IsOverlappingActor(who) return who==pc.Pawn and not self.gone end
                function gate:ProcessChangeMap()
                    local out=arg(self.allowed)
                    hooks.CheckOptionalCondition(nil,nil,arg(self),out)
                    if out:get() then
                        self.writes=self.writes+1
                        hooks.ChangeMapByName(nil,arg(self.LevelDestination.RowName),arg(self.DestinationSpawnPointTag))
                    else
                        local valid=arg(self.fallback)
                        hooks.IsValidGameActionWrapper(nil,nil,arg(self),valid)
                        if valid:get() then self.failures=self.failures+1 end
                    end
                end
                gate:ProcessChangeMap() gate:ProcessChangeMap()
                assert(gate.writes==0 and gate.failures==0 and tx.wire(5):find("|2:p:5:portal.Forest@1.",1,true)==1)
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
        CombatChoices(lua,check);
        Lua("""
            for _,guest in ipairs({false,true}) do
                portalTest(guest,true)
                step(2,5,guest and "c" or "d")
                assert(gate.writes==0)
                local approve=guest and "d" or "c"
                step(2,5,approve) step(2,6,approve)
                assert(gate.writes==1 and gate.failures==0 and not tx.failed())
                tx.leave()
                tx.begin(pc,{map="Camp@2"},guest,9)
                step(2,9,approve) step(2,10,"v") step(2,11,"r")
                assert(tx.wire(12)=="|3:p:12:travel.Forest@1.Camp.West.Main")
                step(3,12,approve) step(3,13,"v") step(3,14,"r")
                assert(gate.writes==1 and tx.wire(15)=="|4:p:15:map.Camp@2.arrive")
            end
            return true
            ""","map teleport holds both branches before area writes and preserves nested travel through arrival");
        Lua("""
            portalTest(true,false)
            step(2,5,"d") step(2,6,"d")
            assert(not tx.failed() and gate.failures==1 and gate.writes==0)
            portalTest(false,false)
            gate.fallback=false
            step(2,5,"c")
            return tx.failed() and gate.failures==0 and gate.writes==0
            ""","only an agreed negative portal decision can dispatch the original failure wrapper once");
        Lua("""
            for i=1,6 do
                portalTest(true,true)
                if i==1 then gate.gone=true
                elseif i==2 then gate.allowed=false
                elseif i==3 then gate.LevelDestination.RowName=fname("Changed")
                elseif i==4 then gate.DestinationSpawnPointTag.TagName=fname("Changed")
                elseif i==5 then gate.ReturnSpawnPointTag.TagName=fname("Changed")
                else tx.leave() tx.begin(pc,{map="Other@2"},true,6) end
                step(2,5,"d")
                assert(tx.failed() and gate.writes==0 and gate.failures==0)
            end
            return true
            ""","departed, ineligible, retargeted and previous-world portals cannot consume an old release");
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
            for _,guest in ipairs({true,false}) do
                for interrupted=1,4 do
                    start(guest)
                    local applied,finished=0,0
                    tx.request("zone","Forest",function() applied=applied+1 end,function() finished=finished+1 end)
                    local tick=5
                    for i,op in ipairs({guest and "d" or "c","v","r"}) do
                        assert(tx.wire(tick)~="")
                        if interrupted==i then
                            for j=1,16 do tx.step(nil,tick+j) end
                            local old=tx.wire(tick+16)
                            step(2,tick,op,tick+17)
                            assert(old==tx.wire(tick+16))
                            tick=tick+18
                        end
                        -- Lose the acknowledgment of the first command.
                        -- A replay with the original timestamp is idempotent.
                        step(2,tick,op) step(2,tick,op,tick+2)
                        tick=tick+3
                    end
                    if interrupted==4 then
                        for j=1,16 do tx.step(nil,tick+j) end
                        step(2,tick+16,"r",tick+17)
                    end
                    assert(applied==1 and finished==1 and not tx.pending() and not tx.failed())
                    tx.request("zone","Next",function() applied=applied+1 end)
                    tx.wire(tick+20)
                    step(2,tick+20,guest and "d" or "c")
                    assert(applied==1 and tx.pending() and not tx.failed())
                end
            end
            tx.reset()
            return true
            ""","both roles tolerate a lost acknowledgment or 16 silent polls at preparation, commit, verification and retirement");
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

    static void CombatChoices(Script lua,Action<bool,string> check)
    {
        const string pick="pick.Forest@1.1.4.2.5.Recovery.1";
        State Choice(bool host,string? key=null,char phase='p',int tick=14)
            => State.Parse($"Forest@1 B 4 choose:Verso:-:0 !{(host?'H':'G')}:1:{tick}:ep:aa:00:-:-:-:-:t1:- Boss:30:1:0:1 Verso:70:3:1:1"+
                (key==null?"":$"|1:{phase}:{tick}:{key}"));
        State Grade(bool host,string reactions,string? key=null,int seat=2,int tick=18)
            => State.Parse($"Forest@1 B 4 act:Verso:Recovery:0 !{(host?'H':'G')}:1:{tick}:ep:aa:00:1:-:-:-:q{seat}:{reactions}:a{(host?"11.12":"12.11")} Boss:30:1:0:1 Verso:70:3:1:1"+
                (key==null?"":$"|1:p:{tick}:{key}"));
        string? Decide(bool host, State local, State remote,PadLayout? layout=null)=>
            new Transitions().Step(host,local,remote,0,layout??PadLayout.Pair);
        check(Decide(false,Choice(false),Choice(true,pick))=="K1.1.14 " &&
            Decide(true,Choice(true),Choice(false,pick))==null &&
            Decide(true,Choice(true,pick),Choice(false,pick))=="X1.14.c " &&
            Decide(false,Choice(false,pick),Choice(true,pick,'c'))=="X1.14.d ",
            "only P1 can propose a local selection and both replies require the same targets");
        foreach (var wrong in new[]{"1.4.2.5.Recovery.0","1.4.2.5.Recovery.3","1.4.2.5.None.1",
            "1.3.2.5.Recovery.1","1.4.1.5.Recovery.1","1.4.2.5.Recovery.01"})
        {
            string key="pick.Forest@1."+wrong;
            check(Decide(true,Choice(true,key),Choice(false,key))==null,"reject invalid selection "+wrong);
        }
        var denied=new Transitions();
        State Forced(bool host,string key,char phase='p',string life="aa") =>
            State.Parse($"Forest@1 B 4 act:Verso:-:0 !{(host?'H':'G')}:1:14:ep:{life}:00:-:-:-:- Boss:{(life[0]=='d'?0:30)}:1:0:1 Verso:70:3:1:1|1:{phase}:14:forced.Forest@1.1.4."+key);
        foreach (string body in new[]{"2.e.1","2.p.2","2.skill.Recovery_C.0","2.skill.Heal_C.1.2.1"})
            check(Decide(true,Forced(true,body),Forced(false,body))=="X1.14.c " &&
                Decide(false,Forced(false,body),Forced(true,body,'c'))=="X1.14.d " &&
                Decide(true,Forced(true,body),Forced(false,body+".1"))==null,
                "forced decision binds both roles, actor, team and ordered targets "+body);
        foreach (string body in new[]{"1.e.1","2.p.1","2.e.2","2.e.01","2.e.3","2.e.1.1","2.skill.None.0",
            "2.skill.Heal.2.2","2.skill.Heal.0.0","2.skill.Heal.0.3","2.skill.Heal.0"+new string('1',100)})
            check(Decide(true,Forced(true,body),Forced(false,body))==null,"reject invalid forced decision "+body);
        check(Decide(true,Forced(true,"2.e.1",life:"da"),Forced(false,"2.e.1",life:"da"))==null &&
            Decide(true,Choice(true,"forced.Forest@1.1.4.2.e.1"),Choice(false,"forced.Forest@1.1.4.2.e.1"))==null,
            "no auto-targeting a KO or authorizing a forced action from a normal menu");
        check(denied.Step(true,Choice(true,pick),Choice(false,pick+".2"),0,PadLayout.Pair)==null && denied.Failed,
            "an extra selected target cannot execute on either machine");
        foreach (bool ownerHost in new[]{true,false})
        foreach (var token in new[]{"p0","s0","f0","m0"})
        {
            int seat=ownerHost?1:2;
            string key=$"grade.Forest@1.1.4.11.12.{seat}.2.{token}";
            string observed=token=="m0"?"s1":"s1,"+token;
            State owner=Grade(ownerHost,observed,key,seat);
            State follower=Grade(!ownerHost,"s1",null,seat);
            check(Decide(!ownerHost,follower,owner)==$"Q1.1.18.11.12.2.{token} " &&
                Decide(!ownerHost,Grade(!ownerHost,"-",null,seat),owner)==null &&
                Decide(!ownerHost,follower,Grade(ownerHost,observed,key.Replace("11.12","11.14"),seat))==null &&
                Decide(!ownerHost,follower,Grade(ownerHost,observed+",p2",key,seat))==null &&
                Decide(true,Grade(true,ownerHost?observed:"s1",key,seat),Grade(false,ownerHost?"s1":observed,key,seat))=="X1.18.c ",
                $"seat {seat} exports only the bound next QTE grade {token}");
        }
        const string guestGrade="grade.Forest@1.1.4.11.12.2.1.p0";
        var held=new Pads(new RemotePlay.PadState(1,0,0,0,0,0,0));
        check(CampaignControls.Filter(PadLayout.Pair,false,Grade(false,"-"),held,true)==default &&
            CampaignControls.Filter(PadLayout.Pair,true,Grade(true,"-",seat:1),held,true)==default,
            "a bound attack exchanges grades without sending another copy of the button press");
        check(Decide(true,Grade(true,"-"),Grade(false,"p0",guestGrade),PadLayout.TwoHost)==null &&
            Decide(true,Grade(true,"-"),Grade(false,"s0",guestGrade))==null,
            "a guest cannot grant Perfect for a host seat or relabel an ordinary success");
        lua.Globals["menu"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","menu.lua")));
        lua.Globals["battle"]=lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","battle.lua")));
        lua.DoString("""
            function beginChoice(guest)
                fight(guest)
                calls=0 pc.fight=true bm.CurrentCharacter=actor bm.TurnCount=4
                actor.CurrentBattleSkill=nil
                bm.SelectedAction=5 bm.SelectedSecondaryAction=fname("Recovery")
                local boss=object(201,"Boss")
                boss.CanBeTargeted=true
                t=object(202,"Targets")
                t["TargetingEnabled?"]=true t.IsPretargeting=false
                t.TargetedCharacters={boss}
                function t.TargetedCharacters:ForEach(fn) fn(1,arg(self[1])) end
                function bm:GetTargetingManager() return t end
                function t:ConfirmTarget()
                    local out=arg(not self.refuse)
                    hooks.ValidateTargetCandidates(arg(self),nil,out)
                    if out:get() then calls=calls+1 end
                end
                selection={round=4,action="choose:Verso:-:0",combat={encounter=1,cue=":t1:-",
                    active={object=actor},byAddress={[201]=1,[8]=2},kinds={"e","p"},life={"a","a"}}}
                tx.turn(selection,false,10)
            end
            function proposal(s,guest)
                local page=guest and "campaignjoin join" or "campaignhost host"
                lobby="1000 0123456789abcdef0123456789abcdef 1 "..page..
                    " D1.1.2.0 S12345678 "..s.." W0.0.0 R121/Room/Host/Guest|Live\n"
                return menu.read("").defense
            end
            function beginForced(guest,team,allow)
                fight(guest)
                pc.fight=true bm.CurrentCharacter=actor bm.TurnCount=4
                bm.CurrentTurn_CanChooseAction=false
                actor.CurrentBattleSkill=nil
                local boss,other=object(201,"Boss"),object(202,"Other")
                local function array(...)
                    local list={...}
                    function list:ForEach(cb)
                        for i=1,#self do
                            local val=arg(self[i])
                            cb(i,val)
                            self[i]=val:get()
                        end
                    end
                    return list
                end
                forcedFrame={round=4,action="act:Verso:-:0",actors={Boss={object=boss},Other={object=other},Verso={object=actor}},
                    combat={encounter=1,active={object=actor},ids={"Boss","Other","Verso"},byAddress={[201]=1,[202]=2,[8]=3},
                        kinds={"e","e","p"},life={"a","a","a"}}}
                queued=object(305,"Recovery_7")
                function queued:GetClass() return object(306,"Recovery_C") end
                function queued:GetForcedSkillPreviousTargets() return self.previous end
                function queued:DoesForcedSkillAllowPlayerChoice() return self.allow end
                queued.previous,queued.allow=guest and {other,boss} or array(other,boss),allow
                stats.ForcedSkillOnNextTurn=allow~=nil and queued or nil
                attacks,skills,choices=0,0,0
                teamNow=team
                function stats:HasForcedAutoAttack()
                    local value=hooks.HasForcedAutoAttack(arg(self))
                    if value~=nil then return value end
                    return teamNow~=nil
                end
                function bm:OnPlayerCharacterTurnStart()
                    local auto=arg(stats:HasForcedAutoAttack())
                    local side=arg(teamNow)
                    if auto:get() then hooks.GetTeam(arg(stats),side) end
                    if auto:get() and (side:get()==1 or side:get()==2) then
                        local heroes=side:get()==1
                        local list=heroes and array(actor) or guest and array(other,boss) or array(boss,other)
                        local fn=heroes and hooks.GetAllAliveHeroes or hooks.GetAllAliveEnemies
                        fn(nil,arg(self),arg(list))
                        -- The native index is arbitrary, even with a different local order.
                        chosen=list[guest and #list or 1]:GetAddress()
                        for i=1,#list do assert(list[i]:GetAddress()==chosen) end
                        attacks=attacks+1
                    else
                        local q=stats.ForcedSkillOnNextTurn
                        if q then
                            stats.ForcedSkillOnNextTurn=nil
                            skills=skills+1
                        end
                        local prevent=arg(q~=nil and not q.allow)
                        hooks.TryProcessForcedSkill(arg(stats),prevent)
                        if not prevent:get() then choices=choices+1 end
                    end
                    hooks.OnPlayerCharacterTurnStart(arg(self))
                end
                bm:OnPlayerCharacterTurnStart()
                function advanceForced(n,op,seed)
                    tx.turn(forcedFrame,true,n)
                    tx.step({seed=seed or 701,command={serial=3,tick=n-1,op=op}},n)
                    return tx.wire(n)
                end
            end
            function sequenceTime(t,time,deadline,action)
                t.NextBattleSequenceActionTime=deadline
                t.CurrentBattleSequenceTimeline={ForEach=function(_,cb)
                    cb(arg(deadline),arg({ActionType_7_0B741BF041C3787D2F89AEB5282B2A8B=action}))
                end}
                local out=arg(time)
                hooks.GetCurrentBattleSequenceTime(arg(t),out)
                return out:get()
            end
            function beginGrade(guest,owner,early)
                fight(guest)
                plays=0
                bm.CurrentCharacter=actor bm.TurnCount=4 actor.CurrentBattleSkill=object(55,"Recovery")
                tl=object(56,"Timeline")
                tl.TrackIndex=0 tl.BattleCharacter=actor tl.CanGetInput=true
                if early then
                    tl.NextBattleSequenceActionTime=0.05
                    hooks.VerifyBattleSequenceActionChange(arg(tl),arg(1),arg(0))
                    hooks.QueueNextBattleSequenceKeyframe(arg(tl))
                    assert(sequenceTime(tl,0.04,0.05,1)==0.04 and sequenceTime(tl,0.05,0.05,1)<0.05,message)
                    if early=="change" then
                        actor.CurrentBattleSkill=object(130,"Other")
                        assert(sequenceTime(tl,0.1,0.05,1)<0.05)
                        return
                    end
                end
                function bm:GetOwner() return pc end
                battle.release()
                local party={{CharacterHardcodedName_2_2A63D4C5433428900D69748563F50580=fname("Lune")}}
                function party:ForEach(cb) cb(1,arg(self[1])) end
                local function instance() return {CurrentParty=party} end
                local pad=object(205,"pad")
                function pad:GetClass() return object(206,"CoopController_C") end
                pad.ModActor=object(207,"mod")
                local cfg=object(208,"config")
                pad.ModActor.CoopConfig=cfg
                cfg.Character1Assignment,cfg.Character2Assignment,cfg.Character3Assignment=0,0,0
                local settings={campaign=true,host=not guest,hosts=1,total=2,lead=0,seat=1,
                    slots=guest==owner and "211" or "121"}
                local frame={action="act:Lune:Recovery:0",round=4,skill=actor.CurrentBattleSkill,
                    combat={ids={"Lune"},header="",source={object=actor,index=1,stats=stats}}}
                battle.controls(frame,settings,function() return pad end,14,instance)
                attack=frame.combat.attack
                assert(attack and attack.localSeat==owner)
                attack.windup={phase="a",start=guest and 12 or 11,peer=guest and 11 or 12}
                tx.turn(frame,false,14)
                function observed(code)
                    hooks.OnSkillComboAction(arg(bm),arg(code~="f"),arg(0),arg(code=="p"))
                    assert(attack.hits[1]==code.."0" and not attack.invalid)
                end
                if early then
                    attack.windup.phase="w"
                    assert(sequenceTime(tl,0.1,0.05,1)<0.05)
                    attack.windup.phase="a"
                    assert(sequenceTime(tl,0.1,0.05,1)==0.1)
                end
                function tl:StopAllowSkillCombo() self.IsInSkillComboWindow=false end
                actor["Try Activate Skill Combo"]=function(self)
                    assert(self==actor and tl.CanGetInput)
                    plays=plays+1
                    if not tl.IsInSkillComboWindow then observed("f") return end
                    tl.IsSkillComboSuccessful=true
                    local precise=arg(not wanted)
                    if guest then
                        local value=hooks.IsInPerfectWindow(arg(tl))
                        assert(type(value)=="boolean")
                        precise:set(value)
                    else hooks.IsInPerfectWindow(arg(tl),precise) end
                    tl.IsSkillComboPerfect=precise:get()
                    observed(precise:get() and "p" or "s")
                end
                hooks.OnSkillComboWindowPreReached(arg(tl))
                tl.IsInSkillComboWindow=true
                hooks.OnSkillComboWindowStartReached(arg(tl))
            end
            """);
        void Lua(string code,string name)
        {
            try { check(lua.DoString(code).Boolean,name); }
            catch (ScriptRuntimeException e) { throw new InvalidOperationException($"{name} - {e.DecoratedMessage}",e); }
        }
        Lua("""
            local agreed
            for _,guest in ipairs({false,true}) do
                for _,team in ipairs({1,2}) do
                    beginForced(guest,team,true)
                    assert(attacks==0 and choices==0 and skills==0 and tx.forcedHeld() and stats.ForcedSkillOnNextTurn==queued,message)
                    local key=advanceForced(10)
                    assert(key:find("|3:p:10:forced.Forest@1.1.4.3."..(team==1 and "p.3" or "e."),1,true),message)
                    advanceForced(11,guest and "d" or "c")
                    assert(attacks==0 and paused)
                    advanceForced(12,"v") advanceForced(13,"v")
                    assert(attacks==1 and skills==0 and choices==0 and not paused and not tx.failed(),message)
                    assert(stats.ForcedSkillOnNextTurn==queued)
                    if team==1 then assert(chosen==8)
                    elseif not guest then agreed=chosen else assert(chosen==agreed) end
                end
                for _,allow in ipairs({false,true}) do
                    beginForced(guest,nil,allow)
                    assert(stats.ForcedSkillOnNextTurn==queued and skills==0 and choices==0 and paused,message)
                    assert(advanceForced(10)=="|3:p:10:forced.Forest@1.1.4.3.skill.Recovery_C."..(allow and "1" or "0")..".2.1",message)
                    advanceForced(11,guest and "d" or "c")
                    assert(skills==0 and choices==0 and paused)
                    advanceForced(12,"v") advanceForced(13,"v")
                    assert(skills==1 and attacks==0 and choices==(allow and 1 or 0) and not paused and not tx.failed(),message)
                end
            end
            beginForced(true,nil,false)
            queued.previous[0]=queued.previous[1]
            advanceForced(10)
            assert(tx.failed() and skills==0)
            tx.reset()
            beginForced(false,nil,nil)
            return not tx.pending() and not paused and choices==1
            ""","forced turns use the same target with independent draw orders, retain auto priority and resume the skill or menu once");
        Lua("""
            for _,change in ipairs({"targets","skill","turn","roster","replace","team","seed","travel","timeout","duplicate"}) do
                local auto=change=="team" or change=="roster"
                beginForced(false,auto and 2 or nil,false)
                advanceForced(10) advanceForced(11,"c")
                if change=="targets" then queued.previous[1]=queued.previous[2]
                elseif change=="skill" then stats.ForcedSkillOnNextTurn=nil
                elseif change=="turn" then bm.TurnCount=5
                elseif change=="roster" then forcedFrame.combat.life[1]="d" forcedFrame.combat.life[2]="d"
                elseif change=="replace" then
                    forcedFrame.actors.Other.object=object(203,"Other")
                    forcedFrame.combat.byAddress[203]=2
                    queued.previous[1]=forcedFrame.actors.Other.object
                elseif change=="team" then teamNow=1
                elseif change=="duplicate" then bm:OnPlayerCharacterTurnStart()
                elseif change=="travel" then tx.leave() end
                advanceForced(change=="timeout" and 620 or 12,"v",change=="seed" and 702 or nil)
                assert(tx.failed() and skills==0 and attacks==0 and choices==0,change)
                tx.reset() assert(not paused)
            end
            beginForced(true,2,false)
            advanceForced(10) advanceForced(11,"d")
            tx.step({seed=701,command={serial=3,tick=11,op="v"}},12)
            assert(paused and attacks==0 and not tx.failed())
            advanceForced(13,"v") assert(attacks==1 and not paused)
            stats.ForcedSkillOnNextTurn=nil bm.CurrentTurn_CanChooseAction=true
            return true
            ""","a forced turn cannot use stale evidence, take a second path, cross travel or consume a changed queue");
        Lua("""
            beginGrade(false,false,true)
            assert(not tx.failed() and paused and not tl.CanGetInput,message)
            beginGrade(true,true,true)
            assert(not tx.failed() and not paused and tl.CanGetInput,message)
            beginGrade(true,true,"change")
            return tx.failed()
            ""","a 50 ms anticipation key waits for the first attack observation and both receipts on the same skill");
        Lua("""
            beginGrade(false,false)
            local unrelated=object(800,"other")
            assert(sequenceTime(unrelated,2,1,4)==2 and sequenceTime(tl,0.5,1,4)==0.5)
            assert(sequenceTime(tl,1,1,4)<1 and sequenceTime(tl,1,0,4)<0 and not tx.failed())
            wanted=true
            tx.step(proposal("Q1.3.15.11.12.1.p0",false),16) tx.wire(16)
            step(3,16,"c")
            assert(sequenceTime(tl,10,1,4)<1 and plays==0)
            step(3,17,"v")
            assert(sequenceTime(tl,10,1,4)==10 and plays==1 and not tx.failed(),message)
            beginGrade(true,true)
            assert(sequenceTime(tl,2,2,3)==2)
            hooks.OnSkillComboWindowEndReached(arg(tl))
            assert(sequenceTime(tl,2,2,4)<2 and not tx.failed())
            beginGrade(false,true)
            assert(sequenceTime(tl,2,1,4)<1 and tx.failed())
            assert(sequenceTime(tl,2,1,4)<1)
            beginGrade(false,false)
            hooks.OnSkillEffectReached(arg(tl))
            return tx.failed() and paused
            ""","pending QTE holds the due key without swallowing owner expiry or affecting an unrelated timeline and detects direct dispatch");
        Lua("""
            local function queue(action)
                beginGrade(false,true)
                tl.LastBattleSequenceAction=2
                tl.NextBattleSequenceActionTime=1
                hooks.VerifyBattleSequenceActionChange(arg(tl),arg(action),arg(2))
                hooks.QueueNextBattleSequenceKeyframe(arg(tl))
            end
            queue(3)
            local clock=arg(1.2)
            hooks.GetCurrentBattleSequenceTime(arg(tl),clock)
            assert(clock:get()==1.2 and not tx.failed())
            queue(3)
            assert(sequenceTime(tl,1.2,1,4)<1 and tx.failed())
            queue(4)
            assert(sequenceTime(tl,1.2,1,3)<1 and tx.failed())
            queue(3)
            tl.LastBattleSequenceAction=1
            assert(sequenceTime(tl,1.2,1,nil)<1 and tx.failed())
            queue(3)
            return sequenceTime(tl,2,2,nil)<2 and tx.failed()
            ""","only a corresponding local queue check can recover the action when the reflected timeline map is absent");
        Lua("""
            beginGrade(false,true)
            tl.NextBattleKeyframeRealTime=83.5
            tl.LastBattleSequenceAction=2
            assert(sequenceTime(tl,0.4,0.1,nil)<0.1 and not tx.failed() and not paused)
            assert(sequenceTime(tl,1,0.1,4)<0.1 and not tx.failed() and not tx.pending())
            tl.LastBattleSequenceAction=3
            assert(sequenceTime(tl,1,0.1,nil)<0.1 and not tx.failed())
            hooks.OnSkillComboWindowEndReached(arg(tl))
            assert(tx.pending() and paused and tx.wire(16):match("%.m0$"))
            step(3,16,"c")
            step(3,17,"v")
            assert(not tx.failed() and not paused and sequenceTime(tl,1,0.1,4)==1)
            beginGrade(false,true)
            tl.LastBattleSequenceAction=2 tl.NextBattleKeyframeRealTime=-1
            return sequenceTime(tl,0.4,0.1,nil)<0.1 and tx.failed()
            ""","real time combo expiry can advance while a stale sequenced deadline and early effects stay held");
        Lua("""
            for _,guest in ipairs({true,false}) do
                beginChoice(guest)
                t:ConfirmTarget() t:ConfirmTarget()
                assert(calls==0 and tx.pending()~=guest)
                if guest then
                    tx.step(proposal("K1.3.10",true),11)
                end
                assert(tx.wire(12)=="|3:p:12:pick.Forest@1.1.4.2.5.Recovery.1")
                step(3,12,guest and "d" or "c")
                t:ConfirmTarget() assert(calls==0)
                step(3,13,"v") step(3,14,"v")
                assert(calls==1 and not tx.failed())
            end
            beginChoice(false) t.refuse=true t:ConfirmTarget()
            assert(not tx.pending() and calls==0)
            t.refuse=false t:ConfirmTarget() tx.wire(12)
            step(3,12,"c") bm.SelectedSecondaryAction=fname("Changed") step(3,13,"v")
            return tx.failed() and calls==0
            ""","native confirmation executes once on verification and refuses a changed skill or invalid candidate");
        Lua("""
            for _,guest in ipairs({true,false}) do
                for _,code in ipairs({"p","s","f","m"}) do
                    beginGrade(guest,true)
                    assert(tl.CanGetInput and not paused)
                    if code=="m" then hooks.OnSkillComboWindowEndReached(arg(tl))
                    else observed(code) end
                    assert(paused and tx.wire(16)=="|3:p:16:grade.Forest@1.1.4.11.12."..attack.seat..".1."..code.."0")
                    step(3,16,guest and "d" or "c") assert(paused)
                    step(3,17,"v")
                    assert(not paused and not tx.failed() and plays==0)
                    beginGrade(guest,false)
                    assert(not tl.CanGetInput and paused)
                    wanted=code=="p"
                    tx.step(proposal("Q1.3.15.11.12.1."..code.."0",guest),16)
                    assert(tx.wire(16):find(":p:16:grade.",1,true))
                    step(3,16,guest and "d" or "c") assert(plays==0 and paused)
                    step(3,17,"v") step(3,18,"v")
                    hooks.OnSkillComboWindowEndReached(arg(tl))
                    assert(not tx.failed() and not paused and released==1 and plays==(code=="m" and 0 or 1))
                end
            end
            return true
            ""","both seat directions preserve Perfect, Success, failed press and silent expiry without duplicate effects");
        Lua("""
            beginGrade(false,false)
            tx.step(proposal("Q1.3.6.11.12.1.p0",false),16)
            assert(not tx.pending() and paused)
            tx.step(proposal("Q1.3.15.11.12.2.p0",false),16)
            assert(tx.failed() and plays==0 and paused)
            tx.reset() assert(not paused and tl.CanGetInput)
            beginGrade(true,false)
            hooks.OnSkillComboWindowEndReached(arg(tl))
            assert(tx.failed() and plays==0)
            tx.reset() pc.fight=false
            return not paused
            ""","late grades, wrong window ordinals and missed deadlines cannot re-enter a native combo");
    }
}

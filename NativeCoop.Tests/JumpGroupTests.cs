using MoonSharp.Interpreter;
using NativeCoop;

// Real battle, jump, mailbox and transition adapters. The local UE objects
// expose the guarded callbacks in the order checked by the native probe.
internal static class JumpGroupTests
{
    static Script Game(bool host, int seat,bool cruler)
    {
        var s=BattleTests.Named(host,false);
        s.Globals["party"]=seat;
        s.Globals["cruler"]=cruler;
        s.DoString("""
            campaign.poll=function() end
            beforeLoad() afterLoad()
            function ticket(s)
                named("132")
                lobby=lobby:gsub(" D1"," D"..party)
                lobby=lobby:gsub(" paired ",role=="host" and " campaignhost " or " campaignjoin ")
                lobby=lobby:gsub(" R132"," S12345678 "..s.."R132")
            end
            if cruler then
                function boss:GetClass() return object(14,"BP_EnemyBattle_Cruler_C") end
                clock=0 presses=0
                function seq:GetCurrentTime()
                    return {Time={FrameNumber={Value=clock},SubFrame=0},Rate={Numerator=1000,Denominator=1}}
                end
            end
            ticket("W0.0.0 ") tick() tick()
            if role=="join" then tick() tick() end
            if cruler then
                function boss.CurrentComboSequence.LevelSequenceActor:GetSequence()
                    return object(500,"SEQ_Cruler_JumpAOE")
                end
            else boss.CurrentBattleSkill=object(912,"JumpWave") end
            bs.IsCurrentAttackJumpable=false
            groupAim()
            tick()
            local function arg(v) return {get=function() return v end} end
            local sound={DataTable=object(920,"Sounds"), RowName=fname("Jump")}
            effects=0
            local function add(o)
                o.SD_JumpSuccess=sound
                function o:TryStartJump() presses=presses+1 self.IsJumping=true end
                function o:TryTriggerJumpCounterAttack()
                    if self.CanDoJumpCounterAttack then
                        self.CanDoJumpCounterAttack=false
                        self.JumpAttacker=nil
                        effects=effects+1
                    end
                    hooks.TryTriggerJumpCounterAttack(arg(self))
                end
            end
            add(hero) add(ally)
            function evade(o,stats,attempt)
                o.JumpAttacker=boss
                o.CanDoJumpCounterAttack=true
                bs.IsCurrentAttackJumpable=true
                hooks.PlaySoundEventRowHandle_UI(nil,arg(sound),arg(o))
                bs.IsCurrentAttackJumpable=false
                assert(not o.CanDoJumpCounterAttack,"missed veto "..tostring(message))
                if attempt then o:TryTriggerJumpCounterAttack() end
                hooks.BeginJumpCounterAttackWindow(arg(o),arg(boss))
                receive(stats,false,true,false)
            end
            """);
        return s;
    }

    static State Poll(Script s, string command="W0.0.0 ")
    {
        s.Globals["order"]=command;
        s.DoString("ticket(order) tick()");
        return BattleTests.Read(s);
    }

    static (Script,Script) Pair(bool host,bool cruler=false)
    {
        int seat=host ? 1 : 2;
        var h=Game(true,seat,cruler);
        var g=Game(false,seat,cruler);
        var a=BattleTests.Read(h);
        var b=BattleTests.Read(g);
        a=Poll(h,a.WindupSignal(b)!);
        b=Poll(g,b.WindupSignal(a)!);
        Poll(h,a.WindupSignal(b)!);
        Poll(g,b.WindupSignal(a)!);
        foreach (var s in new[]{h,g})
        {
            s.Globals["level"]=BattleTests.Read(s).MapKey;
            s.DoString("""
                if timer then timer() end
                function StaticFindObject(path) return object(925,path) end
                transitions.begin(pc,{map=level},role=="join",1)
                transitions.wire(1)
                local function cmd(t,op) transitions.step({command={serial=1,tick=t,op=op}},t+1) end
                cmd(1,role=="join" and "d" or "c") cmd(2,"v") cmd(3,"r")
                assert(transitions.accepts(2),level.." last="..tostring(message).." wire="..transitions.wire(4))
                """);
        }
        return (h,g);
    }

    static State Snapshot(Script s)
    {
        var b=BattleTests.Read(s);
        var script=s.Globals.Get("transitions").Table;
        return State.Parse(b.Text+s.Call(script.Get("wire"),b.Battle!.Revision).String);
    }

    static void Deliver(Script s, string message)
    {
        Poll(s,message+"W0.0.0 ");
        s.Globals["rev"]=BattleTests.Read(s).Battle!.Revision;
        s.DoString("transitions.step(menu.read('').defense,rev) assert(not transitions.failed(),tostring(message))");
    }

    internal static void Run(Action<bool,string> check)
    {
        foreach (bool host in new[]{true,false})
        {
            var (h,g)=Pair(host,true);
            var (owner,viewer)=host ? (h,g) : (g,h);
            viewer.DoString("clock=3050 boss.CurrentActionEffectNumber=1 tick()");
            var waiting=Snapshot(viewer);
            check(DefensePlayback.Eligible(waiting) && viewer.DoString("return paused and presses==0").Boolean,
                "Cruler observer waits before the jump window");
            owner.DoString("boss.CurrentActionEffectNumber=2 evade(hero,hs,true) evade(ally,as,true) tick()");
            var landed=Snapshot(owner);
            var order=DefensePlayback.Signal(waiting,landed,PadLayout.Pair);
            check(order!=null && order.Contains(".j ") && landed.Script==null &&
                owner.DoString("return paused and effects==0").Boolean,
                "owner reports full native jumps before proposing a counter");
            foreach (var variant in new[]{landed.Text.Replace("j2","d2"),landed.Text.Replace("j2","j3"),
                landed.Text.Replace("j3","d3"),landed.Text.Replace("Cruler_JumpAOE","Another")})
                check(DefensePlayback.Signal(waiting,State.Parse(variant),PadLayout.Pair)==null,
                    "ordinary dodges, duplicate heroes and different skills never grant a jump");
            Poll(viewer,order!.Replace(".2,3.",".3,2."));
            check(viewer.DoString("return paused and presses==0").Boolean,"no replay from a reordered target list");
            Poll(viewer,order);
            viewer.DoString("clock=3200 tick() tick()");
            check(viewer.DoString("return not paused and presses==2 and effects==0").Boolean,
                "one native jump per hero on the spectator despite repeated orders");
            viewer.DoString("boss.CurrentActionEffectNumber=2 evade(hero,hs,false) evade(ally,as,false) tick()");
            var matched=Snapshot(viewer);
            Poll(viewer,"Y1.3.1."+matched.Battle!.Opening!.Start+"."+landed.Battle!.Opening!.Start+".1.2-3 W0.0.0 ");
            check(viewer.DoString("return paused and effects==0").Boolean,"stale counter cannot acknowledge replay");
            if (!host) Poll(viewer,DefensePlayback.Signal(matched,landed,PadLayout.Pair)!);
            Poll(owner,DefensePlayback.Signal(landed,matched,PadLayout.Pair)!);
            if (host)
            {
                var current=Snapshot(viewer);
                string coalesced=CombatChoice.Prepare(false,PadLayout.Pair,current,Snapshot(owner),Snapshot(owner).Script!)!;
                Poll(viewer,coalesced+"W0.0.0 ");
                check(Snapshot(viewer).Script?.Key==Snapshot(owner).Script?.Key,"a current counter carries a coalesced replay acknowledgment");
            }
            check(Snapshot(owner).Script is {} proposal && host==viewer.DoString("return paused").Boolean &&
                CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),proposal.Key),
                "both native contact sets allow the matching owner counter");
        }
        foreach (bool interrupt in new[]{false,true})
        {
            var (owner,viewer)=Pair(true,true);
            viewer.DoString("clock=3100 boss.CurrentActionEffectNumber=1 tick()");
            if (interrupt)
            {
                viewer.DoString("hitWatchdog() tick()");
                check(BattleTests.Read(viewer).Conflict && viewer.DoString("return not paused and presses==0").Boolean,
                    "an absent group defense times out without inferring a miss");
                continue;
            }
            owner.DoString("boss.CurrentActionEffectNumber=2 receive(hs,true,false,false) receive(as,true,false,false) tick()");
            var missed=Snapshot(owner);
            check(DefensePlayback.Signal(Snapshot(viewer),missed,PadLayout.Pair)==null,
                "group hit tags alone cannot release the observer");
            var evidence=State.Parse(missed.Text.Replace(":-:g1:h2,h3",":-#010010:g1:h2,h3"));
            string grant=DefensePlayback.Signal(Snapshot(viewer),evidence,PadLayout.Pair)!;
            check(grant?.Contains(".h ")==true && missed.Script==null,"group damage history permits native contact");
            Poll(viewer,grant!);
            viewer.DoString("clock=3210 tick()");
            check(viewer.DoString("return not paused and presses==0 and effects==0").Boolean,
                "matching misses inject neither a jump nor a counter");
        }
        foreach (var negative in new[]{"duplicate","timeout","lost","expired","reload"})
        {
            var (owner,viewer)=Pair(true);
            owner.DoString("evade(hero,hs,true) tick()");
            if (negative=="duplicate")
            {
                owner.DoString("receive(hs,false,true,false) tick()");
                check(Snapshot(owner).Script==null && owner.DoString("return not paused and effects==0").Boolean,
                    "another report for the first actor cannot satisfy the second");
                continue;
            }
            if (negative=="expired")
            {
                owner.DoString("hero.JumpAttacker=nil evade(ally,as,false) tick()");
                check(Snapshot(owner).Script==null && owner.DoString("return not paused and effects==0").Boolean,
                    "a native expiry cannot be reopened by the final contact");
                continue;
            }
            owner.DoString("evade(ally,as,false) tick()");
            var pending=Snapshot(owner);
            check(pending.Script?.Key.EndsWith(".2",StringComparison.Ordinal)==true &&
                owner.DoString("return paused and effects==0").Boolean,"a jump without a request cannot join a counter");
            if (negative=="reload")
            {
                owner.DoString("beforeLoad() hitWatchdog()");
                check(owner.DoString("return not paused and effects==0 and transitions.failed() and transitions.wire(55):find('|2:x:')~=nil").Boolean,
                    "a map change faults the pending jump without a counter");
                continue;
            }
            owner.DoString(negative=="timeout" ? "hitWatchdog() tick()" : "paused=false tick()");
            check(BattleTests.Read(owner).Conflict && owner.DoString("return not paused and effects==0").Boolean &&
                viewer.DoString("return effects==0").Boolean,"a lost or timed out pause never releases a counter");
        }
        foreach (bool host in new[]{true,false})
        {
            var (h,g)=Pair(host);
            var (owner,viewer)=host ? (h,g) : (g,h);
            var a=new Transitions();
            var b=new Transitions();
            // Warm up the C# side with the same initial admission as Lua.
            void Warm(Transitions gate, bool localHost)
            {
                foreach (var (hp,gp,tick) in new[]{('p','p',1),('c','p',2),('c','d',3),('v','d',4),('v','v',5)})
                {
                    var x=new Transition(1,localHost?hp:gp,tick,"map.Lumiere@1.arrive");
                    var y=new Transition(1,localHost?gp:hp,tick,x.Key);
                    gate.Advance(localHost,x,y,tick);
                }
                gate.Advance(localHost,null,null,6);
            }
            Warm(a,true); Warm(b,false);
            owner.DoString("evade(hero,hs,true) hero:TryTriggerJumpCounterAttack() tick()");
            viewer.DoString("evade(hero,hs,false) tick()");
            check(Snapshot(owner).Script==null && owner.DoString("return effects==0 and not paused").Boolean,
                "a nested jump request cannot close a second hero's window");
            owner.DoString("evade(ally,as,true) tick()");
            var offer=Snapshot(owner);
            var receiver=host ? b : a;
            check(offer.Script?.Key.EndsWith(".2-3",StringComparison.Ordinal)==true &&
                receiver.Step(!host,Snapshot(viewer),offer,7,PadLayout.Pair)==null &&
                owner.DoString("return paused and effects==0").Boolean,
                "both local and remote contacts are required before proposing a counter to the viewer");
            viewer.DoString("evade(ally,as,false) tick()");
            var pending=Snapshot(viewer);
            var prepare=receiver.Step(!host,pending,offer,8,PadLayout.Pair)!;
            check(prepare?.StartsWith("Y1.2.")==true && prepare.EndsWith(".2-3 ") &&
                !CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),offer.Script!.Key.Replace("2-3","2-2")) &&
                !CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),offer.Script!.Key.Replace("2-3","1-3")),
                "only sorted, distinct, successful jumpers in the current party can receive an offer");
            Poll(viewer,prepare!.Replace("Y1.2.","Y1.3.")+"W0.0.0 ");
            check(Snapshot(viewer).Script==null,"a future jump proposal cannot release held flags");
            Poll(viewer,prepare+"W0.0.0 ");
            if (Snapshot(viewer).Script==null) Poll(viewer,prepare+"W0.0.0 ");
            check(Snapshot(viewer).Script?.Key==offer.Script!.Key,"observer proposes the identical qualified group");
            var c=a.Step(true,Snapshot(h),Snapshot(g),9,PadLayout.Pair)!;
            Deliver(h,c);
            var d=b.Step(false,Snapshot(g),Snapshot(h),10,PadLayout.Pair)!;
            Deliver(g,d);
            check(h.DoString("return paused and effects==0").Boolean && g.DoString("return paused and effects==0").Boolean,
                "host and guest hold both native jump counters through application");
            var v=a.Step(true,Snapshot(h),Snapshot(g),11,PadLayout.Pair)!;
            Deliver(h,v);
            var w=b.Step(false,Snapshot(g),Snapshot(h),12,PadLayout.Pair)!;
            Deliver(g,w);
            Deliver(h,v);
            Deliver(g,w);
            check(c?.EndsWith(".c ")==true && d?.EndsWith(".d ")==true &&
                v?.EndsWith(".v ")==true && w?.EndsWith(".v ")==true,
                "only the verification phase authorizes the native continuation");
            check(h.DoString("return not paused and effects==2").Boolean && g.DoString("return not paused and effects==2").Boolean,
                $"each approved jumper spends exactly one counter on both copies for P{(host?1:2)}");

            Deliver(h,a.Step(true,Snapshot(h),Snapshot(g),13,PadLayout.Pair)!);
            Deliver(g,b.Step(false,Snapshot(g),Snapshot(h),14,PadLayout.Pair)!);
            check(Snapshot(h).Script==null && Snapshot(g).Script==null,
                "retirement clears both counter requests without ending the enemy action");
            owner.DoString("receive(hs,true,false,false) evade(ally,as,true) tick()");
            viewer.DoString("receive(hs,true,false,false) evade(ally,as,false) tick()");
            var later=Snapshot(owner);
            string key=later.Script!.Key;
            check(key.EndsWith(".2.3",StringComparison.Ordinal) && later.Script.Serial==3 &&
                CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),key) &&
                !CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),key[..^1]+"2-3") &&
                !CombatChoice.Agree(PadLayout.Pair,Snapshot(h),Snapshot(g),offer.Script.Key),
                "an earlier evade cannot authorize a hero hit on the second group beat");
            var next=receiver.Step(!host,Snapshot(viewer),later,15,PadLayout.Pair)!;
            check(next.EndsWith(".2.3 "),"the second proposal carries the correct beat and surviving jumper");
            var stale=next[..^5]+".1.3 ";
            Poll(viewer,stale+"W0.0.0 ");
            Poll(viewer,stale+"W0.0.0 ");
            check(Snapshot(viewer).Script==null,"the same load, request serial and opening cannot authorize a previous beat");
            Poll(viewer,next+"W0.0.0 ");
            if (Snapshot(viewer).Script==null) Poll(viewer,next+"W0.0.0 ");
            check(Snapshot(viewer).Script?.Key==key,"the second group window can be prepared independently");
            Deliver(h,a.Step(true,Snapshot(h),Snapshot(g),16,PadLayout.Pair)!);
            Deliver(g,b.Step(false,Snapshot(g),Snapshot(h),17,PadLayout.Pair)!);
            Deliver(h,a.Step(true,Snapshot(h),Snapshot(g),18,PadLayout.Pair)!);
            Deliver(g,b.Step(false,Snapshot(g),Snapshot(h),19,PadLayout.Pair)!);
            check(h.DoString("return not paused and effects==3").Boolean && g.DoString("return not paused and effects==3").Boolean,
                "a second jump releases only the surviving jumper and cannot replay the first two counters");
        }
    }
}

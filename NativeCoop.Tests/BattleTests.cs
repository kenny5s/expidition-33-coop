using MoonSharp.Interpreter;
using NativeCoop;
using RemotePlay;

internal static class BattleTests
{
    // Exercise the two actual Lua bridges in separate VMs, through Packet,
    // Session and the guest mailbox. Model UE4SS TArray parameter wrappers.
    static Script Start(bool host)
    {
        var vm = new Script();
        var dir = AppContext.BaseDirectory;
        vm.Globals["role"] = host ? "host" : "join";
        foreach (var file in new[] { "sync", "battle", "menu", "campaign", "combat_trace", "rolls", "transitions", "jump" })
            vm.Globals[file] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", file + ".lua")));
        vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
        vm.DoString("""
            hooks={}
            function RegisterHook(path,cb) hooks[path:match(":([%w_]+)$")]=cb return 1,2 end
            function event(name,who) hooks[name]({get=function() return who end}) end
            function notify(target,reason,critical)
                local obj=object(794,"damage")
                obj.TargetCharacter=target
                obj.DamageReason=reason
                obj.IsCriticalHit=critical
                event("NotifyListeners",obj)
            end
            -- Blueprint post-hook order from the pinned RollCriticalHit export.
            -- No calls to native gameplay functions from this fixture.
            function threshold(obj,goal)
                hooks.GetCriticalRollToBeat({get=function() return obj end},{get=function() return goal end})
            end
            function rollHit(target,initial,goal,reason,wrong)
                local obj=object(role=="host" and 710 or 815,"damage")
                obj.SourceCharacter=hs
                obj.TargetCharacter=target
                obj.DamageReason=reason or 4
                obj.IsCriticalHit=false
                obj.CriticalRoll=initial
                obj.ValueState_CriticalHitRoll=2
                threshold(obj,goal)
                obj.IsCriticalHit=obj.CriticalRoll<=goal
                if wrong then obj.IsCriticalHit=not obj.IsCriticalHit end
                obj.ValueState_CriticalHitRoll=3
                event("RollCriticalHit",obj)
                -- ApplyCriticalHitModifiers can call the getter again.
                local used=obj.CriticalRoll
                threshold(obj,goal)
                assert(obj.CriticalRoll==used)
                return obj
            end
            -- One single-target enemy hit. Dispatch the return values in
            -- the order of the checked ReceiveDamageFromObject projection.
            function enemyHit(kind,goal,terminal)
                local function wrap(x) return {get=function() return x end} end
                local obj=object(role=="host" and 1010 or 1030,"damage")
                obj.SourceCharacter=bs
                obj.TargetCharacter=as
                obj.IsAbsorbedByShield=kind=="shield"
                obj.DamageReason=1
                obj.CriticalRoll=role=="host" and 1 or 99
                obj.ValueState_CriticalHitRoll=2
                obj.IsCriticalHit=false
                if not cameraHit then boss.CurrentActionEffectNumber=boss.CurrentActionEffectNumber+1 end
                threshold(obj,goal or 65)
                obj.ValueState_CriticalHitRoll=3
                obj.IsCriticalHit=obj.CriticalRoll<=(goal or 65)
                event("RollCriticalHit",obj)
                local function phase(name) hooks[name](wrap(as),wrap(obj)) end
                phase("ProcessDealtRawDamages")
                phase("ProcessReceivedRawDamages")
                event("ApplyActiveModifiers",obj)
                if kind~="missing" then event("ApplyActiveModifiers",obj) end
                event("InitFinalDamages",obj)
                phase("ProcessFinalDamages")
                if kind=="parry" then
                    hooks.Cancel(wrap(obj),wrap(0))
                    receive(as,false,false,true)
                    return
                end
                if kind=="shield" then
                    as.CurrentShieldPoints=as.CurrentShieldPoints-1
                    event("SetAbsorbedByShield",obj)
                end
                event("NotifyListeners",obj)
                event("ApplyTargetClampAndRounding",obj)
                if kind~="shield" then as.CurrentHP=kind=="death" and 0 or as.CurrentHP-(testLoss or 2) end
                phase("OnDamageReceivedPublic")
                if kind=="death" then
                    ally["Dead?"]=true
                    event("OnDeath",ally)
                    if not terminal then event("Resurrect",as) end
                    hs.CurrentShieldPoints=3
                end
                phase("CheckForDeath")
                hooks.ReceiveDamageFromObject(wrap(as),nil,nil,nil,nil,nil,nil,wrap(obj))
                if kind~="silent" then receive(as,true,false,false) end
            end
            function revive()
                ally["Dead?"]=false
                as.CurrentHP=10
                event("OnResurrected",ally)
                event("ResurrectInternal",as)
            end
            function array(value)
                local list={value}
                function list:ForEach(cb)
                    for i=1,#self do
                        local p={get=function() return self[i] end,set=function(_,v) self[i]=v end}
                        if cb(i,p) then break end
                    end
                end
                return list
            end
            function unexpected() error("synthetic gameplay notification") end
            function make(id,name,index,enemy)
                local o=object(id,name)
                o["Enemy?"],o["Dead?"]=enemy,false
                o.BattleSpotIndex=index
                o.IsTurnActive=enemy
                o.BattleManagerReference=pc.AC_jRPG_BattleManager
                function o:GetClass() return object(id+1,name.."_C") end
                local s=object(id+2,"stats")
                o.AC_jRPG_CharacterStats=s
                s.CurrentHP,s.CurrentAP,s.CurrentInitiative=10,1,90
                s.CurrentShieldPoints=1
                s.CharacterHardcodedName=fname(name)
                s.HasReceivedHitDuringCurrentSkill,s.HasParriedAllHitsDuringCurrentSkill=false,false
                s.bIsDeathQueuedForTurnEnd=false
                s.SetDead,s.SetHP,s.Resurrect=unexpected,unexpected,unexpected
                o.OnDeath,o.OnResurrected=unexpected,unexpected
                return o,s
            end
            boss,bs=make(11,"Boss",0,true)
            hero,hs=make(21,"Hero",1,false)
            ally,as=make(31,"Zed",2,false)
            boss.CurrentBattleSkill=object(100,"Wave_C_1234")
            boss.CurrentActionEffectNumber=1
            function aim(who)
                bs.TargetedCharacters=array(who)
                boss.AcquiredHeroTargets=array(who)
                boss.TargetedCharacter=who
            end
            aim(role=="host" and hero or ally)
            function FindAllOf() return {ally,boss,hero} end
            pc.class="BP_jRPG_Controller_World_C"
            pc.fight=true
            pc.AC_jRPG_BattleManager.CurrentTurnCharacter=boss
            """);
        vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "main.lua")));
        vm.DoString("keys[8]() tick()");
        return vm;
    }

    internal static State Read(Script vm)
    {
        string sample = vm.Globals.Get("line").String.Trim();
        return State.Parse(sample[(sample.IndexOf(' ') + 1)..sample.LastIndexOf(' ')]);
    }

    static void Deliver(Script vm, string data)
    {
        vm.Globals["result"] = data;
        vm.DoString("target='1000 '..line:match('^(%d+)')..' '..result..string.char(10) tick() target=nil");
    }

    static Script Group(bool host, int seat)
    {
        var vm = Start(host);
        vm.Globals["seat"] = seat;
        vm.DoString("""
            config=object(200,"Config")
            config.Character1Assignment=1
            config.Character2Assignment=0
            config.Character3Assignment=2
            extra=object(201,"Pad")
            function extra:GetClass() return object(202,"CoopController_C") end
            extra.ModActor=object(203,"Mod")
            extra.ModActor.CoopConfig=config
            function getPad() return extra end
            -- The bridge cached UEHelpers before this fixture. Supply the second controller
            -- through the original gameplay statics object on the next capture.
            getControllerOverride=function(_,world,index) if index==1 then return extra end return pc end
            function StaticFindObject() return {IsValid=function() return true end,GetAllWidgetsOfClass=function() end} end
            function groupAim()
                aim(hero)
                bs.TargetedCharacters[2]=ally
                boss.AcquiredHeroTargets[2]=ally
            end
            function selectDefense(n)
                lobby="1000 0123456789abcdef0123456789abcdef 1 paired "..role.." D"..n..".1.3.80 Live\n"
            end
            function receive(stats,hit,dodge,parry,sim)
                local function p(v) return {get=function() return v end} end
                hooks.ReceiveDamage(p(stats),nil,nil,nil,p(sim or false),nil,p(false),nil,nil,nil,nil,p(hit),p(dodge),p(parry))
            end
            function originalPads()
                return config.Character1Assignment==1 and config.Character2Assignment==0 and config.Character3Assignment==2
            end
            function assigned(n)
                return config.Character1Assignment==n and config.Character2Assignment==n and config.Character3Assignment==n
            end
            seq=object(220,"Player")
            seq.rate=1
            function seq:IsPlaying() return true end
            function seq:GetPlayRate() return self.rate end
            function seq:SetPlayRate(v) self.rate=v end
            function ExecuteWithDelay(ms,f)
                if ms==2400 then watchdog=f return end
                if ms==1500 then hitWatchdog=f return end
                assert(ms>=16 and ms<=138)
                timer=f
            end
            boss.CurrentComboSequence=object(221,"Combo")
            boss.CurrentComboSequence.LevelSequenceActor=object(222,"Level")
            function boss.CurrentComboSequence.LevelSequenceActor:GetSequencePlayer() return seq end
            boss.CurrentActionEffectNumber=0
            selectDefense(seat)
            groupAim()
            tick()
            """);
        return vm;
    }

    internal static Script Named(bool host, bool seed = true)
    {
        var vm = Group(host, 3);
        vm.DoString("""
            boss.CurrentBattleSkill=nil tick() assert(originalPads())
            function entry(v)
                return {CharacterHardcodedName_2_2A63D4C5433428900D69748563F50580=fname(v)}
            end
            local gi=require("UEHelpers").GetGameInstance()
            gi.CurrentParty=array(entry("Zed"))
            gi.CurrentParty[2]=entry("Hero")
            function pc.AC_jRPG_BattleManager:GetOwner() return pc end
            function named(slots)
                lobby="1000 0123456789abcdef0123456789abcdef 1 paired "..role..
                    " D1.1.3.80 R"..slots.."/Night Run/Ken/Will/Sam|Live  160 ms RTT\n"
            end
            function qte(success,index,perfect,owner)
                local function p(v) return {get=function() return v end} end
                hooks.OnSkillComboAction(p({GetOwner=function() return owner or pc end}),p(success),p(index),p(perfect))
            end
            function turn()
                boss.IsTurnActive=false
                hero.IsTurnActive=true
                hero.CurrentActionEffectNumber=0
                pc.AC_jRPG_BattleManager.CurrentTurnCharacter=hero
                hero.AcquiredHeroTargets=array(nil)
                hs.TargetedCharacters=array(boss)
                hero.TargetedCharacter=boss
                hero.CurrentComboSequence=boss.CurrentComboSequence
            end
            """);
        if (seed) vm.DoString("named('132') turn() tick() tick()");
        return vm;
    }

    static async Task NamedTests(Action<bool,string> check, Action<Action,string> bad)
    {
        var explicitRoles=Named(true,false);
        check(explicitRoles.DoString("""
            named("132.000020")
            local gi=require("UEHelpers").GetGameInstance()
            hs.CharacterHardcodedName=fname("Verso")
            gi.CurrentParty[2]=entry("Verso")
            turn() tick() tick()
            assert(battle.hint=="Verso  /  Will (P2) chooses" and config.Character2Assignment==1)
            gi.CurrentParty[1],gi.CurrentParty[2]=gi.CurrentParty[2],gi.CurrentParty[1]
            tick() tick()
            assert(config.Character1Assignment==1 and config.Character2Assignment==2)
            named("132.000000")
            return battle.hint=="Verso  /  Will (P2) chooses" and not menu.read("")
            """).Boolean,"named role follows Verso across the live party order and invalid masks fail closed");
        var campaign=Named(true);
        campaign.DoString("""
            local settings={campaign=true,slots="132",total=3,hosts=1,host=true,seat=1,names={"H","G","P"}}
            local function control(action,skill,n)
                local row={object=hero,index=1,stats=hs}
                local c={header="",active=row,ids={"Hero"},source=skill and row}
                battle.controls({action=action,round=3,combat=c,skill=skill},settings,getPad,n,require("UEHelpers").GetGameInstance)
                return c.cue
            end
            assert(control("choose:Hero:-:0",nil,6)==":t1:-" and assigned(0))
            assert(control("act:Hero:Strike:0",object(333,"Strike"),7)==":q3:-" and config.Character2Assignment==2)
            """);
        check(campaign.DoString("return config.Character2Assignment==2").Boolean,
            "campaign P1 chooses for a guest hero and the named guest receives the attack prompt");
        var party=Named(true,false);
        check(party.DoString("""
            local settings={campaign=true,slots="132",total=3,hosts=1,host=true,seat=2,lead=0}
            local gi=require("UEHelpers").GetGameInstance
            local function pass(i)
                local c={header="",ids={"Zed","Hero","Boss"},kinds={"p","p","e"},life={"a","a","a"},
                    source={object=boss,index=0,stats=bs},targets="2",heroes="2",single="2"}
                local f={round=13,combat=c,skill=object(501+i,"Level"),
                    action="act:BP_EnemyBattle_Luster_C.0.GO_Luster:Seq.SEQ_EnemyAttack5_CloseSide_Luster_"..i..":0",
                    actors={Hero={object=hero,index=1,stats=hs}}}
                battle.controls(f,settings,getPad,40+i,gi)
                return c.cue
            end
            for i=1,3 do assert(pass(i)==":s2:-" and assigned(1)) end
            settings.seat=0
            assert(pass(1)==":s3:-" and config.Character2Assignment==2)
            battle.release()
            return originalPads()
            """).Boolean,"Party controls all three Luster cameras and individual mode restores the targeted hero's seat");
        campaign.DoString("""
            local m=pc.AC_jRPG_BattleManager
            function m:IsBattleEnding() return true end
            function m:GetBattleEndState() return 1 end
            m.BattleEndScreenReference=object(505,"panel")
            function m.BattleEndScreenReference:IsVisible() return true end
            local held=battle.results(m,true)
            local result=battle.results(m)
            assert(result.screen=="result.1" and held.screen=="verdict.1" and held.outcome==result.outcome)
            battle.leave()
            assert(result.outcome==battle.outcome)
            """);
        check(campaign.DoString("return battle.outcome:sub(-2)==':1'").Boolean,
            "the victory receipt persists when the panel closes");
        campaign.DoString("""
            battle.enter()
            local m=pc.AC_jRPG_BattleManager
            function m:IsBattleEnding() return false end
            function m:GetBattleEndState() return 2 end
            assert(not battle.results(m))
            event("StartBattleEndFlow",m)
            battle.leave()
            """);
        check(campaign.DoString("return battle.outcome:sub(-2)==':2'").Boolean,
            "a defeat between polls is recorded from the accepted game state");
        campaign.DoString("""
            battle.enter()
            local m=pc.AC_jRPG_BattleManager
            battle.results(m)
            event("StartBattleEndFlow",m)
            function m:GetBattleEndState() return 0 end
            assert(not battle.results(m))
            battle.leave()
            """);
        check(campaign.DoString("return battle.outcome:sub(-2)~=':2'").Boolean,
            "a reserve team clearing the end state cannot leave a stale defeat");
        var host=Named(true);
        var guest=Named(false);
        check(host.DoString("return battle.hint=='Hero  /  Sam (P3) chooses' and config.Character2Assignment==2").Boolean,
            "choose HUD maps party order to a named seat independently of sorted battle slots");
        check(Read(host).Battle is { Cue:'t',Seat:3 } && Read(host).Matches(Read(guest)),
            "both games agree which controller chooses the active hero's action");
        bad(()=>State.Parse(Read(host).Text.Replace("t3:-","t3:p2")), "reject a damage observation in action selection");
        foreach (var vm in new[]{host,guest})
            vm.DoString("timer=nil hero.CurrentBattleSkill=object(105,'Strike') tick()");
        check(host.DoString("return seq.rate==0.125 and battle.hint=='Hero  /  Sam (P3) attacks'").Boolean &&
            guest.DoString("return not timer and seq.rate==1").Boolean, "guest QTE owner plays at native speed");
        State attack=Read(guest);
        var pad1=new PadState(0x100,0,0,0,0,0,0);
        var pad2=new PadState(0x200,0,0,0,0,0,0);
        check(CampaignControls.Filter(PadLayout.TwoGuest,false,attack,new(pad1,pad2),false)==new Pads(default,pad2),
            "only the assigned guest's reaction crosses during an attack QTE");
        using var receiver=new Fake(Read(host),default){Layout=PadLayout.TwoGuest};
        LinkStatus? link=null;
        var session=new Session(true, receiver, _=>{}, s=>link=s, defender:1);
        session.Step(1000,await Packet.Read(new MemoryStream(new Packet(10,990,new Pads(pad1,pad2),attack).Encode(2)),default,2));
        check(attack.Battle is {Cue:'q',Seat:3,Reactions:"-"} && receiver.Outputs==new Pads(default,pad2),
            "only the named attacker reaches the remote game");
        guest.DoString("qte(true,1,true,boss) qte(true,0,true) qte(true,1,false) qte(false,2,false) tick()");
        var result=Read(guest);
        session.Step(1020,new(30,1010,default,result));
        check(result.Battle?.Reactions=="p0,s1,f2" && link?.Phase=="qte" && receiver.Outputs==default &&
            !result.CanInstall(Read(host)), "perfect, success and failure are ordered, wrong manager ignored, pending QTEs pause");
        host.DoString("qte(true,0,true) qte(true,1,false) qte(false,2,false) tick()");
        check(result.Matches(Read(host)) && result.CanInstall(Read(host)) && host.DoString("return seq.rate==1").Boolean,
            "matching QTE observations release the combat gate and restore playback");
        bad(()=>State.Parse(result.Text.Replace("q3:p0","q3:p01")), "reject noncanonical track");
        bad(()=>State.Parse(result.Text.Replace("q3:p0","q3:s256")), "reject oversized track");
        bad(()=>State.Parse(attack.Text.Replace("q3:-","g3:-")), "reject group defense on a player skill");
        foreach (var vm in new[]{host,guest})
            vm.DoString("""
                hero.CurrentBattleSkill=nil
                hero.IsTurnActive=false boss.IsTurnActive=true
                pc.AC_jRPG_BattleManager.CurrentTurnCharacter=boss
                boss.CurrentBattleSkill=object(2010,"Single")
                aim(role=="host" and hero or ally)
                tick()
                """);
        check(Read(guest).CanInstall(Read(host)) && !Read(guest).Matches(Read(host)),
            "before a hit, differing targets can be repaired even across seats");
        Deliver(guest,Read(host).Text);
        guest.DoString("tick()");
        check(Read(guest).Matches(Read(host)) && Read(host).Battle is { Cue:'s', Seat:3 } &&
            guest.DoString("return battle.hint=='Hero  /  Sam (P3) defends'").Boolean, "new target's owner is resolved locally");
        check(CampaignControls.Filter(PadLayout.TwoGuest,false,Read(guest),new(pad1,pad2),false)==new Pads(default,pad2),
            "guest retains personal defense with campaign navigation restricted");
        guest.DoString("receive(hs,false,false,true) tick()");
        check(!Read(guest).CanInstall(Read(host)), "a late parry prevents guest writes");
        host.DoString("receive(hs,false,false,true) tick()");
        check(Read(guest).Matches(Read(host)), "matching single-target parry resumes play");
        host.DoString("groupAim() tick()");
        check(host.DoString("return assigned(0) and battle.hint:find('Ken')~=nil").Boolean, "group assignment supersedes individual slots");
        host.DoString("boss.CurrentBattleSkill=nil tick()");
        check(host.DoString("return config.Character2Assignment==2").Boolean, "individual lobby bindings return after group action");
        host.DoString("beforeLoad()");
        check(host.DoString("return originalPads() and not battle.hint").Boolean,"map exit restores original assignments after nested overrides");
    }

    static void WindupTests(Action<bool,string> check, Action<Action,string> bad)
    {
        static Script Begin(bool host, bool single=false)
        {
            var vm=Named(host);
            vm.DoString("""
                function signal(s)
                    lobby="1000 0123456789abcdef0123456789abcdef 1 paired "..role..
                        " D1.1.3.80 "..s.."R132/Night Run/Ken/Will/Sam|Live  160 ms RTT\n"
                end
                signal("W0.0.0 ") tick() tick()
                if role=="join" then tick() tick() end
                """);
            vm.DoString(single ? """
                hero.IsTurnActive=false boss.IsTurnActive=true
                pc.AC_jRPG_BattleManager.CurrentTurnCharacter=boss
                boss.CurrentBattleSkill=object(301,"Single")
                aim(role=="host" and hero or ally)
                tick()
                """ : "hero.CurrentBattleSkill=object(310,'Strike') tick()");
            return vm;
        }
        static State Answer(Script vm,string signal)
        {
            vm.Globals["answer"]=signal;
            vm.DoString("signal(answer) tick()");
            return Read(vm);
        }
        var host=Begin(true);
        var guest=Begin(false);
        State h=Read(host), g=Read(guest);
        int x=h.Battle!.Opening!.Start, y=g.Battle!.Opening!.Start;
        check(x!=y && !g.Matches(h) && !g.CanInstall(h) &&
            host.DoString("return seq.rate==0.0025").Boolean && guest.DoString("return seq.rate==0.0025").Boolean,
            "both windups wait with different game clocks and no premature correction");
        var tag=$":w{x}.0";
        foreach (var invalid in new[] {":w0.0",":w01.0",":a1.0",":w999999.0",":w1.-1",":z1.0"})
            bad(()=>State.Parse(h.Text.Replace(tag,invalid)), $"reject invalid opening {invalid}");
        bad(()=>State.Parse(h.Text.Replace("q3:-:", "q3:p1:")), "a waiting QTE cannot already have a result");
        bad(()=>State.Parse(h.Text.Replace("Strike:0","Strike:1")), "a waiting QTE cannot have crossed an effect");
        check(h.WindupSignal(g)==$"W{x}.{y}.1 " && g.WindupSignal(h)==$"W{y}.{x}.1 " &&
            h.WindupSignal(State.Parse(g.Text.Replace("Strike","Other")))==null,
            "matching skill observations exchange invitations only for this opening");
        var stale=Answer(host,$"W{x-1}.{y}.1 ");
        var early=Answer(guest,$"W{y}.{x}.2 ");
        check(stale.Battle!.Opening!.Peer==0 && early.Battle!.Opening!.Peer==0,
            "stale local revision and a grant without prior consent cannot start either game");
        var one=Answer(host,h.WindupSignal(g)!);
        check(one.WindupSignal(g)==null && !one.Matches(g) && !g.CanInstall(one),
            "a single receipt never starts combat");
        var both=Answer(guest,g.WindupSignal(one)!);
        check(one.WindupSignal(both)==$"W{x}.{y}.2 " && !one.Matches(both),
            "both receipts authorize release but keep waiting controllers neutral");
        var wrong=Answer(guest,$"W{y}.{x+1}.2 ");
        check(wrong.Battle!.Opening!.Phase=='w' && wrong.Battle.Opening.Peer==x,
            "a later grant cannot substitute another peer opening");
        var readyGuest=Answer(guest,both.WindupSignal(one)!);
        check(readyGuest.Battle!.Opening!.Phase=='a' && !readyGuest.Matches(one) &&
            guest.DoString("return seq.rate==1").Boolean, "QTE owner resumes first without enabling unmatched input");
        var readyHost=Answer(host,one.WindupSignal(readyGuest)!);
        check(readyHost.Matches(readyGuest) && readyGuest.CanInstall(readyHost) &&
            host.DoString("watchdog() return seq.rate==0.125").Boolean,
            "observer keeps a bounded lead after both receipts and ignores the expired hold timer");
        host.DoString("timer() hs.CurrentHP=8 tick()");
        string replay=Read(host).Text.Replace($":a{x}.{y}",$":a{x}.{y+1}");
        check(!readyGuest.CanInstall(State.Parse(replay)), "old peer ticket blocks a guest stat update");
        Deliver(guest,replay);
        check(guest.DoString("return hs.CurrentHP==10").Boolean, "game thread independently rejects wrong opening");
        Deliver(guest,Read(host).Text);
        check(guest.DoString("return hs.CurrentHP==8").Boolean, "matching active pair installs host stats");
        host.DoString("qte(true,0,true) tick()");
        var perfect=Read(host);
        var ordinary=State.Parse(Read(guest).Text.Replace(":q3:-:a",":q3:s0:a"));
        check(ordinary.Battle?.Reactions=="s0" && perfect.Battle?.Reactions=="p0" &&
              new CombatAgreement().Blocked(perfect,ordinary) && new CombatAgreement().Blocked(ordinary,perfect),
            "Followup track zero perfect versus ordinary success stops both peers before damage");
        guest.DoString("qte(true,0,true) qte(true,1,false) tick()");
        var agreement=new CombatAgreement();
        check(!agreement.Blocked(Read(host),Read(guest)) && !CombatAgreement.Contradict("p0,s1","p0") &&
            CombatAgreement.Contradict("p1","p10") && !CombatAgreement.Contradict("-","p1"),
            "late matching QTE prefixes wait and track numbers compare as whole tokens");
        host.DoString("qte(false,1,false) tick()");
        var next=State.Parse("Lumiere W Verso_C 0 0 0 0 0 0 0 0");
        check(agreement.Blocked(Read(host),next) && agreement.Blocked(next,next) &&
            agreement.Outgoing(next)?.Conflict==true,
            "a late contradictory QTE remains blocked even after leaving combat");
        var mirror = new CombatAgreement();
        check(mirror.Blocked(next,agreement.Outgoing(next)) && mirror.Blocked(next,next),
            "a peer that missed the last observation also pauses until a reload");
        var reloaded=State.Parse(next.Text.Replace("Lumiere","Lumiere@1"));
        check(!mirror.Blocked(reloaded,agreement.Outgoing(next)) && mirror.Outgoing(reloaded)==reloaded &&
            !reloaded.Matches(agreement.Outgoing(next)) && !agreement.Blocked(reloaded,reloaded),
            "later local load clears its own block and still requires a matching peer");
        var delayed=Begin(true);
        delayed.DoString("for i=1,18 do tick() end");
        check(Read(delayed).Battle?.Opening?.Phase=='w' && delayed.DoString("return seq.rate==0.0025").Boolean,
            "a slow pair can still confirm the opening after 900 ms");
        delayed.DoString("for i=1,30 do tick() end");
        check(Read(delayed).Battle?.Opening?.Phase=='x' && delayed.DoString("return seq.rate==1").Boolean,
            "the opening poll limit restores the rate if the timer never fires");
        var expired=Begin(true);
        expired.DoString("watchdog() tick()");
        check(Read(expired).Battle?.Opening?.Phase=='x' && expired.DoString("return seq.rate==1").Boolean &&
            Read(expired).WindupSignal(g)==null && !Read(expired).Matches(g),
            "watchdog restores playback without granting permission");
        var late=Begin(false);
        late.DoString("qte(true,0,true) tick()");
        check(Read(late).Battle is { Opening.Phase:'x', Reactions:"p0" } &&
            late.DoString("return seq.rate==1").Boolean, "early QTE cancels hold and preserves the native result");
        var changed=Begin(false);
        changed.DoString("seq.rate=0.7 tick() watchdog()");
        check(Read(changed).Battle?.Opening?.Phase=='x' && changed.DoString("return seq.rate==0.7").Boolean,
            "a changed animation rate belongs to the game and is never overwritten");
        var singleHost=Begin(true,true);
        var singleGuest=Begin(false,true);
        check(singleHost.DoString("return paused").Boolean && singleGuest.DoString("return paused").Boolean,
            "an enemy opening holds latent world delays as well as its sequence");
        var exhausted=Begin(true,true);
        exhausted.DoString("watchdog() tick()");
        check(Read(exhausted).Battle?.Opening?.Phase=='x' && exhausted.DoString("return not paused and seq.rate==1").Boolean,
            "expired opening restores the world and camera without granting defense");
        var lost=Begin(true,true);
        lost.DoString("paused=false tick()");
        check(Read(lost).Battle?.Opening?.Phase=='x' && lost.DoString("return not paused and seq.rate==1").Boolean,
            "a lost world pause invalidates the opening without reacquiring it");
        singleHost.DoString("hs.CurrentHP=7 tick()");
        var from=Read(singleHost);
        var old=Read(singleGuest);
        check(old.CanInstall(from) && old.WindupSignal(from)==null,
            "differing targets require correction before consent");
        Deliver(singleGuest,from.Text);
        singleGuest.DoString("tick()");
        var fresh=Read(singleGuest);
        check(singleGuest.DoString("return hs.CurrentHP==10 and boss.TargetedCharacter==hero").Boolean &&
            fresh.Battle?.Opening?.Start!=old.Battle?.Opening?.Start && fresh.WindupSignal(from)!=null,
            "pre-hit repair changes targets only and requires a fresh opening");
        singleGuest.DoString("receive(hs,false,false,true) tick()");
        check(Read(singleGuest).Battle is { Opening.Phase:'x', Reactions:"p2" } &&
            !Read(singleGuest).CanInstall(from), "parry before acknowledgment cannot trigger a late correction");
        var unloading=Begin(false);
        check(unloading.DoString("beforeLoad() watchdog() return seq.rate==1 and originalPads()").Boolean,
            "level transition cancels held opening and restores settings");

        var enemy=Named(true,false);
        enemy.DoString("""
            named("132") aim(ally) tick() tick()
            function boss.CurrentComboSequence.LevelSequenceActor:GetSequence() return object(321,"LS_Gault") end
            tick()
            """);
        check(Read(enemy).Action?.Skill=="Seq.LS_Gault" && Read(enemy).Battle is { Cue:'s', Seat:1 },
            "a playing named enemy sequence identifies the defender even with no skill object");
        enemy.DoString("boss.CurrentActionEffectNumber=3 receive(as,true,false,false) tick()");
        check(Read(enemy).Battle?.Reactions=="h3", "sequence-backed enemy retains its multi-hit defense");
        enemy.DoString("function seq:IsPlaying() return false end tick()");
        check(Read(enemy).Action?.Skill=="-" && Read(enemy).Battle?.Cue=='-',
            "stopped sequences cannot claim a defender");
    }

    static void RollTests(Action<bool,string> check)
    {
        static Script Begin(bool host,string seed="FFFFFFFF")
        {
            var vm=Named(host);
            vm.Globals["seed"]=seed;
            vm.DoString("""
                function setSeed(v)
                    named("132")
                    lobby=lobby:gsub(" R132"," S"..v.." R132")
                    tick() tick()
                end
                hero.CurrentBattleSkill=object(123,"Quick_C_42")
                setSeed(seed)
                """);
            return vm;
        }
        var host=Begin(true);
        var guest=Begin(false);
        check(host.DoString("return menu.read('').defense.seed==4294967295 and hooks.RollCriticalHit~=nil").Boolean,
            "full unsigned host seed reaches the paired Lua observer");
        foreach (var vm in new[]{host,guest})
            vm.DoString("""
                choices=rolls.new(92731)
                origin=rolls.event("Tower@1",1,2,"act:Heart:Ballet:1","Heart","Party",0,"selector")
                if role=="join" then
                    for n=1,11 do rolls.next(choices,"other") end
                    math.randomseed(192)
                else math.randomseed(7) end
                unrelated=math.random()
                function selectHero(n,roster)
                    return rolls.choice(choices,origin,n,"Sirene",roster or {3,1,2},{1},0)
                end
                function spread(n,roster,charge)
                    return rolls.choice(choices,origin,n,"ForetellKill",roster or {2,4,6},{4},charge or 3)
                end
                if role=="host" then
                    sirene,aim,native=selectHero(0)
                    foretell,foe,draws=spread(0)
                else
                    foretell,foe,draws=spread(0)
                    rolls.next(choices,"extra")
                    sirene,aim,native=selectHero(0)
                end
                """);
        foreach(var name in new[]{"sirene","foretell"})
        {
            guest.Globals["remote"]=host.Globals.Get(name).String;
            check(guest.DoString($"return rolls.agree({name},remote)").Boolean,
                "opposite callback order and unrelated draws preserve the exact "+name+" decision");
        }
        check(host.DoString("""
            local before=choices.total
            assert(selectHero(0)==sirene and spread(0)==foretell and choices.total==before)
            assert(not selectHero(0,{1,2,3}) and not spread(0,nil,4))
            return native==1 and draws==1 and aim==2 and foe==6
                and selectHero(1)~=sirene and spread(1)~=foretell
            """).Boolean,"replays consume no draws, changed eligibility and charges cannot replace committed choices");
        check(guest.DoString("""
            local s=rolls.new(92731)
            local function choose(n,ids,skip,force) return rolls.choice(s,origin,n,"Sirene",ids,skip,0,force) end
            assert(not rolls.agree(sirene,choose(0,{2,1,3},{1})))
            assert(not choose(1,{},{}))
            assert(not choose(1,{2,2},{}) and not choose(1,{2},{1}))
            assert(not choose(1,{2,3},{3},3))
            local _,forced,d=choose(1,{3,1,2},{1},2)
            local _,fallback=choose(2,{3},{3})
            local _,only=choose(3,{2,1},{1})
            local _,skip,count=spread(1,nil,0)
            return forced==2 and d==0 and fallback==3 and only==2 and skip==0 and count==0 and
                not spread(2,{4}) and not rolls.choice(s,origin,0,"Unknown",{3},{},0) and not rolls.agree(nil,nil)
            """).Boolean,"refuse absent targets and unknown draws, honor scripts, all-charmed fallback and zero-stack skips");
        check(host.DoString("""
            local x,y=rolls.philox(0x13198a2e,0x243f6a88,0x85a308d3)
            return x==0xdd7ce038 and y==0xf62a4c12
            """).Boolean,"Philox reference counter and key match both output words");
        guest.DoString("""
            for i=1,5 do
                rollHit(as,30,40)
                rollHit(bs,40,40,6)
            end
            tick() tick()
            """);
        foreach (var vm in new[]{host,guest})
        {
            vm.DoString("""
                result=rollHit(bs,role=="host" and 1 or 99,50)
                event("NotifyListeners",result)
                again=rollHit(bs,role=="host" and 20 or 80,50)
                event("NotifyListeners",again)
                tick()
                """);
        }
        var a=host.DoString("return result.CriticalRoll").Number;
        var b=host.DoString("return again.CriticalRoll").Number;
        check(a is >0 and <100 && b is >0 and <100 && a!=b &&
              a==guest.DoString("return result.CriticalRoll").Number &&
              b==guest.DoString("return again.CriticalRoll").Number &&
              Read(host).Battle?.Damage.Length==6 && Read(host).Matches(Read(guest)),
              "opposite native rolls and unrelated target and reason draws still give the same two hits");
        check(host.DoString("""
            local forced=rollHit(bs,0,0)
            local blocked=rollHit(bs,100,50)
            local preset=object(719,"preset")
            preset.ValueState_CriticalHitRoll=2 preset.IsCriticalHit=true preset.CriticalRoll=87
            threshold(preset,40)
            return forced.CriticalRoll==0 and blocked.CriticalRoll==100 and preset.CriticalRoll==87
                and rollHit(object(716,"unknown"),14,80).CriticalRoll==14
            """).Boolean,"forced endpoints, prior critical decisions and unrelated targets stay native");
        check(host.DoString("return rollHit(bs,7,50).CriticalRoll").Number==
              guest.DoString("return rollHit(bs,85,50).CriticalRoll").Number,
            "bypassed native rolls and locked reads do not advance an ordinary occurrence");
        host.DoString("hero.CurrentActionEffectNumber=1 first=rollHit(bs,10,0) event('NotifyListeners',first) tick()");
        guest.DoString("hero.CurrentActionEffectNumber=1 first=rollHit(bs,90,100) event('NotifyListeners',first) tick()");
        check(host.DoString("return first.CriticalRoll").Number==guest.DoString("return first.CriticalRoll").Number &&
              new CombatAgreement().Blocked(Read(host),Read(guest)),
            "same draw with different stat thresholds still detects a critical conflict");
        var zero=Begin(false,"00000000");
        check(zero.DoString("return rollHit(bs,0.25,0).CriticalRoll").Number!=a, "zero seed is valid and selects a different roll");
        zero.DoString("pc.fight=false tick()");
        check(zero.DoString("return rollHit(bs,37,50).CriticalRoll==37").Boolean,"battle exit disables gameplay writes");
        zero.DoString("pc.fight=true tick() rollHit(bs,50,20,4,true) tick()");
        check(Read(zero).Conflict, "engine result contrary to the expected comparison fails closed");
        var changed=Begin(true);
        changed.DoString("setSeed('00000001')");
        check(Read(changed).Conflict && changed.DoString("return rollHit(bs,78,10).CriticalRoll==78").Boolean,
            "lobby reseed within a battle blocks further writes");
        var native=Named(false);
        check(native.DoString("return hooks.GetCriticalRollToBeat==nil").Boolean,
            "no critical gameplay hooks in an unseeded bridge");
        var interrupted=Begin(true);
        interrupted.DoString("beforeLoad()");
        check(interrupted.DoString("return rollHit(bs,79,25).CriticalRoll==79").Boolean,
            "map changes remove the previous encounter's roll context immediately");
    }

    static void ReceiptTests(Action<bool,string> check, Action<Action,string> bad)
    {
        static State Signal(Script vm, string signal)
        {
            vm.Globals["answer"]=signal;
            vm.DoString("ticket(answer) tick()");
            return Read(vm);
        }
        static Script Open(bool host)
        {
            var vm=Named(host,false);
            vm.DoString("""
                function ticket(s)
                    named("132")
                    lobby=lobby:gsub(" R132"," S12345678 "..s.."R132")
                end
                ticket("W0.0.0 ")
                tick() tick()
                if role=="join" then tick() tick() end
                boss.CurrentBattleSkill=object(912,"Counter")
                aim(ally)
                tick()
                """);
            return vm;
        }
        static (Script h,Script g) Pair()
        {
            var h=Open(true);
            var g=Open(false);
            var a=Read(h);
            var b=Read(g);
            a=Signal(h,a.WindupSignal(b)!);
            b=Signal(g,b.WindupSignal(a)!);
            Signal(h,a.WindupSignal(b)!);
            Signal(g,b.WindupSignal(a)!);
            return (h,g);
        }
        static State Contact(Script vm,string kind)
        {
            vm.Globals["kind"]=kind;
            vm.DoString("enemyHit(kind) tick() tick()");
            return Read(vm);
        }
        static Script Selector(bool host,string actor,string first,string second)
        {
            var vm=Named(host,false);
            vm.Globals["enemyClass"]=actor;
            vm.Globals["first"]=first;
            vm.Globals["second"]=second;
            vm.DoString("""
                campaign.poll=function() end
                named("111")
                lobby=lobby:gsub(" paired ",role=="host" and " campaignhost " or " campaignjoin ")
                lobby=lobby:gsub(" R111"," S0000882E W0.0.0 R111")
                function boss:GetClass() return object(14,enemyClass) end
                aim(ally)
                tick() tick() tick() tick()
                local mgr=boss.BattleManagerReference
                mgr.CurrentCharacter=boss
                local id="GUID_2_DFA374874639D7D56F0B8E8613D03461"
                local label="DebugName_5_D63B100D4FC5622781141188F0888B8E"
                local localId=role=="host" and 13 or 44
                local function original(i) return {[id]={A=localId,B=i,C=14,D=i},[label]="skill"..i} end
                boss[first],boss[second]=original(1),original(2)
                local ctx={get=function() return boss end}
                function selectMove(turn)
                    mgr.TurnCount=turn
                    hooks.ClearActionEffectNumber(ctx,{get=function() return "PerformActionByAIInternal" end})
                    local result=boss[first][id].B
                    assert(boss[second][id].B==result and boss[second][label]==boss[first][label])
                    assert(boss[first][id].A==localId and boss[second][id].A==localId)
                    hooks.PerformActionByAI_Internal(ctx)
                    assert(boss[first][id].B==1 and boss[second][id].B==2)
                    assert(boss[first][label]=="skill1" and boss[second][label]=="skill2")
                    return result
                end
                """);
            return vm;
        }
        var selectors=File.ReadLines(Path.Combine(AppContext.BaseDirectory,"Bridge","battle.lua"))
            .Select(s=>s.Trim()).Where(s=>s.StartsWith("BP_EnemyBattle_") && s.Contains("_C={")).ToArray();
        check(selectors.Length==12,"only the reviewed two-way enemies are routed");
        foreach (var line in selectors)
        {
            var spec=line.Split('"');
            var actor=spec[0].Split('=')[0];
            var hostAI=Selector(true,actor,spec[3],spec[5]);
            var guestAI=Selector(false,actor,spec[3],spec[5]);
            var chosen=new HashSet<int>();
            for(int n=1;n<=24;n++)
            {
                var left=hostAI.Call(hostAI.Globals["selectMove"],n).Number;
                var right=guestAI.Call(guestAI.Globals["selectMove"],n).Number;
                if (left!=right) throw new InvalidDataException("Different local move "+actor);
                chosen.Add((int)left);
            }
            check(chosen.SetEquals([1,2]),actor+" both native draws use the shared move and restore local handles");
        }
        static Script Ramasseur(bool host)
        {
            var vm=Selector(host,"BP_EnemyBattle_Ramasseur_C","Skill Handle_Combo1","Skill Handle_Combo2");
            vm.DoString("""
                boss.FlipFlopA=role=="host"
                local mgr=boss.BattleManagerReference
                local ctx={get=function() return boss end}
                function alternate(turn)
                    mgr.TurnCount=turn
                    hooks.ClearActionEffectNumber(ctx,{get=function() return "PerformActionByAIInternal" end})
                    local selected=boss.FlipFlopA
                    boss.FlipFlopA=not selected
                    hooks.PerformActionByAI_Internal(ctx)
                    return selected
                end
                """);
            return vm;
        }
        var ramLeft=Ramasseur(true);
        var ramRight=Ramasseur(false);
        bool? priorRam=null;
        foreach(int turn in new[]{14,19,32,33})
        {
            bool left=ramLeft.Call(ramLeft.Globals["alternate"],turn).Boolean;
            bool right=ramRight.Call(ramRight.Globals["alternate"],turn).Boolean;
            check(left==right && left!=priorRam,"Ramasseur alternates after one shared choice on turn "+turn);
            priorRam=left;
        }
        ramLeft.DoString("boss.FlipFlopA=not boss.FlipFlopA alternate(40) tick()");
        check(Read(ramLeft).Conflict,"changed local Ramasseur branch withdraws control");
        static Script Cruler(bool host)
        {
            var vm=Named(host,false);
            vm.DoString("""
                campaign.poll=function() end
                named("111")
                lobby=lobby:gsub(" paired ",role=="host" and " campaignhost " or " campaignjoin ")
                lobby=lobby:gsub(" R111"," S00000006 W0.0.0 R111")
                function boss:GetClass() return object(14,"BP_EnemyBattle_Cruler_C") end
                aim(ally)
                tick() tick() tick() tick()
                local mgr=boss.BattleManagerReference
                mgr.CurrentCharacter=boss
                local other,stats=make(63,"Other",3,true)
                mgr.Enemies=array(boss)
                mgr.Enemies[2]=other
                local keys={"SkillHandleShieldTeam","Skill Handle_Hammer2xCombo","Skill Handle_JumpCombo"}
                local id="GUID_2_DFA374874639D7D56F0B8E8613D03461"
                local label="DebugName_5_D63B100D4FC5622781141188F0888B8E"
                local localId=role=="host" and 13 or 44
                for i,k in ipairs(keys) do boss[k]={[id]={A=localId,B=i,C=14,D=i},[label]="skill"..i} end
                local ctx={get=function() return boss end}
                function cruler(turn,tutorial,can,hp,shield,inherited)
                    mgr.TurnCount=turn
                    boss.ShouldPlayTutorial=tutorial
                    boss.CanApplyShield=can
                    stats.CurrentHP,stats.CurrentShieldPoints=hp,shield
                    stats.PuppetedBy=inherited and hs or nil
                    hooks.ClearActionEffectNumber(ctx,{get=function() return "PerformActionByAIInternal" end})
                    local result=boss[keys[1]][id].B
                    for _,k in ipairs(keys) do
                        assert(boss[k][id].B==result and boss[k][label]=="skill"..result)
                        assert(boss[k][id].A==localId)
                    end
                    hooks.PerformActionByAI_Internal(ctx)
                    for i,k in ipairs(keys) do assert(boss[k][id].B==i and boss[k][label]=="skill"..i) end
                    return result
                end
                """);
            return vm;
        }
        var ch=Cruler(true);
        var cg=Cruler(false);
        var moves=new HashSet<int>();
        for (int turn=1;turn<=32;turn++)
        {
            int Move(Script vm,bool tutorial=false,bool can=true,int hp=1,int shield=0,bool inherited=false) =>
                (int)vm.Call(vm.Globals["cruler"],turn,tutorial,can,hp,shield,inherited).Number;
            int full=Move(ch);
            int fallback=Move(ch,can:false);
            moves.Add(full);
            if (Move(cg)!=full || Move(cg,tutorial:true)!=3 || fallback==1 ||
                Move(cg,hp:0)!=fallback || Move(ch,shield:1)!=fallback || Move(ch,inherited:true)!=fallback)
                throw new InvalidDataException("Cruler used an ineligible branch");
        }
        check(moves.SetEquals([1,2,3]),"Cruler selects legal shared moves across different local handles, tutorial and inherited shields");
        static (Script owner,Script viewer) Luster(bool host,bool admit=true)
        {
            Script Begin(bool local)
            {
                var vm=Named(local,false);
                vm.Globals["seats"]=host ? "111" : "222";
                vm.DoString("""
                    campaign.poll=function() end
                    function ticket(s)
                        named(seats)
                        lobby=lobby:gsub(" paired ",role=="host" and " campaignhost " or " campaignjoin ")
                        lobby=lobby:gsub(" R"..seats," S12345678 "..s.."R"..seats)
                    end
                    clock=0 presses=0 cameraHit=true
                    function boss:GetClass() return object(14,"BP_EnemyBattle_Luster_C") end
                    aim(ally)
                    ticket("W0.0.0 ") tick() tick()
                    if role=="join" then tick() tick() end
                    function boss.CurrentComboSequence.LevelSequenceActor:GetSequence()
                        return object(500,"SEQ_LusterMeleeCombo_Simple")
                    end
                    function seq:GetCurrentTime()
                        return {Time={FrameNumber={Value=clock},SubFrame=0},Rate={Numerator=1000,Denominator=1}}
                    end
                    function ally:TryStartParry() presses=presses+1 self.IsParrying=true end
                    function ally:TryStartDodge() presses=presses+1 self.IsDodging=true end
                    function exerciseAI()
                        local mgr=boss.BattleManagerReference
                        local previous=mgr.CurrentCharacter
                        mgr.CurrentCharacter=boss
                        local id="GUID_2_DFA374874639D7D56F0B8E8613D03461"
                        local label="DebugName_5_D63B100D4FC5622781141188F0888B8E"
                        local a,b="Skill Handle_3HitCombo","Skill Handle_UnleashFury"
                        local left=role=="host" and 1 or 3
                        boss[a]={[id]={A=left,B=1,C=2,D=4},[label]="3 hit combo"}
                        boss[b]={[id]={A=left+1,B=6,C=7,D=8},[label]="Unleash fury"}
                        local ctx={get=function() return boss end}
                        local function clear(why)
                            hooks.ClearActionEffectNumber(ctx,{get=function() return why end})
                        end
                        clear("ExecuteSkillEvent")
                        assert(boss[a][id].D==4 and boss[b][id].D==8)
                        clear("PerformActionByAIInternal")
                        clear("ExecuteSkillEvent")
                        assert(boss[a][id].A==boss[b][id].A and boss[a][id].D==boss[b][id].D)
                        assert(boss[a][label]==boss[b][label])
                        local chosen=boss[a][id].D
                        hooks.PerformActionByAI_Internal(ctx)
                        assert(boss[a][id].A==left and boss[b][id].A==left+1)
                        assert(boss[a][id].D==4 and boss[b][id].D==8)
                        assert(boss[a][label]=="3 hit combo" and boss[b][label]=="Unleash fury")
                        mgr.CurrentCharacter=previous
                        return chosen
                    end
                    tick()
                    """);
                return vm;
            }
            var h=Begin(true);
            var g=Begin(false);
            if (!admit) return host ? (h,g) : (g,h);
            var a=Read(h);
            var b=Read(g);
            a=Signal(h,a.WindupSignal(b)!);
            b=Signal(g,b.WindupSignal(a)!);
            Signal(h,a.WindupSignal(b)!);
            Signal(g,b.WindupSignal(a)!);
            var view=host ? g : h;
            view.DoString("timer() clock=1800 tick() assert(paused)");
            return (host?h:g,view);
        }
        foreach (var host in new[]{false,true})
        {
            var (owner,viewer)=Luster(host);
            var waitingViewer=Read(viewer);
            var local=Read(owner);
            check(owner.DoString("return exerciseAI()").Number==viewer.DoString("return exerciseAI()").Number,
                "both local random branches use the same host-seeded move while each game restores its own handles");
            check(DefensePlayback.Eligible(waitingViewer) && waitingViewer.Matches(local) &&
                DefensePlayback.Signal(waitingViewer,local,PadLayout.Pair)==null,
                "a pending defense has no inferred result");
            owner.DoString("clock=2035 receive(as,false,false,true) tick() assert(paused)");
            var parry=Read(owner);
            var order=DefensePlayback.Signal(waitingViewer,parry,PadLayout.Pair)!;
            check(order?.EndsWith(".1.p W0.0.0 ")==true &&
                DefensePlayback.Signal(parry,waitingViewer,PadLayout.Pair)==null &&
                DefensePlayback.Signal(waitingViewer,State.Parse(parry.Text.Replace("SEQ_LusterMeleeCombo_Simple","Other")),PadLayout.Pair)==null,
                "only the owner can report a matching Luster contact");
            Signal(viewer,order!.Replace(".1.p ", ".2.p "));
            check(viewer.DoString("return paused and presses==0").Boolean,
                "a later beat cannot release a held viewer");
            Signal(viewer,order);
            viewer.DoString("clock=1950 tick() tick() assert(presses==1 and ally.IsParrying) receive(as,false,false,true) tick()");
            var matched=Read(viewer);
            check(matched.Matches(parry) && viewer.DoString("return paused").Boolean,
                "the observer waits for native parry confirmation after one press");
            Signal(viewer,DefensePlayback.Signal(matched,parry,PadLayout.Pair)!);
            Signal(owner,DefensePlayback.Signal(parry,matched,PadLayout.Pair)!);
            check(owner.DoString("return not paused and presses==0").Boolean &&
                viewer.DoString("return not paused and presses==1").Boolean,
                "both defended copies resume only after the matched response");
            viewer.DoString("clock=3450 tick() assert(paused)");
            Signal(viewer,order);
            check(viewer.DoString("return paused and presses==1").Boolean,
                "a prior parry cannot be reused on the next strike");
            owner.DoString("clock=3680 receive(as,false,true,false) tick()");
            var dodge=Read(owner);
            Signal(viewer,DefensePlayback.Signal(Read(viewer),dodge,PadLayout.Pair)!);
            viewer.DoString("clock=3580 tick() tick() assert(presses==2 and ally.IsDodging) receive(as,false,true,false) tick()");
            var dodged=Read(viewer);
            Signal(viewer,DefensePlayback.Signal(dodged,dodge,PadLayout.Pair)!);
            Signal(owner,DefensePlayback.Signal(dodge,dodged,PadLayout.Pair)!);
            check(dodged.Matches(dodge) && viewer.DoString("return not paused and presses==2").Boolean,
                "native dodge follows the agreed parry on the second Luster contact");
            var (src,mirror)=Luster(host);
            src.DoString("enemyHit('hit')");
            check(src.DoString("return paused and seq.rate==0.01").Boolean,
                "living Luster contact holds the world before the next bridge poll");
            src.DoString("tick() tick()");
            var impact=Read(src);
            var proceed=DefensePlayback.Signal(Read(mirror),impact,PadLayout.Pair);
            check(proceed?.Contains(".1.h W")==true && impact.Battle?.Hit?.Phase=='p',
                "an observed miss allows contact only with a fresh native damage proposal");
            Signal(mirror,proceed!);
            var mirrored=Contact(mirror,"hit");
            var (left,right)=host ? (src,mirror) : (mirror,src);
            var (l,r)=host ? (impact,mirrored) : (mirrored,impact);
            r=Signal(right,HitReceipt.Signal(r,l)!);
            l=Signal(left,HitReceipt.Signal(l,r)!);
            r=Signal(right,HitReceipt.Signal(r,l)!);
            check(l.Matches(r) && mirror.DoString("return presses==0 and not paused").Boolean,
                "the observer still owes both releases after a recorded miss");
        }
        var (absent,expired)=Luster(true);
        expired.DoString("hitWatchdog() tick()");
        check(Read(expired).Conflict && expired.DoString("return not paused and presses==0").Boolean &&
            !Read(absent).Conflict,"missing evidence stops playback without manufacturing a hit");
        var (lateOwner,lateViewer)=Luster(false,false);
        lateOwner.DoString("watchdog() tick() tick()");
        lateViewer.DoString("paused=false tick() tick()");
        check(Read(lateOwner).Conflict && Read(lateViewer).Conflict &&
            lateOwner.DoString("return not paused and seq.rate==1 and presses==0").Boolean &&
            lateViewer.DoString("return not paused and seq.rate==1 and presses==0").Boolean,
            "neither a timed-out campaign opening nor a lost pause can fall back to pad mirroring");
        var (orphan,abandoned)=Luster(false);
        orphan.DoString("clock=2035 receive(as,false,false,true) tick()");
        Signal(abandoned,DefensePlayback.Signal(Read(abandoned),Read(orphan),PadLayout.Pair)!);
        abandoned.DoString("clock=1950 tick() assert(presses==1) seq.IsPlaying=function() return false end tick() tick()");
        check(Read(abandoned).Conflict && abandoned.DoString("return presses==1 and not paused").Boolean,
            "a camera change before the approved native response stops the campaign");
        var (tooLate,lateHit)=Luster(true);
        var missed=Contact(tooLate,"hit");
        lateHit.DoString("clock=2040");
        var refused=Signal(lateHit,DefensePlayback.Signal(Read(lateHit),missed,PadLayout.Pair)!);
        check(refused.Conflict && lateHit.DoString("return not paused and presses==0").Boolean,
            "a late damage proposal cannot release a viewer that already crossed contact");
        var (h,g)=Pair();
        var a=Contact(h,"hit");
        var b=Contact(g,"hit");
        check(h.DoString("return paused").Boolean && g.DoString("return paused").Boolean,
            "the independent camera timer is held while both games agree on the hit");
        var differentDefense=new CombatAgreement();
        var parried=State.Parse(b.Text.Replace(":"+b.Battle!.Reactions+":",":p3:"));
        check(parried.Battle!.Reactions!=b.Battle.Reactions &&
            differentDefense.Blocked(a,parried) && differentDefense.FirstConflict?.StartsWith("Defense 1 turn ")==true &&
            differentDefense.Blocked(a,b),"a parry against a registered hit names the first reaction and stays blocked");
        check(a.Battle?.Hit is {Phase:'p',Serial:1} && b.Battle?.Hit is {Phase:'p'} &&
            !b.Matches(a) && !b.CanInstall(a) && h.DoString("return seq.rate==0.01").Boolean,
            "post-hit hold prevents early corrections and remote controls");
        check(HitReceipt.Signal(a,b)==null && HitReceipt.Signal(b,a)!=null,
            "only the guest may echo a matching host observation");
        var before=Signal(g,"I1.1.1.3 W0.0.0 ");
        check(before.Battle?.Hit==b.Battle!.Hit && g.DoString("return seq.rate==0.01").Boolean,
            "stale ticket cannot release the next hit");
        var ack=Signal(g,HitReceipt.Signal(b,a)!);
        check(ack.Battle?.Hit?.Phase=='a' && !ack.CanInstall(a) && !ack.Matches(a),
            "guest echo is not a host commit");
        var commit=Signal(h,HitReceipt.Signal(a,ack)!);
        check(commit.Battle?.Hit?.Phase=='r' && h.DoString("return seq.rate==1").Boolean &&
            g.DoString("return seq.rate==0.01").Boolean && !commit.Matches(ack),
            "host commits only after observing the guest echo");
        var live=Signal(g,HitReceipt.Signal(ack,commit)!);
        check(h.DoString("return not paused").Boolean && g.DoString("return not paused").Boolean,
            "each world clock is released after its own receipt");
        check(live.Matches(commit) && live.CanInstall(commit) && g.DoString("return seq.rate==1").Boolean,
            "matched host commit releases the guest sequence and controls");
        var audit=new DualMonitor(_=>{});
        audit.Observe(true,commit);
        audit.Observe(false,live);
        check(audit.Confirmed==0,"dual observer never counts release markers without the proposals");
        audit.Observe(false,b);
        audit.Observe(true,a);
        audit.Observe(false,ack);
        audit.Observe(true,commit);
        check(audit.Confirmed==0,"dual observer waits for the actual guest release");
        audit.Observe(false,live);
        audit.Observe(false,live);
        audit.Observe(true,commit);
        check(audit.Confirmed==1,"dual observer counts a complete reciprocal hit exchange once");
        {
            var (left,right)=Pair();
            right.DoString("testLoss=3.25");
            var host=Contact(left,"hit");
            var guest=Contact(right,"hit");
            var order=HostImpact.Resolve(host,guest,1);
            check(order is { Before:10, After:8, Key:{ Target:3, Revision:0, Ordinal:1 } } &&
                guest.Vitals!=host.Vitals && !new CombatAgreement().Blocked(guest,host),
                "ordinary living hit permits only the host's native amount despite divergent guest HP");
            var key=order!.Key;
            var report=new DefenseReport(key,key.Seat==1,'h');
            check(HostImpact.Decide(key,null,1,10,2)==null &&
                HostImpact.Decide(key,report with {FromHost=!report.FromHost},1,10,2)==null &&
                HostImpact.Decide(key,report with {Result='p'},1,10,2)==null &&
                HostImpact.Decide(key,report with {Key=key with {Target=2}},1,10,2)==null &&
                HostImpact.Decide(key,report with {Key=key with {Map="A@99"}},1,10,2)==null &&
                HostImpact.Decide(key,report with {Key=key with {Revision=1}},1,10,2)==null,
                "missing, disowned, contradictory, retargeted, reloaded or out-of-order reactions have no authority");
            var badAp=State.Parse(guest.Text.Replace("6.750000:1.000000","6.750000:2.000000"));
            check(HitReceipt.Conflict(host,badAp) && HitReceipt.Signal(badAp,host)==null,
                "a valid HP difference does not permit AP drift");
            var seen=new DualMonitor(_=>{});
            seen.Observe(true,host);
            seen.Observe(false,guest);
            string offer=HitReceipt.Signal(guest,host)!;
            var accepted=Signal(right,offer);
            seen.Observe(false,accepted);
            check(accepted.Battle?.Hit?.Outcome==order.Token && accepted.Vitals==guest.Vitals &&
                Signal(right,offer).Vitals==guest.Vitals && right.DoString("return as.CurrentHP==6.75").Boolean,
                "receiving the proposal twice does not install the host's outcome");
            var lie=State.Parse(accepted.Text.Replace(order.Token,order.Token[..4]+"7.000000"));
            check(HitReceipt.Conflict(host,lie) && HitReceipt.Signal(host,lie)==null,
                "an altered damage echo cannot generate a host commit");
            var final=Signal(left,HitReceipt.Signal(host,accepted)!);
            seen.Observe(true,final);
            string release=HitReceipt.Signal(accepted,final)!;
            var settled=Signal(right,release);
            seen.Observe(false,settled);
            check(final.Matches(settled) && final.Vitals==settled.Vitals && seen.Confirmed==1 &&
                settled.Battle?.Hit is {Phase:'r',Serial:1} && right.DoString("return as.CurrentHP==8 and as.CurrentAP==1 and as.CurrentShieldPoints==1").Boolean,
                "host release settles HP once with matching damage, shields, AP, life and revision");
            right.DoString("as.CurrentHP=7");
            Signal(right,release);
            check(right.DoString("return as.CurrentHP==7 and seq.rate==1").Boolean,
                "late duplicate release cannot overwrite a subsequent native HP change");
        }
        string proposal=a.Text.Split('~')[1].Split(' ')[0];
        bad(()=>State.Parse(a.Text.Replace(proposal,proposal+",1")),"reject trailing receipt fields");
        bad(()=>State.Parse(a.Text.Replace("~p,1,", "~a,1,")),"reject host-sent guest echo");
        bad(()=>State.Parse(a.Text.Replace("~p,1,", "~p,0,")),"reject invalid receipt serial");
        bad(()=>State.Parse(a.Text.Replace(":a"+a.Battle!.Opening!.Start+".",":x"+a.Battle.Opening.Start+".")),
            "a missed opening cannot propose a living target's hit");
        bad(()=>State.Parse(a.Text.Replace(proposal,proposal.Replace("8.000000","8e0"))),"reject noncanonical hit HP");
        var forged=State.Parse(a.Text.Replace("10.000000:1.000000","9.000000:1.000000"));
        check(new CombatAgreement().Blocked(b,forged),"same critical flag cannot hide different ally HP");
        // Clea's Tower, draw 74.740878. Both native comparisons missed
        // even though the effective thresholds differed by 25 points.
        static State Chance(State sample,string threshold)
        {
            string old=sample.Text.Split('~')[1].Split(' ')[0];
            string[] fields=old.Split(',');
            fields[8]="3210096246";
            fields[9]=threshold;
            string history=sample.Battle!.Damage;
            return State.Parse(sample.Text.Replace(old,string.Join(',',fields))
                .Replace("#"+history,"#"+history[..^1]+"0"));
        }
        var low=Chance(a,"47000000");
        var high=Chance(b,"72000000");
        var rejected=new DualMonitor(_=>{});
        rejected.Observe(true,low);
        rejected.Observe(false,high);
        rejected.Observe(false,ack);
        rejected.Observe(true,commit);
        rejected.Observe(false,live);
        check(rejected.Confirmed==0,"dual observer never credits a contradictory proposal pair");
        check(low.Battle!.Damage==high.Battle!.Damage && new CombatAgreement().Blocked(low,high) &&
              HitReceipt.Signal(high,low)==null && HitReceipt.Signal(Chance(b,"47000000"),low)!=null,
            "matching critical results cannot hide 47 versus 72 percent thresholds on a checked hit");
        var wrongShield=State.Parse(a.Text.Replace(proposal,proposal[..^1]+"2"));
        var disagreement=new CombatAgreement();
        check(disagreement.Blocked(b,wrongShield) && disagreement.Blocked(live,commit) &&
              HitReceipt.Signal(b,wrongShield)==null,"unmatched shield reports latch a conflict through later turns");
        foreach(var vm in new[]{h,g}) vm.DoString("oldTimer=hitWatchdog as.CurrentHP=8.5");
        var next=Contact(h,"shield");
        var later=Contact(g,"shield");
        check(next.Battle?.Hit?.Serial==2 && later.Battle?.Hit?.Serial==2 && next.Battle.Hit.Evidence.Contains(",8.500000,8.500000,") &&
            g.DoString("oldTimer() return seq.rate==0.01").Boolean,"new hit ignores old timer and stale lobby release");
        var echo=Signal(g,HitReceipt.Signal(later,next)!);
        var stop=Signal(h,HitReceipt.Signal(next,echo)!);
        check(Signal(g,HitReceipt.Signal(echo,stop)!).Matches(stop),"second shielded impact commits once");
        {
            var (leftEffect,rightEffect)=Pair();
            const string start="cameraHit=true enemyHit('hit') boss.CurrentActionEffectNumber=";
            const string returned=" event('ActivateActionEffect',boss)";
            foreach (var vm in new[]{leftEffect,rightEffect}) vm.DoString(start+"1"+returned+" tick() tick()");
            check(Read(leftEffect).Battle?.Hit is {Phase:'p'} && HitReceipt.Signal(Read(rightEffect),Read(leftEffect))!=null,
                "native action effect can increment once after damage returns on both games");
            foreach (var ending in new[]{"1","1 event('ActivateActionEffect',ally)","2"+returned,"1"+returned+returned})
            {
                var (badEffect,_)=Pair();
                badEffect.DoString(start+ending+" tick() tick()");
                check(Read(badEffect).Conflict,"unverified effect step cannot advance the receipt "+ending);
            }
        }
        var (ko,revived)=Pair();
        var (silent,_)=Pair();
        silent.DoString("enemyHit('silent') tick() tick()");
        check(silent.DoString("return line:find('idle waiting for hit callbacks')~=nil and seq.rate==0.01").Boolean,
            "a missing ReceiveDamage result withholds even a stable HP proposal");
        silent.DoString("hitWatchdog() tick()");
        check(Read(silent).Conflict && silent.DoString("return seq.rate==1").Boolean,
            "a silent hit times out without authorizing a miss");
        foreach(var vm in new[]{ko,revived})
        {
            vm.DoString("enemyHit('death') tick() tick()");
            check(vm.DoString("return line:find('idle waiting for hit callbacks')~=nil and seq.rate==0.01").Boolean,
                "pending native revival withholds the offer");
            vm.DoString("revive() tick() tick()");
        }
        check(Read(ko).Battle is { Events:"d3,r3", Opening.Phase:'a' } && HitReceipt.Signal(Read(revived),Read(ko))!=null,
            "native death and internal revival survive the hit hold");
        var (queuedHost,queuedGuest)=Pair();
        foreach(var vm in new[]{queuedHost,queuedGuest})
            vm.DoString("""
                enemyHit("death")
                as.NextResurrectParameters={
                    TargetCharacter_9_72D2022545E79C284083B4938E31215C=as,
                    SourceCharacter_7_FF361FF84BB086090F8FCE9467E3746F=hs,
                    HPPercentage_6_3E862F8B4E6FCAAF92232E82C9DFABF7=0.5}
                ally.BattleManagerReference.PendingResurrects=array(as)
                tick() tick()
                """);
        var qh=Read(queuedHost);
        var qg=Read(queuedGuest);
        check(qh.Battle?.Hit is {Phase:'p',Outcome:null} qr && qr.Evidence.EndsWith(",q3.2.0.5") &&
            HitReceipt.Signal(qg,qh)!=null && HostImpact.Resolve(qh,qg,1)==null,
            "equal native resurrection queues confirm the knockout without writing HP");
        foreach(var change in new[]{"",",q3.3.0.5",",q3.2.0.25"})
            check(HitReceipt.Conflict(qh,State.Parse(qg.Text.Replace(",q3.2.0.5",change))),
                "missing or changed queued revival cannot release damage");
        foreach(var invalid in new[]{"q2.2.0.5","q3.0.0.5","q3.4.0.5","q3.2.0","q3.2.NaN",
            "q3.2.1e999","q3.2.-0.5","q3.2.0.5,q3.2.0.5"})
            bad(()=>State.Parse(qh.Text.Replace("q3.2.0.5",invalid)),"invalid queued request "+invalid);
        var (multiple,otherQueue)=Pair();
        foreach (var vm in new[]{multiple,otherQueue})
        {
            vm.DoString("""
                enemyHit("death")
                as.NextResurrectParameters={
                    TargetCharacter_9_72D2022545E79C284083B4938E31215C=as,
                    SourceCharacter_7_FF361FF84BB086090F8FCE9467E3746F=hs,
                    HPPercentage_6_3E862F8B4E6FCAAF92232E82C9DFABF7=0.5}
                ally.BattleManagerReference.PendingResurrects=array(hs)
                """);
            if (vm==multiple) vm.DoString("ally.BattleManagerReference.PendingResurrects[2]=as");
            vm.DoString("tick() tick()");
            check(vm.DoString("return line:find('idle waiting for hit callbacks')~=nil and as.CurrentHP==0").Boolean,
                "unrelated and multiple pending entries keep the damaged hero's callback pending");
        }
        var qa=Signal(queuedGuest,HitReceipt.Signal(qg,qh)!);
        var qc=Signal(queuedHost,HitReceipt.Signal(qh,qa)!);
        var qd=Signal(queuedGuest,HitReceipt.Signal(qa,qc)!);
        check(qd.Matches(qc) && qd.Battle?.Events=="d3" && queuedGuest.DoString(
            "return as.CurrentHP==0 and not paused and #ally.BattleManagerReference.PendingResurrects==1").Boolean,
            "after the confirmed KO the game still owns the queue and the hero remains dead");
        foreach(var vm in new[]{queuedHost,queuedGuest})
            vm.DoString("ally.BattleManagerReference.PendingResurrects=array(nil) revive() tick() tick()");
        check(Read(queuedHost).Battle?.Events=="d3,r3" && Read(queuedHost).Matches(Read(queuedGuest)),
            "the later native revival appears once in both histories");
        var (lastHost,lastGuest)=Pair();
        foreach (var vm in new[]{lastHost,lastGuest}) vm.DoString("enemyHit('death',65,true) tick() tick()");
        check(Read(lastHost).Battle is { Events:"d3", Cue:'-', Hit.Phase:'p' } &&
              HitReceipt.Signal(Read(lastGuest),Read(lastHost))!=null,
            "a knockout that clears the live target can still confirm its damage and shield effect");
        ko.DoString("hitWatchdog() tick()");
        check(Read(ko).Conflict && ko.DoString("return not paused and seq.rate==1").Boolean,
            "missing echo restores animation and suspends co-op");
        revived.DoString("beforeLoad() hitWatchdog() afterLoad() tick() tick()");
        check(!Read(revived).Conflict && revived.DoString("return not paused and (seq.rate==0.01 or seq.rate==1)").Boolean,
            "map change discards held receipt and expired callbacks");
        var (cancelled,incomplete)=Pair();
        check(Contact(cancelled,"parry").Battle is {Hit:null,Reactions:"p3"} &&
            Contact(incomplete,"missing").Conflict,"parry bypasses damage, incomplete raw callback chain fails closed");
        var (overlap,edited)=Pair();
        overlap.DoString("enemyHit('shield') enemyHit('shield') tick()");
        check(Read(overlap).Conflict && overlap.DoString("return seq.rate==1").Boolean,
            "two synchronous notifications cannot overwrite a pending hit");
        Contact(edited,"hit");
        edited.DoString("seq.rate=0.5 hitWatchdog() tick()");
        check(Read(edited).Conflict && edited.DoString("return seq.rate==0.5").Boolean,
            "timeout leaves another owner's sequence rate untouched");
    }

    static void DamageTests(Action<bool,string> check, Action<Action,string> bad)
    {
        var host=Start(true);
        var guest=Start(false);
        guest.DoString("aim(hero) notify(object(677,'other'),4,true) tick()");
        host.DoString("hs.CurrentHP=5 notify(hs,4,true) tick()");
        var critical=Read(host);
        var waiting=Read(guest);
        check(critical.Battle?.Damage=="041" && waiting.Battle?.Damage=="" &&
            !waiting.Matches(critical) && !waiting.CanInstall(critical),
            "skip unrelated damage and suspend early corrections until the peer sees the hit");
        using var player=new Fake(waiting,default);
        LinkStatus? status=null;
        var relay=new Session(false,player,_=>{},s=>status=s);
        var press=new PadState(0x100,0,0,0,0,0,0);
        relay.Step(1000,new(10,989,press,critical));
        check(status?.Phase=="damage" && player.Update==null && player.Output==default,
            "a shorter damage history waits with neutral controls");
        guest.DoString("notify(hs,4,1) tick()");
        player.Scene=Read(guest);
        relay.Step(1010,new(20,1000,press,critical));
        check(status?.Phase=="live" && player.Update==critical && player.Output==press,
            "the same late critical result restores both input and host corrections");
        foreach (string malformed in new[] {"", "04", "042", "0a1", "041#040", new string('0',1539)})
            bad(()=>State.Parse(critical.Text.Replace("#041","#"+malformed)), "reject malformed damage history");

        var other=Start(false);
        other.DoString("aim(hero) notify(hs,4,false) tick()");
        var ordinary=Read(other);
        using (var stopped=new Fake(ordinary,default))
        {
            LinkStatus? why=null;
            var trial=new Session(false,stopped,_=>{},s=>why=s);
            trial.Step(1000,new(10,989,press,critical));
            check(why is { Phase:"conflict", FirstConflict:"Critical hit 1" } &&
                Lobby.ConnectionNote(why).Contains("Critical hit 1") && stopped.Output==default && stopped.Update==null,
                "name the first contradictory critical hit and stop all controls");
            stopped.Scene=null;
            trial.Step(1900);
            check(why is { Phase:"conflict", FirstConflict:"Critical hit 1" } &&
                stopped.Output==default && stopped.Update==null,
                "a subsequent stall and missing bridge cannot downgrade a terminal conflict");
        }
        var gate=new CombatAgreement();
        check(gate.Blocked(ordinary,critical) && !ordinary.CanInstall(critical) && !ordinary.Matches(critical),
            "a critical versus ordinary hit disagrees even without a windup or KO");
        Deliver(other,critical.Text);
        check(other.DoString("return hs.CurrentHP==10").Boolean, "the game thread rejects the same wrong critical result");
        host.DoString("pc.AC_jRPG_BattleManager.TurnCount=21 tick() pc.fight=false tick()");
        other.DoString("pc.AC_jRPG_BattleManager.TurnCount=17 tick() pc.fight=false tick()");
        var a=Read(host);
        var b=Read(other);
        check(a.Outcome is {LastTurn:21, Damage:"041"} && b.Outcome is {LastTurn:17, Damage:"040"} &&
            !a.Matches(b) && gate.Blocked(b,a) && new CombatAgreement().Blocked(b,a),
            "same map and position cannot hide two different battles even if final combat packets were lost");
        var equalHits=State.Parse(b.Text.Replace(":040",":041"));
        var equalTurns=State.Parse(b.Text.Replace(":17:",":21:"));
        var finalConflict=new CombatAgreement();
        check(finalConflict.Blocked(a,equalHits) && finalConflict.FirstConflict=="Final turns 21/17" &&
            finalConflict.Blocked(a,a) && finalConflict.FirstConflict=="Final turns 21/17" &&
            gate.FirstConflict=="Critical hit 1","remember the first divergent event through a later world frame");
        check(new CombatAgreement().Blocked(a,equalHits) && new CombatAgreement().Blocked(a,equalTurns),
            "different turn totals or different damage flags independently stop the relay");
        var old=State.Parse(a.Text.Replace("!1:","!2:"));
        check(!a.Matches(old) && !new CombatAgreement().Blocked(a,old), "different encounter numbers wait for the peer");
        var moved=State.Parse(a.Text.Replace(" 0.00 0.00 ", " 1.00 0.00 "));
        var prediction=new Prediction();
        prediction.Ahead(a,50,60);
        check(prediction.Ahead(moved,100,60).Matches(a), "movement prediction preserves the last battle outcome");
        Deliver(other,a.Text.Replace(" 0.00 0.00 "," 200.00 0.00 "));
        check(other.DoString("return pawn.location==nil").Boolean, "wrong result cannot move a guest after combat");
        foreach (var tail in new[] {"!0:1:040","!1:01:041","!1:2:04F","!1:2:","1:2:-"})
            bad(()=>State.Parse(a.Text.Replace("!1:21:041",tail)), "reject invalid world result "+tail);
        foreach (var vm in new[]{host,other}) vm.DoString("beforeLoad() afterLoad() tick()");
        check(Read(host).Outcome==null && Read(host).Matches(Read(other)) && !gate.Blocked(Read(other),Read(host)) &&
            gate.FirstConflict==null,
            "shared reload clears the prior battle receipt and conflict");
        guest.DoString("notify(hs,256,true) tick()");
        check(Read(guest).Conflict, "unreadable damage observations fail closed");
    }

    static void GroupTests(Action<bool,string> check, Action<Action,string> bad)
    {
        var host = Group(true, 3);
        var guest = Group(false, 3);
        check(host.DoString("return assigned(2) and battle.hint:find('P3')~=nil and seq.rate==0.125").Boolean &&
              guest.DoString("return assigned(2) and seq.rate==1 and not timer").Boolean,
              "P3 defends the whole party and only the observing PC delays its windup");
        check(Read(host).Matches(Read(guest)), "group seats agree before first hit");
        host.DoString("timer() assert(seq.rate==1) receive(hs,false,false,true) receive(as,true,false,false,true) tick()");
        var hit = Read(host);
        check(hit.Battle is { Defender: 3, Reactions: "p2" } && !Read(guest).Matches(hit) && !Read(guest).CanInstall(hit),
            "observed parry holds the link until peer confirmation and ignores simulated damage");
        guest.DoString("receive(hs,false,false,true) tick()");
        check(Read(guest).Matches(hit) && Read(guest).CanInstall(hit), "matching per-target result restores the link");
        host.DoString("receive(as,false,true,false) receive(hs,true,false,false) tick()");
        guest.DoString("receive(as,false,true,false) receive(hs,true,false,false) tick()");
        check(Read(host).Battle?.Reactions=="p2,d3,h2" && Read(host).Matches(Read(guest)),
            "several ordered defense observations survive one polling interval");
        bad(() => State.Parse(hit.Text.Replace("g3:p2", "g3:p1")), "reject enemy as a defending hero");
        bad(() => State.Parse(hit.Text.Replace("g3:p2", "g3:p2,z3")), "reject unknown defense outcome");
        bad(() => State.Parse(hit.Text.Replace("g3:p2", "g4:p2")), "reject invalid controller number");
        var a = new PadState(0x100,0,0,0,0,0,0);
        var b = new PadState(0x200,0,0,0,0,0,0);
        using var receiver = new Fake(Read(host),a) { Layout=PadLayout.TwoGuest };
        var link = new Session(true,receiver,_=>{},defender:3);
        link.Step(1000,new(10,990,new Pads(a,b),Read(guest)));
        check(receiver.Outputs==new Pads(default,b), "only designated remote pad can jump or counter");
        bad(() => link.Step(1010,new(20,1000,new Pads(a,b),State.Parse(Read(guest).Text.Replace("g3:", "g2:")))),
            "wrong defender cannot change a negotiated seat");
        host.DoString("aim(hero) tick() assert(assigned(2)) boss.CurrentBattleSkill=object(101,'Solo_C_1') tick()");
        check(host.DoString("return originalPads() and not battle.hint").Boolean && Read(host).Battle?.Defender==0,
            "hold the group seat through narrowing targets and restore custom assignments for the next skill");
        var individual = Group(true,0);
        check(individual.DoString("return originalPads() and not timer and battle.hint:find('individually')~=nil").Boolean,
            "individual defense displays group warning without changing controls or timing");
        var reset = Group(false,1);
        reset.DoString("old=timer paused=true tick() assert(originalPads() and seq.rate==1) paused=false tick() tick()");
        check(reset.DoString("old() return assigned(0) and seq.rate==0.125").Boolean, "old timer cannot release a new sequence");
        reset.DoString("beforeLoad()");
        check(reset.DoString("return originalPads() and seq.rate==1 and not battle.hint").Boolean, "map exit restores timing and assignments");
        var solo = Group(true,1);
        solo.DoString("aim(hero) bs.TargetedCharacters[2]=hero boss.AcquiredHeroTargets[2]=hero boss.CurrentBattleSkill=object(404,'Solo') tick()");
        check(solo.DoString("return originalPads() and not battle.hint").Boolean,"duplicate targets are a single-character attack");
        solo.DoString("boss.CurrentCounterType=3 boss.CanBeCountered=false tick() assert(originalPads()) boss.CanBeCountered=true tick()");
        check(solo.DoString("return assigned(0) and battle.hint:find('P1')~=nil").Boolean,
            "active area-attack declaration warns the party before target expansion");
        solo.DoString("config.Character1Assignment=2 boss.CurrentBattleSkill=nil tick()");
        check(solo.DoString("return config.Character1Assignment==2 and config.Character2Assignment==0 and config.Character3Assignment==2").Boolean,
            "restoration preserves a newer controller edit");
    }

    public static async Task Run(Action<bool, string> check, Action<Action, string> bad)
    {
        RollTests(check);
        ReceiptTests(check,bad);
        DamageTests(check,bad);
        WindupTests(check,bad);
        GroupTests(check,bad);
        await NamedTests(check,bad);
        var host = Start(true);
        var guest = Start(false);
        host.DoString("hs.CurrentHP=5 hs.CurrentAP=4 hs.CurrentInitiative=30 hs.HasReceivedHitDuringCurrentSkill=true as.HasParriedAllHitsDuringCurrentSkill=true tick()");
        State server = Read(host), client = Read(guest);
        var pad = new PadState(0x100,0,0,0,0,0,0);
        var packet = await Packet.Read(new MemoryStream(new Packet(10, 985, pad, server).Encode()), default);
        check(packet.State == server && server.Battle is { Host: true, Targets: "2", Acquired: "2", Single: "2" }
            && client.Battle is { Host: false, Targets: "3" }, "different local target choices captured by stable roster index");
        using var h = new Fake(server,pad);
        using var g = new Fake(client,pad);
        LinkStatus? status = null;
        var hs = new Session(true,h,_ => { });
        var gs = new Session(false,g,_ => { },s => status=s);
        hs.Step(1000,new(10,985,pad,client));
        gs.Step(1000,packet);
        check(h.Output == default && h.Update == null && g.Output == default && g.Update == server
            && status?.Phase == "combat", "mismatched targeting pauses pads but allows host result on guest only");
        Deliver(guest,g.Update!.Text);
        guest.DoString("""
            assert(bs.TargetedCharacters[1]==hero and boss.AcquiredHeroTargets[1]==hero and boss.TargetedCharacter==hero)
            assert(hs.CurrentHP==5 and hs.CurrentAP==4 and hs.CurrentInitiative==30)
            assert(hs.HasReceivedHitDuringCurrentSkill and as.HasParriedAllHitsDuringCurrentSkill)
            tick()
            """);
        var aligned = Read(guest);
        check(aligned.Matches(server), "guest uses host targets, HP, AP, initiative, hit and parry result");
        g.Scene = aligned;
        gs.Step(1010,new(20,1000,pad,server));
        hs.Step(1010,new(20,1000,pad,aligned));
        check(h.Output == pad && h.Update == null && g.Output == pad, "fresh matching observations resume both controllers");
        guest.DoString("hs.CurrentHP=7");
        Deliver(guest,server.Text);
        check(guest.DoString("return hs.CurrentHP==7").Boolean,"a newer local mailbox tick cannot replay a host decision");
        bad(() => gs.Step(1020,new(30,1010,pad,State.Parse(server.Text.Replace("5.000000:4.", "6.000000:4.")))),
            "conflicting copies of one host revision rejected");
        bad(() => gs.Step(1020,new(30,1010,pad,State.Parse(server.Text.Replace("!H:1:2:", "!H:1:1:")))),
            "out-of-order host result rejected");
        bad(() => hs.Step(1020,new(30,1010,pad,server)), "guest cannot present a host result");
        gs.Step(1260,new(270,1250,pad,server));
        check(g.Output == default && g.Update == null, "duplicate observations do not extend combat freshness");
        foreach (string field in new[] { "2:2:2:d9", "2:2:2:unknown", "4:2:2:-", "2:1:2:-", "2:2:2,3:-", "2:0:2:-" })
            bad(() => State.Parse(server.Text.Replace("2:2:2:- ",field+" ")), "reject malformed target or event " + field);
        foreach (string wrong in new[] {
            server.Text.Replace("!H:1:2:", "!H:2:4:"), server.Text.Replace("Lumiere ", "Lumiere@1 "),
            server.Text.Replace(" B 4 ", " B 5 "), server.Text.Replace("Wave_C:1", "Wave_C:2"),
            server.Text.Replace("!H:", "!G:"), server.Text.Replace(":aaa:", ":aqa:") })
            check(!aligned.CanInstall(State.Parse(wrong)), "reject unrelated or transitional combat snapshot");
        host.DoString("tick()");
        var next = Read(host);
        Deliver(guest,next.Text.Replace("2:2:2:- ", "2:2:4:- "));
        check(guest.DoString("return hs.CurrentHP==7").Boolean, "Lua validates target groups before writing stats");
        Deliver(guest,next.Text.Replace("!H:1:", "!H:2:"));
        check(guest.DoString("return hs.CurrentHP==7").Boolean, "guest cannot apply a later encounter to this one");
        Deliver(guest,next.Text);
        check(guest.DoString("return hs.CurrentHP==5").Boolean, "valid snapshot follows rejected data");
        host.DoString("hs.CurrentHP=0 hero['Dead?']=true event('OnDeath',hero) tick()");
        guest.DoString("as.CurrentHP=0 ally['Dead?']=true event('OnDeath',ally) tick()");
        var ko = Read(host);
        g.Scene = Read(guest);
        gs.Step(1270,new(280,1260,pad,ko));
        check(g.Update == null && g.Output == default && status?.Phase=="life" && !g.Scene.CanInstall(ko),
            "different KO victims block combat repair and input");
        Deliver(guest,ko.Text);
        check(guest.DoString("return as.CurrentHP==0 and hs.CurrentHP==5 and ally['Dead?'] and not hero['Dead?']").Boolean,
            "guest never manufactures a knockout or a resurrection");
        var instant = Start(false);
        instant.DoString("aim(hero) event('OnDeath',hero) event('OnResurrected',hero) tick()");
        var passive = Read(instant);
        check(passive.Battle?.Events == "d2,r2" && !passive.Matches(server) && !passive.CanInstall(server),
            "death and resurrection between samples remain visible after HP has recovered");
        Deliver(instant,server.Text);
        check(instant.DoString("return hs.CurrentHP==10 and hs.CurrentAP==1").Boolean,"unmatched passive history stops writes in Lua");
        host.DoString("hs.CurrentHP=6 hero['Dead?']=false event('OnResurrected',hero) tick()");
        check(passive.Matches(Read(host)), "natural agreement on both events resumes play");
        Deliver(instant,Read(host).Text);
        check(instant.DoString("return hs.CurrentHP==6").Boolean, "living HP converges without firing passive notifications");
        instant.DoString("hs.bIsDeathQueuedForTurnEnd=true tick()");
        check(!Read(instant).Matches(Read(instant)) && !Read(instant).CanInstall(Read(host)), "queued death is never treated as settled");
        instant.DoString("pc.fight=false tick() pc.fight=true hs.bIsDeathQueuedForTurnEnd=false tick()");
        check(Read(instant).Battle is { Encounter: 2, Events: "-" } && !Read(instant).CanInstall(server),
            "same map and roster in a new encounter reset history and reject old combat");
        var wave = Start(false);
        wave.DoString("""
            aim(hero)
            as.CurrentHP=0 ally['Dead?']=true event('OnDeath',ally)
            function FindAllOf() return {boss,hero} end
            for i=1,13 do tick() end
            """);
        check(Read(wave).Battle?.Events == "d.Zed_C.2.Zed", "preserve passive evidence when a defeated actor leaves the roster");
        var fallen = Start(false);
        fallen.DoString("""
            hs.CurrentHP=0 hero['Dead?']=true event('OnDeath',hero)
            as.CurrentHP=0 ally['Dead?']=true event('OnDeath',ally) tick()
            """);
        var redirect = Read(fallen).Text.Replace("!G:", "!H:").Replace(":3:3:3:", ":2:2:2:");
        check(!Read(fallen).CanInstall(State.Parse(redirect)), "the companion never redirects revival to a different dead ally");
        Deliver(fallen,redirect);
        check(fallen.DoString("return boss.TargetedCharacter==ally and bs.TargetedCharacters[1]==ally").Boolean,
            "the game thread independently protects revival targets");
        // A game with no working death notifications must not publish a live battle.
        var clean = new Script();
        var dir = Path.Combine(AppContext.BaseDirectory,"Bridge");
        var bridge = clean.DoString(File.ReadAllText(Path.Combine(dir,"battle.lua")));
        clean.Globals["battle"] = bridge;
        check(clean.DoString("battle.enter() return battle.capture({},nil,1,true)==nil").Boolean,
            "no combat sample without the death and resurrection observers");
    }
}

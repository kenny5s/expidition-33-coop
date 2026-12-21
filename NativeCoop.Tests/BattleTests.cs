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
        foreach (var file in new[] { "sync", "battle", "menu", "campaign", "combat_trace" })
            vm.Globals[file] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", file + ".lua")));
        vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
        vm.DoString("""
            hooks={}
            function RegisterHook(path,cb) hooks[path:match(":(%w+)$")]=cb return 1,2 end
            function event(name,who) hooks[name]({get=function() return who end}) end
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
            function StaticFindObject() return {GetAllWidgetsOfClass=function() end} end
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
            function ExecuteWithDelay(ms,f) assert(ms==91) timer=f end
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

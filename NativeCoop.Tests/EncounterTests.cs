using MoonSharp.Interpreter;
using NativeCoop;
using RemotePlay;

internal static class EncounterTests
{
    const string Map="Level_Side_CleasTower@1";
    const string Choice=" B 1 choose:Verso:-:0 ";
    const string Actors=":ep:aa:00:-:-:-:-:t1:-^24.33 Eveque:100:0:0:0 Verso:100:3:1:1";
    public static State Host=>State.Parse(Map+Choice+"!H:1:102"+Actors);
    public static State Guest=>State.Parse(Map+Choice+"!G:1:59"+Actors);

    public static void Run(Action<bool,string> check,Action<Action,string> bad)
    {
        var world=State.Parse(Map+" W Hero 0 0 0 0 0 0 0 0");
        var monitor=new DualMonitor(_=>{});
        monitor.Observe(true,Host);
        monitor.Observe(false,State.Parse(Guest.Text.Replace(":-:t1",":-#010:t1")));
        check(monitor.DifferentDamage==(1,0,1),"private trial distinguishes unequal damage at a common choice");
        monitor.Observe(false,State.Parse(Guest.Text.Replace(":-:t1",":-#010:t1").Replace(" B 1 "," B 2 ")));
        check(monitor.DifferentDamage==null,"a different active turn cannot count as settled damage disagreement");
        var wrong=State.Parse(Guest.Text.Replace("^24.33","^1.33"));
        check(Host.Matches(Guest) && Guest.CanInstall(Host) && !Host.Matches(wrong) &&
            !wrong.CanInstall(Host) && new CombatAgreement().Blocked(Host,wrong),
            "same turn and opponents cannot conceal different painting choices");
        foreach (var invalid in new[]{"33.33","-1.3","00.3","0.34","1.0","3","1.2.3"})
            bad(()=>State.Parse(Host.Text.Replace("24.33",invalid)),"reject tower row "+invalid);
        bad(()=>State.Parse(Host.Text.Replace(Map,"World@1")),"tower selection cannot name another map");
        var forest=State.Parse(world.Text.Replace(Map,"Forest@1"));
        const string key="10.Boss_C.Boss_17.DT_Encounters.Wave_1";
        var enemy=State.Parse(Host.Text.Replace(Map,"Forest@1").Replace("^24.33","^E"+key));
        var other=State.Parse(enemy.Text.Replace("!H:","!G:").Replace("Wave_1","Wave_2"));
        check(WorldEnemy.Follow(forest,enemy)==$"E1.1.102.{key} " && WorldEnemy.Follow(world,enemy)==null &&
            WorldEnemy.Follow(forest,other)==null && !other.CanInstall(enemy) && !enemy.Matches(other) &&
            new CombatAgreement().Blocked(enemy,other),"an enemy grant binds the local actor, table, row and opening");
        foreach (string invalid in new[]{"00.A.B.C","00.A.B.C.Row/Path","20.A.B.C.D","11.A.B.C.None","11..B.C.D","10.A.B.C.D.E"})
            bad(()=>State.Parse(enemy.Text.Replace(key,invalid)),"invalid local identity "+invalid);
        bad(()=>State.Parse(enemy.Text.Replace("Forest@1",Map)),"an enemy cannot substitute for the painting");
        bad(()=>State.Parse("Forest@1 M painting"),"an unrelated map cannot report the painting");

        var h=new ChoiceWindow();
        var g=new ChoiceWindow();
        check(!h.Advance(true,Host,Guest,0,0) && h.Outgoing==59 &&
              !g.Advance(false,Guest,Host,0,0) && g.Outgoing==0 &&
              !g.Advance(false,Guest,Host,60,0) && !g.Advance(false,Guest,Host,58,0) &&
              g.Advance(false,Guest,Host,h.Outgoing,0) && h.Advance(true,Host,Guest,g.Outgoing,0),
              "host grants a matched guest revision and requires its echo before accepting a choice");
        var later=State.Parse(Guest.Text.Replace("!G:1:59","!G:1:66"));
        check(!g.Advance(false,later,Host,59,501) && g.Outgoing==0 && !h.Advance(true,Host,later,59,501) &&
            !h.Advance(true,Host,wrong,59,0) && h.Outgoing==0 && !g.Advance(false,null,Host,66,0) &&
            !g.Advance(false,later,Host,65,501),"old, mismatched and interrupted turn grants cannot travel forward");
        // Tower 7, the first hero turn after two successful enemy receipts.
        // The previous game-thread sample has the same orientation as the new one.
        static State PostHit(State state,int revision,string pair) => State.Parse(state.Text
            .Replace("!G:1:59","!G:1:"+revision).Replace("!H:1:102","!H:1:"+revision)
            .Replace(":-:t1:-^",":-#010010:t1:-~r,2,"+pair+"^"));
        var ph=PostHit(Host,2000,"1966,1691");
        var pg=PostHit(Guest,1750,"1691,1966");
        var ph2=PostHit(Host,2020,"1966,1691");
        var pg2=PostHit(Guest,1780,"1691,1966");
        check(ph.Matches(pg) && ph.Continues(ph2) && pg.Continues(pg2) && !ph.Matches(ph2)
            && !ph.Continues(PostHit(Host,2020,"1691,1966")) && !ph.Matches(PostHit(Guest,2020,"1966,1691")),
            "cross-peer tickets reverse direction only at a machine boundary");
        h=new(); g=new();
        check(!g.Advance(false,pg,ph,0,100) && !h.Advance(true,ph,pg,0,160) &&
            !g.Advance(false,pg2,ph2,1751,250) && g.Advance(false,pg2,ph2,h.Outgoing,265) &&
            h.Advance(true,ph2,pg2,g.Outgoing,340),
            "two-way approval survives thirty frames after an enemy hit and rejects unsampled observations");
        check(g.Advance(false,pg2,ph2,1750,600) && !g.Advance(false,pg2,ph2,1750,601) &&
            g.Advance(false,pg2,ph2,1780,620) && !g.Advance(false,pg2,ph2,1750,630) &&
            !g.Advance(false,null,ph2,1780,640) && !g.Advance(false,PostHit(Guest,1781,"1691,1966"),ph2,1780,650),
            "turn echoes expire even with repeated packets and cannot cross an interruption");
        check(h.Advance(true,ph2,pg2,1780,350) && !h.Advance(true,ph2,pg2,1750,360) &&
            !h.Advance(true,ph2,pg,1750,370),"a newer accepted turn echo prevents rewinding the guest clock");
        var packet=new Packet(100,50,default,Host,Grant:59,RoleRevision:31);
        foreach (var pads in new[]{0,1,2})
        {
            var read=Packet.Read(new MemoryStream(packet.Encode(pads,true)),default,pads,true).GetAwaiter().GetResult();
            check(read.Grant==59 && read.RoleRevision==31 && read.State?.Text==Host.Text,"campaign choice frame round-trips with pad count "+pads);
        }
        bad(()=>packet.Encode(),"independent sessions cannot issue campaign grants");
        bad(()=>(packet with {RoleRevision=-1}).Encode(1,true),"campaign rejects a negative role revision");
        bad(()=>(packet with {Grant=0}).Encode(1),"independent sessions cannot edit campaign roles");
        bad(()=>(packet with { State=world }).Encode(0,true),"exploration cannot grant a combat choice");
        var pad=new PadState(0x1000,0,0,0,0,0,0);
        Pads all=new(pad,pad);
        var individual=State.Parse(Host.Text.Replace("choose:Verso:-:0","act:Eveque:Wave:0").Replace("t1:-","i5:-"));
        check(CampaignControls.Filter(PadLayout.TwoGuest,false,individual,all,false)==new Pads(default,pad),
            "individual party defense excludes guest pads without a living assigned character");
        bad(()=>State.Parse(individual.Text.Replace("i5:-","i0:-")),"unassigned group cannot issue an input permission");
        var screen=State.Parse(Map+" V 10 inventory.2 -");
        const string row="row.17.2.88.1234567890ABCDEF.1.Angerim";
        State Item(string detail,int sample=25,string script="") =>
            State.Parse($"{Map} V {sample} inventory.1.{detail} -"+script);
        var focused=Item(row);
        var pending=Item(row,26,$"|1:p:26:menu.{Map}.{row}");
        var edit=Item(row,27,$"|1:p:27:menu.{Map}.edit.{row}");
        var items=Item("items");
        var followItems=new Transitions();
        check(followItems.Step(false,items,pending,10)=="N1.1.25.r.17.2 " &&
            followItems.Step(false,Item("items",26),pending,15)=="N1.1.26.r.17.2 " &&
            followItems.Step(false,Item("items",27),pending,266)==null,
            "a dropped inventory navigation is retried from the next local sample while the host offer is fresh");
        check(new Transitions().Step(false,focused,edit,11)=="N1.1.25.e.17.2 " &&
            new Transitions().Step(true,edit,edit,12)=="X1.27.c " &&
            new Transitions().Step(false,edit,Item(row,27,$"|1:c:27:menu.{Map}.edit.{row}"),13)=="X1.27.d " &&
            CampaignControls.Filter(PadLayout.TwoHost,true,focused,all,true)==default &&
            CampaignControls.Filter(PadLayout.TwoGuest,false,focused,all,true)==default,
            "explicit host menu agreement replaces raw pad replay on the inventory panel");
        foreach(var change in new[]{row.Replace(".17.",".16."),row.Replace(".2.",".3."),
            row.Replace("88.","89."),row.Replace("ABC","AAC"),row.Replace(".1.",".0."),row.Replace("Angerim","Other")})
        {
            var gate=new Transitions();
            var stale=Item(change);
            check(!focused.Matches(stale) && new Transitions().Step(false,stale,edit,11)==null &&
                gate.Step(true,edit,Item(change,28,$"|1:p:28:menu.{Map}.edit.{row}"),12)==null && gate.Failed,
                "identical page and ticket cannot mask stale row "+change);
        }
        foreach(var invalid in new[]{"row.1.2.1.1234567890ABCDEF.1.Foo",row.Replace(".17.",".0."),
            row.Replace("DEF","def"),row.Replace("Angerim","None"),row.Replace("Angerim","X.Y")})
            bad(()=>Item(invalid),"invalid inventory identity "+invalid);
        var win=State.Parse(Map+" V 70 result.1 !1:4:010:1");
        var loss=State.Parse(Map+" V 72 result.2 !1:4:010:2");
        check(!new ChoiceWindow().Advance(true,win,loss,72,0) && new CombatAgreement().Blocked(win,loss),
            "a defeat cannot authorize a victory with an identical hit history");
        foreach(var s in new[]{Host,screen,win,State.Parse(Map+" V 11 cinema.Scene1 -"),
            State.Parse(Map+" V 14 dialogue.Merchant_C -"),State.Parse(world.Text+" +30")})
        {
            check(CampaignControls.Filter(PadLayout.TwoHost,true,s,all,true)==new Pads(pad) &&
                CampaignControls.Filter(PadLayout.TwoHost,true,s,all,false)==default &&
                CampaignControls.Filter(PadLayout.TwoGuest,false,s,all,true)==default,
                "host P1 alone can navigate the approved "+s.Context);
        }
        foreach (var invalid in new[]{"0 inventory.2 -","5 inventory.256 -","2 cinema.None -",
            "1 result.1 -","12 result.1 !1:4:010:2","3 dialogue.X/Y -","1 unknown -"})
            bad(()=>State.Parse(Map+" V "+invalid),"reject malformed screen "+invalid);
        check(!g.Advance(false,screen,State.Parse(Map+" V 6 inventory.3 -"),10,0) &&
            !g.Advance(false,screen,State.Parse(Map.Replace("@1","@2")+" V 6 inventory.2 -"),10,0) &&
            !g.Advance(false,screen,State.Parse(Map+" V 6 dialogue.Boss -"),10,0),
            "a grant cannot unlock a different page, load or dialogue");
        check(TowerTrial.Follow(world,Host)=="T1.1.24.33.102 " && TowerTrial.Follow(world,Guest)==null &&
            TowerTrial.Follow(State.Parse(world.Text.Replace("@1","@2")),Host)==null &&
            TowerTrial.Follow(State.Parse(world.Text+" !1:1:-"),Host)==null &&
            TowerTrial.Follow(world,State.Parse(Host.Text.Replace("!H:1:","!H:2:")))==null,
            "only the next host encounter in this load may start a guest dialogue");

        Script Start()
        {
            var vm=new Script();
            foreach (var key in new[]{"encounter","menu","sync","transitions","inventory"})
                vm.Globals[key]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge",key+".lua")));
            vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"BridgeFixture.lua")));
            vm.Globals["firstTrial"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"TowerTrial.lua"))+"\nreturn firstTrial");
            vm.Globals["attackTrial"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"AttackTrial.lua"))+"\nreturn attackTrial");
            vm.Globals["completeTrial"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"CompleteTrial.lua"))+"\nreturn completeTrial");
            vm.Globals["defenseTrial"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"DefenseTrial.lua"))+"\nreturn defenseTrial");
            vm.DoString("""
                local function wrap(v) return {get=function() return v end} end
                local callback
                hooks={}
                function RegisterHook(path,fn)
                    local label=path:match(":(%w+)$")
                    if path:find("BP_DialogueSystemComponent_C:OnChoiceMade") then callback=fn end
                    hooks[label]=fn
                    return 1,2
                end
                local function typed(id,c)
                    local o=object(id,c)
                    function o:GetClass() return object(id+100,c) end
                    return o
                end
                npc=typed(40,"BP_jRPG_NPC_Dialog_CleaTowerFrame_C")
                npc.CanBeInteractedWith=true
                function FindAllOf(n) assert(n=="BP_jRPG_NPC_Dialog_CleaTowerFrame_C") return {npc} end
                pc.BP_InputManager=object(64,"mgr")
                function pc.BP_InputManager:SetAllInputBlocked(b) self.Blocked=b end
                function pc:CanStartBattle() return true end
                function pc:IsAnyMenuVisible() return visible or false end
                function pc:IsInBattleBeginTransition() return false end
                pc.BP_InteractionSystem=object(41,"system")
                function pc.BP_InteractionSystem:UpdateActiveInteraction() updated=true end
                function pc.BP_InteractionSystem:CanPlayerProcessInteraction() return true end
                box=object(42,"box")
                box.CurrentChoiceWidgets={}
                box.enabled=true
                function box:GetIsEnabled() return self.enabled end
                function box:SetIsEnabled(b) self.enabled=b end
                d=object(43,"d")
                pc.BP_DialogueSystemComponent=d
                d.DialogueUI=object(44,"ui")
                d.DialogueUI.WBP_DialogueContainer=box
                function d:HasActiveDialogue() return self.ActiveDialogue~=nil end
                opened,advanced,clicks,unlocked,distance=0,0,0,33,130
                function npc:GetDistanceTo(other) assert(other==pawn) return distance end
                function npc:OnInteractionRequested(other,instant)
                    assert(other==pawn and not instant)
                    opened=opened+1
                    d.ActiveDialogue=typed(47,"BP_Dialog_Frame_CleasTower_C")
                    d.IsWaitingForDialogInput=true
                end
                function d:OnNextClicked()
                    assert(d.IsWaitingForDialogInput)
                    d.IsWaitingForDialogInput=false
                    advanced=advanced+1
                    local a=box.CurrentChoiceWidgets
                    for i=1,unlocked+1 do a[i]=object(i,"row") end
                    function a:ForEach(f) for i=1,#self do f(i,wrap(self[i])) end end
                end
                function box:OnChoiceClicked(o)
                    clicks=clicks+1
                    selected=o:GetAddress()-1
                    box.CurrentChoiceWidgets={}
                    callback(wrap(d),wrap(selected))
                end
                w={mode="W",map="Level_Side_CleasTower@1"}
                b={mode="B",map=w.map,action="choose:Verso:-:0",round=1,combat={encounter=1}}
                function step(t,f,cmd,guest)
                    return encounter.step(pc,f or w,cmd or {},guest~=false,t,gate)
                end
                function offer(rev,pick)
                    local line="T1.1."..(pick or 24)..".33."..rev
                    lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 "..line..
                        " W0.0.0 R121/Party/Ken/Sam|Joining trial\n"
                    return menu.read("").defense
                end
                function forest()
                    w.map="Forest@1" b.map=w.map
                    function makeEnemy(id)
                        local obj=typed(id,"Boss_C")
                        function obj:GetFName() return fname("Boss_17") end
                        obj.SelectedEncounter={DataTable=object(76,"DT_Encounters"),RowName=fname("Wave_1")}
                        function obj:GetDistanceTo(other) return distance end
                        function obj:CanStartBattleWithCharacter(other)
                            return hooks.CanStartBattleWithCharacter(wrap(self),wrap(other))~=false and not unsafe
                        end
                        function obj:PlayBattleBeginTransition()
                            transitions=transitions+1
                            hooks.PlayBattleBeginTransition(wrap(self))
                        end
                        return obj
                    end
                    enemy=makeEnemy(87)
                    transitions=0
                    nearby={enemy}
                    function FindAllOf(n) assert(n=="BP_jRPG_Enemy_World_Base_Seamless_C") return nearby end
                    key="10.Boss_C.Boss_17.DT_Encounters.Wave_1"
                    function request(rev)
                        lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 E1.1."..rev.."."..key..
                            " W0.0.0 R121/Party/Ken/Sam|Joining encounter\n"
                        return menu.read("").defense
                    end
                end
                """);
            return vm;
        }
        ExplorationRoute.Run(Start,check);
        InventoryTests.Run(Start,check);
        void Lua(string body,string title)
        {
            try { check(Start().DoString(body).Boolean,title); }
            catch(ScriptRuntimeException e) { throw new Exception(title+": "+e.DecoratedMessage,e); }
        }
        Lua("""
            local function parse(ticket)
                lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 "..ticket..
                    " W0.0.0 R121/Party/Ken/Sam|Browsing\n"
                return menu.read("")
            end
            local offer=parse("N1.4.200.r.2.17").defense.inventory
            assert(offer.serial==4 and offer.tick==200 and offer.index==17 and offer.revision==2)
            lobby=lobby:gsub("campaignjoin join","campaignhost host")
            assert(menu.read("")==nil)
            return not parse("N1.4.200.r.2.0") and not parse("N1.4.200.i.0.2") and
                not parse("N1.4.200.e.2.4097") and not parse("N1.4.200.b.2.Item")
            ""","only guest inventory requests with bounded local ordinals reach the menu adapter");
        Lua("""
            lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 J1.3.7 W0.0.0 R121/Party/Ken/Sam|Waiting\n"
            local j=menu.read("").defense.interact
            assert(j.load==1 and j.serial==3 and j.tick==7)
            lobby=lobby:gsub("campaignjoin join","campaignhost host")
            return menu.read("")==nil
            ""","only a campaign guest can receive a zone preparation ticket");
        Lua("""
            lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 F R121/Party/Ken/Sam|Stopped\n"
            local settings=menu.read("").defense
            assert(settings.freeze and not settings.seed and not settings.approved)
            encounter.freeze(pc) assert(pc.BP_InputManager.Blocked)
            encounter.reset() assert(not pc.BP_InputManager.Blocked)
            lobby=lobby:gsub("campaignjoin join","paired join")
            return menu.read("")==nil
            ""","terminal conflict explicitly blocks physical controls only for a private campaign");
        Lua("""
            assert(step(1,w,{},false))
            npc:OnInteractionRequested(pawn,false)
            d:OnNextClicked()
            assert(step(2,w,{},false) and w.mode=="M" and w.reason=="painting")
            box:OnChoiceClicked(box.CurrentChoiceWidgets[25])
            return step(3,b,{},false) and b.trial=="^24.33" and npc.CanBeInteractedWith
            ""","host reports the native row only after the trial choice event");
        Lua("""
            function FindAllOf() return nil end
            local cls=object(199,"BP_jRPG_NPC_Dialog_CleaTowerFrame_C")
            function StaticFindObject(path)
                assert(path=="/Game/LevelTools/NPCs/OptionalLevels/BP_jRPG_NPC_Dialog_CleaTowerFrame.BP_jRPG_NPC_Dialog_CleaTowerFrame_C")
                return cls
            end
            local api=require("UEHelpers")
            function require(k) assert(k=="UEHelpers") return api end
            api.GetGameplayStatics=function() return {GetActorOfClass=function(_,w,c)
                assert(w==world and c==cls) return npc end} end
            assert(step(1) and not npc.CanBeInteractedWith)
            return step(2,w,offer(100)) and opened==1
            ""","streamed painting resolves by its exact local UClass and current world");
        Lua("""
            function FindAllOf() return {} end
            function pc.BP_InteractionSystem:OnInteract() error("must never guess by proximity") end
            function pawn:K2_GetActorLocation() return {X=-32359,Y=-4519,Z=269} end
            return step(1,w,offer(100)) and step(2,w,offer(101)) and opened==0
            ""","proximity alone never authorizes a guest interaction");
        Lua("""
            local streamed=object(90,"Streaming package")
            function npc:GetWorld() return streamed end
            local cls=object(199,"BP_jRPG_NPC_Dialog_CleaTowerFrame_C")
            function StaticFindObject() return cls end
            local api=require("UEHelpers")
            function require() return api end
            api.GetGameplayStatics=function() return {GetActorOfClass=function(_,w,c)
                assert(w==world and c==cls) return npc end} end
            return step(1) and not npc.CanBeInteractedWith and step(2,w,offer(100)) and opened==1
            ""","world-scoped result is valid even when a streamed actor has a different outer world");
        Lua("""
            firstTrial({role="host"},encounter)
            unlocked=25
            gate={pending=function() return false end,observe=function() end}
            function pc.BP_InteractionSystem:OnInteract() npc:OnInteractionRequested(pawn,false) end
            w.pos={X=-32359,Y=-4519,Z=269}
            for i=1,85 do
                w.mode="W"
                step(i,w,{campaign=true,reload=1,approved=i-1},false)
            end
            return opened==1 and advanced==1 and clicks==1 and selected==0 and step(86,b,{},false) and b.trial=="^0.25"
            ""","opt-in dual driver only selects trial one once on the isolated known host checkpoint");
        Lua("""
            local log={}
            io.open=function(_,mode)
                assert(mode=="a")
                return {write=function(_,msg) table.insert(log,msg) end,close=function() end}
            end
            local function simulate(guest)
                local selects,confirms=0,0
                local target=object(90,"target")
                function target:ConfirmTarget() confirms=confirms+1 end
                local m=pc.AC_jRPG_BattleManager
                function m:GetTargetingManager() return target end
                function m:SelectAction(n)
                    assert(n==1)
                    selects=selects+1
                    self.SelectedAction=n
                    self.SelectedSecondaryAction=fname("Attack")
                    target["TargetingEnabled?"]=true
                    target.TargetedCharacters={object(47,"enemy")}
                end
                local driver={step=function() return true,nil,false end}
                local tx={pending=function() return false end,turnHeld=function() return false end}
                attackTrial({folder=""},driver)
                b.action="choose:BP_Verso_Battle2_C.2.Verso:-:0"
                for t=1,120 do
                    assert(driver.step(pc,b,{campaign=true,approved=t>50 and t-1 or nil},guest,t,tx))
                    if t<=50 then assert(selects==0) end
                end
                assert(selects==1 and confirms==(guest and 0 or 1))
            end
            simulate(true)
            simulate(false)
            return #log==4 and log[2]=="guest waiting for target approval" and log[4]=="host confirming target"
            ""","isolated attack test selects once after approval and never confirms on the guest");
        Lua("""
            local steps={}
            io.open=function()
                return {write=function(_,text) table.insert(steps,text) end,close=function() end}
            end
            local pending=false
            local tx={pending=function() return pending end,
                turnHeld=function() return false end,gradeHeld=function() return false end}
            local continues,reloads=0,0
            local panel=object(50,"panel")
            function panel:GetClass() return object(51,"WBP_HUD_GM_EndBattle_Panel_C") end
            function panel:IsVisible() return true end
            local prompt=object(52,"prompt")
            function prompt:IsVisible() return true end
            function prompt:GetIsEnabled() return true end
            panel.WBP_GM_PromptGeneric_Continue=prompt
            local key="BndEvt__WBP_HUD_GM_EndBattle_Panel_WBP_GM_PromptGeneric_Continue_K2Node_ComponentBoundEvent_0_OnPressed__DelegateSignature"
            panel[key]=function(_,widget) assert(widget==prompt) continues=continues+1 end
            pc.AC_jRPG_BattleManager.BattleEndScreenReference=panel
            for _,guest in ipairs({true,false}) do
                local driver={step=function() return true end}
                completeTrial({folder=""},driver,function() reloads=reloads+1 end,function() return true end)
                local function drive(t,rev)
                    driver.step(pc,w,{campaign=true,reload=1,approved=rev or t-1},guest,t,tx)
                end
                w.mode,w.screen,w.outcome="V","result.1","!1:20:010:1"
                pending=true
                drive(1)
                drive(151)
                pending=false
                drive(152)
                assert(continues==(guest and 0 or 1))
                drive(253)
                drive(254)
                w.mode,w.screen="W",nil
                drive(255)
                drive(320,260)
                assert(reloads==0)
                drive(321)
                drive(322)
                assert(reloads==(guest and 0 or 1))
            end
            return continues==2 and table.concat(steps,"/")=="continue results/continue results/request reload"
            ""","private trial advances victory once per game and only a freshly approved host can request reload");
        Lua("""
            local order,skipped,ready,failed=nil,0
            io.open=function(path,mode)
                if mode=="rb" then return {read=function() return order end,close=function() end} end
                return {write=function(_,text)
                    if path=="choice-ready.txt" then ready=text end
                    if text:match("^FAIL") then failed=text end
                end,close=function() end}
            end
            local waiting=true
            local tx={pending=function() return false end,turnHeld=function() return false end}
            local driver={step=function() return true,nil,waiting end}
            local battle={controls=function() end}
            defenseTrial({folder=""},driver,battle)
            local m=pc.AC_jRPG_BattleManager
            local hero=object(93,"Verso")
            m.CurrentCharacter=hero
            m.TurnCount=1
            function m:OnSelectSkip() skipped=skipped+1 end
            b.actors={Verso={object=hero}}
            local function drive(t) driver.step(pc,b,{campaign=true,approved=t-1},true,t,tx) end
            drive(4)
            assert(not ready)
            waiting=false
            drive(5)
            assert(ready=="1 Verso")
            order="1 Sciel"
            drive(6)
            assert(skipped==0)
            order=ready
            drive(7)
            drive(8)
            b.combat.source={object={["Enemy?"]=true}}
            b.combat.targets,b.combat.heroes,b.combat.single,b.combat.events="1","-","-","-"
            b.combat.opening={phase="a"}
            battle.controls(b,{},nil,9)
            b.round=2
            m.TurnCount=2
            order="2 Verso"
            drive(10)
            assert(not failed,failed)
            return skipped==1 and ready=="1 Verso"
            ""","private defense trial skips once only on matching host order and stops after an enemy opening");
        Lua("""
            assert(step(1) and not npc.CanBeInteractedWith and updated and opened==0)
            assert(step(2,w,offer(102)) and opened==1)
            assert(step(3,w,offer(102)) and advanced==0)
            assert(step(4,w,offer(103)) and advanced==1)
            assert(step(5,w,offer(104)) and step(6,w,offer(105)))
            assert(clicks==1 and selected==24 and not box.enabled and opened==1)
            assert(step(7,b) and b.trial=="^24.33" and pc.BP_InputManager.Blocked)
            encounter.reset()
            return npc.CanBeInteractedWith and box.enabled and not pc.BP_InputManager.Blocked
            ""","tower guest follows one fresh selection, then restores owned input locks");
        Lua("""
            gate=transitions
            function StaticFindObject() return nil end
            gate.begin(pc,w,true,1)
            local function dispatch(id,t,op)
                lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 X"..id.."."..t.."."..op..
                    " T1.1.24.33.110 W0.0.0 R121/Party/Ken/Sam|Waiting\n"
                gate.step(menu.read("").defense,t+1)
            end
            assert(gate.wire(1)=="|1:p:1:map.Level_Side_CleasTower@1.arrive")
            dispatch(1,1,"d") dispatch(1,2,"v") dispatch(1,3,"r")
            assert(step(5,w,offer(105)) and step(6,w,offer(106)) and step(7,w,offer(107)))
            assert(clicks==0 and gate.wire(7)=="|2:p:7:tower.Level_Side_CleasTower@1.1.24.33")
            dispatch(2,7,"d") dispatch(2,8,"d")
            return clicks==1 and selected==24 and gate.wire(9):find("|2:d:9:",1,true)~=nil
            ""","campaign painting only dispatches once the local serial receives the host commit");
        Lua("""
            gate={pending=function() return false end, observe=function() end,
                request=function(kind,key,apply) if kind=="tower" then apply() else exit=apply name=kind.."."..key end end,
                exitOffered=function(token) return token~=nil end}
            assert(step(1,w,offer(101)) and step(2,w,offer(102)) and step(3,w,offer(103)) and step(4,b))
            assert(clicks==1 and opened==1)
            w.outcome="!1:8:AF1:1"
            d.IsWaitingForDialogInput=true
            function d:OnNextClicked() advanced=advanced+1 self.ActiveDialogue=nil end
            assert(step(5,w) and w.screen=="dialogue.towerreturn" and not exit and not box.enabled)
            local function returned() return {mode="W",map=w.map,outcome=w.outcome} end
            assert(step(6,returned(),{interact={}}) and name=="towerexit.1.24.33.1" and advanced==1)
            exit()
            assert(step(7,returned()) and box.enabled and clicks==1 and opened==1 and advanced==2)
            npc:OnInteractionRequested(pawn,false)
            return not step(8,returned())
            ""","the original painting may finish one line after a confirmed battle without admitting a new trial");
        Lua("""
            gate={pending=function() return false end,observe=function() end,
                request=function(kind,key,apply) if kind=="tower" then apply() end end}
            step(1,w,offer(101)) step(2,w,offer(102)) step(3,w,offer(103)) step(4,b)
            w.outcome="!1:8:AF1:1"
            box.CurrentChoiceWidgets={object(91,"row")}
            return not step(5,w) and clicks==1
            ""","a trial selection is never treated as an end-of-battle line");
        Lua("""
            gate={pending=function() return false end,observe=function() end,
                request=function(kind,key,apply) assert(not apply) exit=kind.."."..key end}
            step(1,w,{},false) npc:OnInteractionRequested(pawn,false) d:OnNextClicked()
            step(2,w,{},false) box:OnChoiceClicked(box.CurrentChoiceWidgets[1]) step(3,b,{},false)
            w.mode="W" w.outcome="!1:8:AF1:1"
            assert(step(4,w,{},false) and w.mode=="M" and not exit)
            d.ActiveDialogue=nil w.mode="W"
            return step(5,w,{},false) and exit=="towerexit.1.0.33.1"
            ""","the host can finish the native line before proposing exploration");
        Lua("""
            unlocked=25
            step(1,w,offer(101)) step(2,w,offer(102))
            return not step(3,w,offer(103)) and clicks==0
            ""","a different number of unlocked trials prevents any selection");
        Lua("""
            step(1,w,offer(101))
            return not step(2,w,offer(102,1)) and clicks==0
            ""","a changed offer cannot redirect an active dialogue");
        Lua("""
            distance=801
            step(1,w,offer(101))
            distance=10
            w.outcome="!1:2:-"
            step(2,w,offer(102))
            return opened==0
            ""","distant or completed encounters cannot trigger the painting");
        Lua("""
            local m=pc.BP_InputManager
            step(59,b)
            assert(m.Blocked)
            step(60,b,{approved=59})
            assert(not m.Blocked)
            step(66,b,{approved=59})
            assert(m.Blocked)
            b.round=2
            step(67,b,{approved=66})
            assert(m.Blocked)
            step(68,b,{approved=67})
            assert(not m.Blocked)
            m.Blocked=true
            step(69,b) encounter.reset()
            return m.Blocked
            ""","guest choice permission expires, cannot cross turns or release a preexisting block");
        Lua("""
            local api=require("UEHelpers")
            local statics=api.GetGameplayStatics()
            function statics:SetGamePaused(level,on) assert(level==world) paused=on end
            function require(k) assert(k=="UEHelpers") return {GetGameplayStatics=function() return statics end} end
            function StaticFindObject() return nil end
            gate=transitions
            gate.begin(pc,w,true,1)
            function drive(t,grant)
                b.combat.cue=":t1:-"
                local ok,_,waiting=step(t,b,{approved=grant})
                assert(ok)
                gate.turn(b,waiting,t)
                return gate.wire(t)
            end
            function order(s,t,op)
                gate.step({command={serial=s,tick=t,op=op}},t+1)
            end
            drive(2,1)
            assert(paused and pc.BP_InputManager.Blocked)
            for id=1,2 do
                local t=id*4
                drive(t,t-1) order(id,t,"d") order(id,t+1,"v") order(id,t+2,"r")
            end
            drive(12,11)
            assert(paused and not gate.pending() and not gate.failed())
            drive(13,12)
            assert(not paused and not pc.BP_InputManager.Blocked)
            b.round=2
            drive(14,12) assert(paused and pc.BP_InputManager.Blocked)
            drive(15,14)
            return not paused and not gate.failed() and not pc.BP_InputManager.Blocked
            ""","turn pause spans map and battle verification and needs an advancing grant for each choice");
        Lua("""
            forest()
            assert(step(1,w,{},false))
            enemy.HasBeenAttacked=true
            enemy:PlayBattleBeginTransition()
            return step(2,b,{},false) and b.trial=="^E"..key and pc.BP_InputManager.Blocked
            ""","host captures a native first strike and waits for the guest at the turn");
        Lua("""
            forest()
            assert(step(1,w,request(101)) and step(2,w,request(101)))
            assert(not enemy:CanStartBattleWithCharacter(pawn) and transitions==0)
            unsafe=true
            assert(step(3,w,request(102)) and transitions==0)
            unsafe=false
            assert(step(14,w,request(103)) and step(15,w,request(104)))
            assert(transitions==1 and enemy.LastPlayerCharacterSeen==pawn and enemy.HasBeenAttacked)
            assert(step(16,b) and b.trial=="^E"..key)
            encounter.reset()
            return enemy:CanStartBattleWithCharacter(pawn)
            ""","contact waits for host approval, original game eligibility and one matching transition");
        Lua("""
            forest()
            nearby[2]=makeEnemy(88)
            assert(step(1,w,request(101)))
            return not step(2,w,request(102)) and transitions==0
            ""","two indistinguishable nearby actors cannot authorize a transition");
        Lua("""
            forest()
            step(1)
            enemy:PlayBattleBeginTransition()
            return not step(2,b)
            ""","a bypassed guest encounter cannot silently become an approved battle");
        Lua("""
            forest()
            step(1,w,{hold=1})
            assert(pc.BP_InputManager.Blocked and hooks.CanOpenGameMenu({get=function() return pc end})==false)
            step(2,w,{hold=2,approved=1})
            assert(not pc.BP_InputManager.Blocked)
            encounter.reset()
            visible=true
            return hooks.CanOpenGameMenu({get=function() return pc end})==nil and
                step(3,w,{},false) and w.mode=="M" and w.reason=="menu"
            ""","host menus suspend the guest only in this load and the guard clears at disconnect");
        Lua("""
            forest()
            local toggles=0
            function pc:OpenMainMenu()
                assert(hooks.CanOpenGameMenu({get=function() return pc end})==nil)
                toggles=toggles+1
                self.IsGameMenuVisible=not self.IsGameMenuVisible
                self.GameMenuSceneActor=object(200,"menu")
                self.GameMenuSceneActor.CurrentGameMenuPage=4
            end
            function view(t,command)
                lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 "..command..
                    " W0.0.0 R121/Party/Ken/Sam|Status\n"
                local f={mode="W",map=w.map}
                assert(step(t,f,menu.read("").defense))
                return f
            end
            view(1,"O1.21") view(2,"O1.21")
            assert(toggles==0)
            view(3,"O1.22")
            local f=view(4,"O1.23")
            assert(toggles==1 and sync.packet(f)=="Forest@1 V 4 inventory.4 -" and pc.BP_InputManager.Blocked)
            view(5,"U4")
            assert(not pc.BP_InputManager.Blocked)
            pc.GameMenuSceneActor.CurrentGameMenuPage=5
            view(6,"U5")
            assert(pc.BP_InputManager.Blocked)
            view(7,"C1.31") view(8,"C1.32")
            return toggles==2 and not pc.IsGameMenuVisible
            ""","guest opens a native host menu once, waits on each page and follows the host out");
        Lua("""
            forest()
            local queued,opened,apply=0,0,nil
            gate={observe=function() end,pending=function() return queued>0 end,
                request=function(kind,detail,action)
                    assert(kind=="menu" and detail=="open")
                    queued=queued+1 apply=action
                end}
            function pc:OpenMainMenu() opened=opened+1 end
            local function poll(t,rev)
                local cmd=rev and {toggle={load=1,revision=rev,open=true}} or {}
                assert(step(t,{mode="W",map=w.map},cmd))
            end
            poll(1,21) poll(2,22) poll(3) poll(4,23) poll(5,24)
            assert(queued==1 and opened==0)
            apply()
            poll(6) poll(7,25) poll(8,26)
            return queued==1 and opened==1
            ""","a lost menu offer and delayed visibility cannot queue a second open while the first ticket is pending");
        Lua("""
            forest()
            local cine=object(771,"Cinematic")
            pc.BP_CinematicSystem=cine
            cine.IsPlayingCinematic=true
            cine.CurrentTriggerCinematicParameters={
                Cinematic_LevelSequence_ID_91_4BF2F07945DDA6A45F872BB126F199C0=fname("Intro")}
            local p=object(772,"Sequence")
            p.rate=0.75
            function p:IsPlaying() return true end
            function p:GetPlayRate() return self.rate end
            function p:SetPlayRate(r) self.rate=r end
            cine.LevelSequencePlayer=p
            function view(t,c)
                local f={mode="W",map=w.map}
                assert(step(t,f,c))
                return sync.packet(f)
            end
            assert(view(40)=="Forest@1 V 40 cinema.Intro -" and p.rate==0)
            view(41,{approved=39})
            assert(p.rate==0)
            view(42,{approved=41})
            assert(p.rate==0.75)
            view(43)
            return p.rate==0.75
            ""","a guest sequence waits for its own approval, restores the native speed and can finish");
    }
}

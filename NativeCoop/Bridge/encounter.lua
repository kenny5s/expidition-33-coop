-- Private campaigns only. Reproduce the local painting dialogue, never
-- construct a battle, opponent, reward or function name from remote data.
local Entry={}
local painting="BP_jRPG_NPC_Dialog_CleaTowerFrame_C"
local paintingPath="/Game/LevelTools/NPCs/OptionalLevels/BP_jRPG_NPC_Dialog_CleaTowerFrame."..painting
local dialogue="BP_Dialog_Frame_CleasTower_C"
local hook="/Game/Gameplay/DialogueSystem/BP_DialogueSystemComponent.BP_DialogueSystemComponent_C:OnChoiceMade"
local linked,enemyLinked,gateLinked,menuLinked=false,false,false,false
local npcHook="/Game/LevelTools/NPCs/BP_jRPG_NPC_Dialog.BP_jRPG_NPC_Dialog_C:OnInteractionRequested"
local run,block,control
local function valid(o) return o and o:IsValid() end
local function class(o) return o:GetClass():GetFName():ToString() end
local function yes(v) return v==true or v==1 end
local function log(s) print("[NativeCoop] encounter "..s.."\n") end

-- Own only the blocks we installed. Never clear a preexisting game block.
local function lock(pc,wanted)
    local mgr=pc and pc.BP_InputManager
    if block and (not wanted or not valid(block) or not valid(mgr) or block:GetAddress()~=mgr:GetAddress()) then
        if valid(block) and yes(block.Blocked) then block:SetAllInputBlocked(false) end
        block=nil
    end
    if wanted and valid(mgr) and not yes(mgr.Blocked) then
        mgr:SetAllInputBlocked(true)
        block=mgr
    end
end

local function resume(r)
    local held=r.held
    r.held=nil
    if held and valid(held.player) and held.player:GetPlayRate()==0 then
        held.player:SetPlayRate(held.rate)
    end
end

local function restore(r)
    if not r then return end
    if r.inventory then r.inventory.clear(r) end
    resume(r)
    local npc=r.npc
    if r.disabled and valid(npc) and not yes(npc.CanBeInteractedWith) then npc.CanBeInteractedWith=true end
    if valid(r.panel) and not r.panel:GetIsEnabled() then r.panel:SetIsEnabled(true) end
end

function Entry.freeze(pc)
    if valid(pc) then lock(pc,true) end
end

function Entry.reset()
    local old=run
    run,control=nil,nil
    pcall(restore,old)
    pcall(lock,nil,false)
end

-- An authorization belongs to a locally sampled choice, never a later turn.
local function approved(frame,settings,tick)
    if frame.mode=="M" or frame.mode=="B" and (frame.action:sub(1,7)~="choose:" or
        (frame.combat.active and yes(frame.combat.active.object["Enemy?"]))) then
        control=nil
        return true
    end
    local battle=frame.combat and frame.combat.encounter
    if not control or control.round~=frame.round or control.action~=frame.action or
        control.battle~=battle or control.map~=frame.map or control.mode~=frame.mode or
        control.screen~=frame.screen or control.outcome~=frame.outcome then
        control={round=frame.round,action=frame.action,battle=battle,map=frame.map,first=tick,
            mode=frame.mode,screen=frame.screen,outcome=frame.outcome}
    end
    local revision=settings and settings.approved
    return revision and revision>=control.first and revision<tick and tick-revision<=6
end

local function observe(r,context,choice)
    local d=context:get()
    if d:GetAddress()~=r.component or not valid(d.ActiveDialogue) or class(d.ActiveDialogue)~=dialogue then return end
    assert(not r.returning,"choice during trial exit")
    local index=choice:get()
    assert(type(index)=="number" and index%1==0 and index>=0 and r.count and index<=r.count)
    if r.guest then assert(r.sent and r.sent.pick==index and r.sent.count==r.count) end
    if index==r.count then
        r.count,r.choice=nil,nil -- Leave
    else
        r.choice=index
        r.dialogue=d.ActiveDialogue:GetAddress()
        log("confirmed row "..index.." of "..r.count)
    end
end

local function bind()
    if linked then return end
    local a,b=RegisterHook(hook,function(ctx,index)
        local r=run
        if r and not r.inside and not r.failed and not pcall(observe,r,ctx,index) then
            r.failed=true
            log("unapproved or unknown menu choice")
        end
    end)
    assert(type(a)=="number" or type(b)=="number")
    pcall(RegisterHook,npcHook,function(ctx)
        if not run then return end
        pcall(function()
            local obj=ctx:get()
            if not valid(obj) then return end
            local cls=obj.DialogueToPlay
            log((run.guest and "guest" or "host").." dialogue actor "..class(obj).." script "..
                (valid(cls) and cls:GetFName():ToString() or "missing"))
        end)
    end)
    linked=true
end

local function diagnostic(r,reason)
    if r.status~=reason then log(reason) r.status=reason end
    return true,"Tower: "..reason
end

local function findPainting(r,pc,tick)
    if valid(r.npc) or tick<(r.next or 0) then return end
    r.next=tick+20
    local world=pc:GetWorld()
    local found,source
    for _,obj in ipairs(FindAllOf(painting) or {}) do
        if valid(obj) and class(obj)==painting and valid(obj:GetWorld()) and
            obj:GetWorld():GetAddress()==world:GetAddress() then
            assert(not found,"ambiguous tower painting")
            found,source=obj,"class"
        end
    end
    -- One instance in the reviewed streamed tower. Query the actual
    -- play world by its exact generated subclass. A streamed actor's
    -- outer world address need not match the controller's.
    if not found and StaticFindObject then
        local cls=StaticFindObject(paintingPath)
        if valid(cls) then
            local statics=require("UEHelpers").GetGameplayStatics()
            local obj=statics:GetActorOfClass(world,cls)
            if valid(obj) and class(obj)==painting then found,source=obj,"world" end
        end
    end
    if not found then diagnostic(r,"painting missing in current world") return end
    if not yes(found.CanBeInteractedWith) then
        diagnostic(r,"painting unavailable via "..source.." flag "..tostring(found.CanBeInteractedWith))
        return
    end
    r.npc=found
    r.disabled=true
    found.CanBeInteractedWith=false
    pc.BP_InteractionSystem:UpdateActiveInteraction()
    diagnostic(r,"guest painting reserved via "..source)
end

local function request(r,kind,detail,apply)
    if r.tx then r.tx.request(kind,detail,apply) else apply() end
end

-- The same dialogue object survives ActionStartBattle. On return it
-- displays the outcome line and then ends. This is never another choice.
local function finishTrial(r,d,frame,settings,tick)
    local last=r.returning
    assert(last.outcome==frame.outcome and d:GetAddress()==last.component,"tower return changed")
    local active=d.ActiveDialogue
    if not valid(active) then
        if d:HasActiveDialogue() then
            frame.mode,frame.reason="M","painting"
            return true
        end
        if not last.queued then request(r,"towerexit",last.key) end
        r.returning=nil
        if valid(r.panel) then r.panel:SetIsEnabled(true) end
        r.panel=nil
        log("returned from trial "..last.key)
        return true
    end
    assert(class(active)==dialogue and active:GetAddress()==last.dialogue,"unexpected return dialogue")
    if not r.guest then
        frame.mode,frame.reason="M","painting"
        return true,"Finish the tower dialogue"
    end
    frame.mode,frame.screen="V","dialogue.towerreturn"
    if not valid(d.DialogueUI) or not valid(d.DialogueUI.WBP_DialogueContainer) then return true end
    local box=d.DialogueUI.WBP_DialogueContainer
    assert(#box.CurrentChoiceWidgets==0,"unexpected trial list on return")
    if box:GetIsEnabled() then box:SetIsEnabled(false) r.panel=box end
    if not last.queued and yes(d.IsWaitingForDialogInput) and r.tx and
        r.tx.exitOffered(settings and settings.interact,tick) then
        last.queued=true
        request(r,"towerexit",last.key,function()
            assert(run==r and not r.failed and r.returning==last and valid(d) and valid(d.ActiveDialogue)
                and d.ActiveDialogue:GetAddress()==last.dialogue and class(d.ActiveDialogue)==dialogue
                and valid(box) and valid(d.DialogueUI) and valid(d.DialogueUI.WBP_DialogueContainer)
                and d.DialogueUI.WBP_DialogueContainer:GetAddress()==box:GetAddress()
                and #box.CurrentChoiceWidgets==0 and yes(d.IsWaitingForDialogInput),"tower line changed")
            d:OnNextClicked(box.WBP_GM_PromptGeneric_Confirm)
            log("finished guest trial dialogue")
        end)
    end
    return true,"Waiting for host to finish trial dialogue"
end

local function tower(r,pc,frame,settings,tick)
    if frame.mode=="B" then
        if r.sent or r.choice then
            assert(r.choice and r.count and (not r.guest or r.sent and r.sent.battle==frame.combat.encounter))
            frame.trial="^"..r.choice.."."..r.count
        end
        r.inside=frame.combat.encounter
        return true
    end
    if frame.mode~="W" then return true end
    if r.inside then
        if r.choice and r.dialogue and r.tx then
            local battle,ending=(frame.outcome or ""):match("^!(%d+):%d+:[0-9A-F%-]+:([123])$")
            assert(tonumber(battle)==r.inside,"missing trial outcome")
            r.returning={outcome=frame.outcome,component=r.component,dialogue=r.dialogue,
                key=battle.."."..r.choice.."."..r.count.."."..ending}
        end
        r.inside,r.sent,r.choice,r.count,r.opened,r.advanced=false,nil,nil,nil,nil,nil
        r.dialogue=nil
        if not r.returning then
            if valid(r.panel) then r.panel:SetIsEnabled(true) end
            r.panel=nil
        end
    end
    local d=pc.BP_DialogueSystemComponent
    assert(valid(d))
    if r.returning then return finishTrial(r,d,frame,settings,tick) end
    r.component=d:GetAddress()
    bind()
    if r.guest then findPainting(r,pc,tick) end
    local offer=settings and settings.trial
    local prior=frame.outcome and tonumber(frame.outcome:match("^!(%d+):")) or 0
    if offer and (frame.map~="Level_Side_CleasTower@"..offer.load or offer.battle~=prior+1) then offer=nil end
    if r.guest and offer then
        if r.opened then
            assert(r.opened.pick==offer.pick and r.opened.count==offer.count and r.opened.battle==offer.battle)
        else
            if not valid(r.npc) then return true,"Waiting near the tower painting" end
            if not valid(pc.Pawn) then return diagnostic(r,"no pawn") end
            if d:HasActiveDialogue() then return diagnostic(r,"another dialogue active") end
            if not pc:CanStartBattle() then return diagnostic(r,"battle start disabled") end
            if not pc.BP_InteractionSystem:CanPlayerProcessInteraction() then
                return diagnostic(r,"interaction disabled")
            end
            local distance=r.npc:GetDistanceTo(pc.Pawn)
            if distance>800 then return diagnostic(r,"painting out of range "..math.floor(distance)) end
            r.opened=offer
            r.started=tick
            log("opening private painting for host row "..offer.pick)
            r.npc:OnInteractionRequested(pc.Pawn,false)
            return true,"Entering tower dialogue"
        end
    end
    if r.opened and tick-r.started>300 then error("tower entry timeout") end
    if r.opened and valid(d.ActiveDialogue) and class(d.ActiveDialogue)~=dialogue then
        error("unexpected local dialogue target")
    end
    if not valid(d.ActiveDialogue) or class(d.ActiveDialogue)~=dialogue then return true end
    if r.guest and not r.opened then error("unexpected guest painting dialogue") end
    if not valid(d.DialogueUI) or not valid(d.DialogueUI.WBP_DialogueContainer) then return true end
    local box=d.DialogueUI.WBP_DialogueContainer
    local count=#box.CurrentChoiceWidgets
    if r.guest and offer and not r.sent then
        diagnostic(r,"guest choices "..count.." waiting "..tostring(d.IsWaitingForDialogInput))
    end
    if count>0 and not r.choice then
        assert(count>=2 and count<=34)
        r.count=count-1
    end
    if not r.guest then
        frame.mode,frame.reason="M","painting"
        return true,"Host selects tower trial"
    end
    if not r.panel and box:GetIsEnabled() then
        box:SetIsEnabled(false)
        r.panel=box
    end
    if not offer or r.sent then return true,"Waiting for host trial" end
    -- Require a second advancing report from the same live encounter.
    if offer.revision<=r.opened.revision then return true end
    if count==0 and not r.advanced and yes(d.IsWaitingForDialogInput) then
        r.advanced=true
        d:OnNextClicked(box.WBP_GM_PromptGeneric_Confirm)
        log("advanced guest introduction")
    elseif count>0 then
        assert(r.count==offer.count and offer.pick>=0 and offer.pick<r.count,"different unlocked trials")
        r.sent=offer
        -- WBP_DialogueContainer.MakeChoice disables choices and broadcasts
        -- the zero-based index. Use its local option and native dispatch.
        local option
        box.CurrentChoiceWidgets:ForEach(function(i,item)
            if i==offer.pick+1 then option=item:get() end
        end)
        assert(valid(option))
        request(r,"tower",offer.battle.."."..offer.pick.."."..offer.count,function()
            assert(run==r and not r.failed and r.sent==offer and not r.choice and valid(box)
                and valid(option) and valid(d) and valid(d.ActiveDialogue) and class(d.ActiveDialogue)==dialogue
                and #box.CurrentChoiceWidgets==offer.count+1,"painting changed")
            local current
            box.CurrentChoiceWidgets:ForEach(function(i,item)
                if i==offer.pick+1 then current=item:get() end
            end)
            assert(valid(current) and current:GetAddress()==option:GetAddress(),"row replaced")
            box:OnChoiceClicked(option)
            log("submitted guest row "..offer.pick)
        end)
    end
    return true,"Following host trial"
end

local enemyBase="BP_jRPG_Enemy_World_Base_Seamless"
local enemyPath="/Game/jRPGTemplate/Blueprints/Basics/"..enemyBase.."."..enemyBase.."_C:"
local function bindGuards(r,pc,tick)
    r.controller=pc:GetAddress()
    r.world=pc:GetWorld():GetAddress()
    if not r.guest or tick<(r.checkGuards or 0) then return end
    r.checkGuards=tick+20
    if not menuLinked then
        local a,b=RegisterHook("/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Controller_World.BP_jRPG_Controller_World_C:CanOpenGameMenu",
            function(ctx)
                local state=run
                if state and state.guest and not state.toggling and ctx:get():GetAddress()==state.controller then return false end
            end)
        menuLinked=type(a)=="number" or type(b)=="number"
    end
    if not gateLinked then
        -- The enemy base may not be loaded yet. This pure query gates
        -- both contact and first strikes on the reviewed game build.
        local ok,a,b=pcall(RegisterHook,enemyPath.."CanStartBattleWithCharacter",function(ctx)
            local state=run
            if not state or not state.guest then return end
            local obj=ctx:get()
            if obj:GetWorld():GetAddress()==state.world and obj:GetAddress()~=state.checking then
                return false
            end
            -- A matching probe still has to pass Unreal's original check.
        end)
        gateLinked=ok and (type(a)=="number" or type(b)=="number")
    end
end

local function eligible(r,obj,pawn)
    r.checking=obj:GetAddress()
    local ok,can=pcall(function() return obj:CanStartBattleWithCharacter(pawn) end)
    r.checking=nil
    return ok and yes(can)
end

local function identity(obj,struck)
    local handle=obj.SelectedEncounter
    if not valid(handle.DataTable) then return end
    local parts={class(obj),obj:GetFName():ToString(),handle.DataTable:GetFName():ToString(),handle.RowName:ToString()}
    for _,part in ipairs(parts) do
        if part=="None" or #part>96 or not part:match("^[%w_]+$") then return end
    end
    local key=(struck and "1" or "0")..(yes(obj.CanBeAttacked) and "1." or "0.")..table.concat(parts,".")
    if #key<=260 then return key end
end

local function bindEnemy()
    if enemyLinked then return end
    local a,b=RegisterHook(enemyPath.."PlayBattleBeginTransition",function(ctx)
        local r=run
        if not r or not r.world or r.failed or r.inside then return end
        local ok,err=pcall(function()
            local obj=ctx:get()
            if obj:GetWorld():GetAddress()~=r.world then return end
            local key=identity(obj,yes(obj.HasBeenAttacked))
            if r.guest then
                assert(r.triggered and r.request and r.request.key==key,"unapproved guest transition")
            end
            if key then
                assert(not r.key or r.key==key,"overlapping world transitions")
                r.key=key
                log("observed local enemy transition")
            end
        end)
        if not ok then r.failed=true log("enemy transition stopped "..tostring(err)) end
    end)
    enemyLinked=type(a)=="number" or type(b)=="number"
end

local function worldEnemy(r,pc,frame,settings,tick)
    if frame.mode=="B" then
        if r.request then assert(r.request.battle==frame.combat.encounter and r.request.key==r.key) end
        if r.key then frame.trial="^E"..r.key end
        r.inside=true
        return true
    end
    if frame.mode~="W" then return true end
    if r.inside then r.inside,r.key,r.request,r.triggered=false,nil,nil,nil end
    r.world=pc:GetWorld():GetAddress()
    if not enemyLinked and tick>=(r.retry or 0) then
        r.retry=tick+40
        pcall(bindEnemy)
    end
    local offer=settings and settings.enemy
    if not r.guest or not offer or not enemyLinked or not gateLinked then return true end
    local last=frame.outcome and tonumber(frame.outcome:match("^!(%d+):")) or 0
    if offer.battle~=last+1 or tonumber(frame.map:match("@(%d+)$"))~=offer.load then return true end
    if r.key then assert(offer.key==r.key) return true end
    if not r.request then
        r.request,r.started=offer,tick
        return true,"Checking host encounter"
    end
    assert(r.request.key==offer.key and r.request.battle==offer.battle)
    assert(tick-r.started<300,"no safe local encounter match")
    if r.triggered or offer.revision<=r.request.revision or tick<(r.next or 0) then return true end
    r.next=tick+10
    if not valid(pc.Pawn) or not pc:CanStartBattle() or pc:IsInBattleBeginTransition() or pc:IsAnyMenuVisible()
        or pc.BP_DialogueSystemComponent:HasActiveDialogue() then return true end
    local struck=offer.key:sub(1,1)=="1"
    local match
    -- Resolve the local row and object by equality. Never load an object,
    -- change the random encounter row or import a foreign actor reference.
    for _,obj in ipairs(FindAllOf(enemyBase.."_C") or {}) do
        if valid(obj) and valid(obj:GetWorld()) and obj:GetWorld():GetAddress()==r.world and
            not yes(obj.IsInBattle) and obj:GetDistanceTo(pc.Pawn)<=800 and
            identity(obj,struck)==offer.key and eligible(r,obj,pc.Pawn) then
            assert(not match,"ambiguous local encounter")
            match=obj
        end
    end
    if not match then return true,"Waiting for matching nearby enemy" end
    r.triggered=true
    request(r,"enemy",offer.battle.."."..offer.key,function()
        assert(run==r and not r.failed and valid(match) and valid(pc.Pawn) and
            match:GetWorld():GetAddress()==r.world and match:GetDistanceTo(pc.Pawn)<=800 and
            not yes(match.IsInBattle) and identity(match,struck)==offer.key and
            pc:CanStartBattle() and eligible(r,match,pc.Pawn),"enemy changed")
        match.LastPlayerCharacterSeen=pc.Pawn
        match.HasBeenAttacked=struck
        match:PlayBattleBeginTransition()
        log("requested matching local enemy transition")
    end)
    return true,"Joining host encounter"
end

-- Open and close the ordinary game menu through its own toggle after two
-- advancing host observations. Never toggle a pause or save-management UI.
local function screen(r,pc,frame,settings,tick,load)
    local cine=pc.BP_CinematicSystem
    local d=pc.BP_DialogueSystemComponent
    local inventory=yes(pc.IsGameMenuVisible)
    local toggle=r.guest and settings and settings.toggle
    if valid(cine) and yes(cine.IsPlayingCinematic) then
        local id=cine.CurrentTriggerCinematicParameters.Cinematic_LevelSequence_ID_91_4BF2F07945DDA6A45F872BB126F199C0:ToString()
        if id=="None" or #id>150 or not id:match("^[%w_%-]+$") then
            frame.mode,frame.reason="M","pause"
        else
            frame.mode,frame.screen="V","cinema."..id
            frame.player=cine.LevelSequencePlayer
        end
    elseif yes(pc.IsPauseMenuVisible) or pc:IsAnyMenuVisible() and not inventory then
        frame.mode,frame.reason="M","menu"
    elseif yes(pc.IsSavePointMenuVisible) then
        frame.mode,frame.screen="V","savepoint"
    elseif valid(d) and d:HasActiveDialogue() then
        if valid(d.ActiveDialogue) and class(d.ActiveDialogue)==dialogue then return end
        frame.mode,frame.reason="M","dialogue"
        if valid(d.ActiveDialogue) then
            local id=class(d.ActiveDialogue)
            if #id<=150 and id:match("^[%w_%-]+$") then frame.mode,frame.screen="V","dialogue."..id end
        end
    elseif toggle and toggle.load==load and toggle.open~=inventory and not (r.tx and r.tx.pending()) then
        if not r.toggle or r.toggle.open~=toggle.open then
            r.toggle=toggle
        elseif not r.toggle.sent and toggle.revision>r.toggle.revision then
            if pc:IsInBattleBeginTransition() then return end
            r.toggle.sent=true
            request(r,"menu",toggle.open and "open" or "close",function()
                assert(run==r and not r.failed and valid(pc) and not pc:IsInBattleBeginTransition()
                    and yes(pc.IsGameMenuVisible)~=toggle.open and not yes(pc.IsPauseMenuVisible),"menu changed")
                lock(pc,false)
                r.toggling=true
                local ok=pcall(function() pc:OpenMainMenu() end)
                r.toggling=nil
                assert(ok,"failed to toggle game menu")
                log(toggle.open and "opening host menu" or "closing host menu")
            end)
        end
    else
        r.toggle=nil
    end
    if inventory and frame.mode=="W" then
        local scene=pc.GameMenuSceneActor
        if valid(scene) and type(scene.CurrentGameMenuPage)=="number" then
            frame.mode,frame.screen="V","inventory."..scene.CurrentGameMenuPage
            if r.tx and frame.screen=="inventory.1" and valid(scene.MainMenuUI) then
                r.inventory=r.inventory or require("inventory")
                r.inventory.step(r,pc,scene.MainMenuUI.WBP_GM_MainMenuContainer,frame,settings,tick)
            elseif r.inventory then r.inventory.clear(r) end
        else frame.mode,frame.reason="M","menu" end
    elseif r.inventory then r.inventory.clear(r)
    end
end

-- Only hold the start of a sequence. Once admitted, let Unreal run it
-- through to completion even if the host finishes a little earlier.
local function cinematic(r,frame,waiting)
    if not r.guest or not frame.screen or not frame.screen:match("^cinema%.") then
        if r.held then resume(r) end
        r.playing=nil
        return
    end
    if not waiting then r.playing=frame.screen resume(r) return end
    local p=frame.player
    if r.playing~=frame.screen and not r.held and valid(p) and p:IsPlaying() and p:GetPlayRate()>0 then
        r.held={player=p,rate=p:GetPlayRate()}
        p:SetPlayRate(0)
    end
end

function Entry.step(pc,frame,settings,guest,tick,tx)
    if not frame or not valid(pc) then return true end
    if not frame.map:match("@%d+$") then return true end
    if not run then run={guest=guest,map=frame.map,tx=tx} end
    if run.failed or run.guest~=guest or run.map~=frame.map then return false end
    local load=tonumber(frame.map:match("@(%d+)$"))
    run.roleHint=nil
    if frame.mode=="W" then
        bindGuards(run,pc,tick)
        local ready,err=pcall(screen,run,pc,frame,settings,tick,load)
        if not ready then
            log("screen stopped "..tostring(err))
            run.failed=true
            lock(pc,true)
            return false
        end
    end
    local following=guest and frame.mode=="W" and settings and
        ((settings.trial and settings.trial.load==load) or (settings.enemy and settings.enemy.load==load))
    if following then lock(pc,false) end
    local handler=frame.map:match("^Level_Side_CleasTower@%d+$") and tower or worldEnemy
    local ok,result,hint=pcall(handler,run,pc,frame,settings,tick)
    if not ok or run.failed then
        run.failed=true
        log("entry stopped "..tostring(result))
        return false
    end
    if frame.mode=="W" or frame.mode=="V" then frame.sample=tick end
    if tx then tx.observe(frame) end
    local pending=tx and tx.pending()
    if pending then control=nil end
    local waiting=pending or not approved(frame,settings,tick)
    if run.items then
        run.items.granted=not waiting and not guest and run.items.committed~=nil and frame.screen==run.items.committed
    end
    local held=guest and settings and settings.hold==load
    lock(pc,pending or held or waiting and not following and (frame.mode~="W" or guest))
    cinematic(run,frame,waiting)
    if waiting and frame.mode=="B" then hint="Waiting for host turn agreement" end
    return result,run.roleHint or hint,waiting
end

return Entry

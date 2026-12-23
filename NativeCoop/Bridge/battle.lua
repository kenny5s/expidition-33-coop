-- Both copies run the encounter. Only the host's game decides its results.
-- No UObject, function name or property name comes from a packet.
local Battle = {}
local encounter,inside,high = 0,false,0
local history,byActor,known = {},{},{}
local damage,targetsByAddress,finalTurn,result={},{},0,nil
local listening,failed=false,false
local rolls,stream,criticalHooks
local hold,reaction,jump
local deaths,revivals=false,false
local group,slow,solo,roster
local assignments={"Character1Assignment","Character2Assignment","Character3Assignment"}
local function valid(o) return o and o:IsValid() end
local observingHits,observingQTE=false,false

local function truth(v)
    if v==true or v==1 then return true end
    if v==false or v==0 then return false end
    error("unsupported battle flag")
end

-- ReceiveDamage is a Blueprint function, so UE4SS observes its out parameters
-- after resolution. This is evidence, never a request to deal damage again.
local function recordHit(run,context,simulated,counter,hit,dodge,parry)
    local slot=run.stats[context:get():GetAddress()]
    if not slot or truth(simulated:get()) or truth(counter:get()) then return end
    if #run.hits>=128 then run.invalid=true return end
    local kind=truth(parry:get()) and "p" or truth(dodge:get()) and "d" or truth(hit:get()) and "h" or "n"
    if kind=="d" and run.jump and run.jump.cruler and run.jump.windows[slot] and run.jump.windows[slot].landed() then kind="j" end
    run.hits[#run.hits+1]=kind..slot
end

local function observeHits()
    if observingHits then return true end
    local path="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_CharacterBattleStats.AC_jRPG_CharacterBattleStats_C:ReceiveDamage"
    local ok,pre,post=pcall(RegisterHook,path,function(context,_,_,_,simulated,_,counter,_,_,_,_,hit,dodge,parry)
        local run=group or solo
        if run and run.stats then
            if not pcall(recordHit,run,context,simulated,counter,hit,dodge,parry) then run.invalid=true end
        end
    end)
    observingHits=ok and (type(pre)=="number" or type(post)=="number")
    return observingHits
end

-- Try Activate Skill Combo calls this with (success, track, perfect) only
-- after TryActivate. A button press or a missing call is not a result.
local function observeQTE()
    if observingQTE then return true end
    local path="/Game/Gameplay/QTE/BP_QTEManager.BP_QTEManager_C:OnSkillComboAction"
    local ok,pre,post=pcall(RegisterHook,path,function(context,success,track,perfect)
        local run=solo
        if not run or run.kind~="q" then return end
        local recorded=pcall(function()
            if context:get():GetOwner():GetAddress()~=run.manager then return end
            local index=track:get()
            assert(type(index)=="number" and index%1==0 and index>=0 and index<=255 and #run.hits<128)
            local pass,precise=truth(success:get()),truth(perfect:get())
            local code=pass and (precise and "p" or "s") or "f"
            run.hits[#run.hits+1]=code..string.format("%d",index)
            if run.graded then run.graded(code,index) end
        end)
        if not recorded then run.invalid=true end
    end)
    observingQTE=ok and (type(pre)=="number" or type(post)=="number")
    return observingQTE
end

-- v0.9.6 reads these three zero-based indices for BOTH the world controller
-- and extra co-op controllers. Never call the settings UI or save a config.
local function restoreAssignments()
    if not group or not group.config then return end
    local config=group.config
    if valid(config) then
        for i,key in ipairs(assignments) do
            -- Leave a later edit made by the player or another mod alone.
            if config[key]==group.player then config[key]=group.before[i] end
        end
    end
    group.config=nil
end

local function ownsWorld(ticket,world)
    return ticket and ticket.paused and valid(ticket.world) and
        ticket.world:GetAddress()==world:GetAddress() or false
end

function Battle.worldHeld(world)
    return ownsWorld(hold,world) or ownsWorld(slow,world) or ownsWorld(reaction,world)
end

-- Luster's latent Delay can expire independently of the camera sequence.
-- Hold game time during the opening and again after the hit callbacks.
-- Polls and the real-time watchdog keep running outside game time.
local function holdWorld(h,world)
    assert(valid(world),"missing battle world")
    if h.paused then
        assert(ownsWorld(h,world) and truth(h.statics:IsGamePaused(world)),"lost battle pause")
        return
    end
    local statics=require("UEHelpers").GetGameplayStatics()
    assert(not truth(statics:IsGamePaused(world)),"another pause owns the battle")
    h.world,h.statics=world,statics
    statics:SetGamePaused(world,true)
    h.paused=truth(statics:IsGamePaused(world))
    assert(h.paused,"could not hold battle world")
end

-- Never resume a different world, override a later rate edit, or retain
-- either hold on disconnect.
local function restoreClock(h)
    if h.paused and valid(h.world) and truth(h.statics:IsGamePaused(h.world)) then
        h.statics:SetGamePaused(h.world,false)
        assert(not truth(h.statics:IsGamePaused(h.world)),"could not release battle world")
    end
    if valid(h.player) and math.abs(h.player:GetPlayRate()-h.rate)<0.0001 then
        h.player:SetPlayRate(1)
    end
end

local function resume(ticket)
    if not ticket or ticket~=slow then return end
    slow=nil
    restoreClock(ticket)
end

local function endHold(h,abort)
    if not h or hold~=h then return end
    hold=nil
    if abort then
        if not failed then print("[NativeCoop] interrupted hit "..h.serial.." in "..h.phase.."\n") end
        failed=true
    end
    restoreClock(h)
end

local function endReaction(abort)
    if not reaction then return end
    local ticket=reaction
    reaction=nil
    if abort then failed=true end
    restoreClock(ticket)
end

local function releaseCue()
    -- Once a viewer accepted an order, losing the original camera before
    -- its native callback cannot count as a completed defense.
    if solo and solo.play and solo.play.grant then
        if not failed then print("[NativeCoop] lost defense camera before response "..solo.play.beat.."\n") end
        failed=true
    end
    if group and group.jump and group.jump.grant and not group.jump.agreed then failed=true end
    if jump then jump.clear(group) end
    endReaction(true)
    resume(slow)
    restoreAssignments()
    group,solo=nil,nil
    Battle.hint=nil
end

function Battle.waiting()
    local run=group or solo
    return hold or reaction or run and run.windup and run.windup.phase=="w"
end

function Battle.release()
    endHold(hold,true)
    if stream then stream.enabled=false end
    -- Undo the group override first, then undo the session assignment.
    releaseCue()
    local r=roster
    roster=nil
    if r and valid(r.config) then
        for i,key in ipairs(assignments) do
            if r.config[key]==r.applied[i] then r.config[key]=r.before[i] end
        end
    end
end

local function several(c,list)
    local first
    for s in list:gmatch("%d+") do
        local i=tonumber(s)
        if c.kinds[i]=="p" and c.life[i]=="a" then
            if first and i~=first then return true end
            first=i
        end
    end
    return false
end

-- ECounterType::NewEnumerator2 (AOE) has serialized value 3 in build
-- 23765773. StartCounterableMove sets it before some target lists appear.
local function areaAttack(c,actor)
    if actor.CurrentCounterType~=3 or not truth(actor.CanBeCountered) then return false end
    local living=0
    for i,kind in ipairs(c.kinds) do
        if kind=="p" and c.life[i]=="a" then living=living+1 end
    end
    return living>=2
end

-- Only touch a running sequence during the initial windup. Pause() would
-- violate GetCurrentBattleSequenceTime's IsPlaying check. The timer never
-- touches a UObject off the game thread or resumes a subsequent sequence.
local function sequence(actor)
    local combo=actor.CurrentComboSequence
    if not valid(combo) or not valid(combo.LevelSequenceActor) then return end
    return combo.LevelSequenceActor:GetSequencePlayer()
end

local function slowOpening(actor,ms,tick,rate,limit)
    if not ExecuteWithDelay or not ExecuteInGameThread
        or actor.CurrentActionEffectNumber~=0 then return end
    local player=sequence(actor)
    if not valid(player) or not player:IsPlaying() or player:GetPlayRate()~=1 then return end
    local ticket={player=player,rate=rate,expires=tick+limit}
    ExecuteWithDelay(ms,function()
        ExecuteInGameThread(function() resume(ticket) end)
    end)
    slow=ticket
    player:SetPlayRate(rate)
    return ticket
end

local function headStart(actor,delay,tick,world)
    if delay<16 or delay>120 then return end
    local ticket=slowOpening(actor,world and delay or math.floor(delay*8/7+0.5),tick,0.125,4)
    if ticket and world then holdWorld(ticket,world) end
end

local function coopConfig(controller)
    local pad=controller()
    if valid(pad) and pad:GetClass():GetFName():ToString()=="CoopController_C"
        and valid(pad.ModActor) and valid(pad.ModActor.CoopConfig) then return pad.ModActor.CoopConfig end
end

local heroIndex={Gustave=1,Maelle=2,Lune=3,Sciel=4,Verso=5,Monoco=6}
local function positions(settings,instance)
    if not settings.heroes then return settings.slots end
    local party=instance().CurrentParty
    if #party<1 or #party>3 then return end
    local result,seen={},{}
    for i=1,3 do result[i]=settings.slots:sub(i,i) end
    party:ForEach(function(i,item)
        local id=item:get().CharacterHardcodedName_2_2A63D4C5433428900D69748563F50580:ToString()
        assert(i>=1 and i<=3 and id~="" and id~="None" and not seen[id],"invalid party")
        seen[id]=true
        local index=heroIndex[id]
        local override=index and settings.heroes:sub(index,index)
        if override and override~="0" then result[i]=override end
    end)
    return table.concat(result)
end

local function assignRoster(settings,controller,choosing,instance,party)
    local config=coopConfig(controller)
    if not config then return false end
    local ok,slots=pcall(positions,settings,instance)
    if not ok or not slots then return false end
    if choosing and settings.campaign then slots="111" end
    if party then slots=string.rep(tostring(party),3) end
    if roster and (not valid(roster.config) or roster.config:GetAddress()~=config:GetAddress()
        or roster.slots~=slots) then
        local enabled=stream and stream.enabled
        Battle.release()
        if stream then stream.enabled=enabled end
    end
    if roster then
        if group and group.config then return true end
        for i,key in ipairs(assignments) do
            if config[key]~=roster.applied[i] then return false end
        end
        return true
    end
    local r={config=config,slots=slots,before={},applied={}}
    for i,key in ipairs(assignments) do
        local old=config[key]
        if type(old)~="number" or old%1~=0 or old<0 or old>2 then return false end
        r.before[i]=old
        r.applied[i]=tonumber(r.slots:sub(i,i))-1
    end
    roster=r
    for i,key in ipairs(assignments) do config[key]=r.applied[i] end
    return true
end

local function label(settings,seat,choosing)
    if settings.fixedRoom and not choosing then return settings.currentOwner or "Room player" end
    if seat==2 and settings.sharedName then return settings.sharedName end
    local name=settings.names and settings.names[seat]
    local tag="P"..seat
    return name and name~=tag and (name.." ("..tag..")") or tag
end

-- Match ModLibrary's Get Party Index By Name. A sorted network roster is
-- not party order. Ignore missing, ambiguous or unavailable assignments.
local function assigned(row,controller,instance,total)
    local config=coopConfig(controller)
    if not config then return end
    local party=instance().CurrentParty
    if #party<1 or #party>3 then return end
    local hero=row.stats.CharacterHardcodedName:ToString()
    local found
    party:ForEach(function(i,item)
        local name=item:get().CharacterHardcodedName_2_2A63D4C5433428900D69748563F50580:ToString()
        if name==hero then
            assert(not found)
            found=i
        end
    end)
    if not found then return end
    local n=config[assignments[found]]
    if type(n)=="number" and n%1==0 and n>=0 and n<total then return n+1,hero end
end

-- The first offer echoes a peer's opening. Only a subsequent mutual echo
-- releases the two games. Keep the sequence playing at a positive rate so
-- Unreal can still query it. Impact synchronization owns its own timer.
local function windup(run,actor,delay,tick,frame,signal)
    local c=frame.combat
    local w=run.windup
    local world=run.kind~="q" and frame.world or nil
    local early=actor.CurrentActionEffectNumber==0 and #run.hits==0
    if not w and signal and not run.started and tick-run.first<=2 and early then
        -- Both approvals can take several round trips plus mailbox polls.
        -- Resume on agreement, with at most 6 ms of sequence motion over
        -- the full 2.4 s watchdog interval at the requested rate.
        local ok,ticket=pcall(slowOpening,actor,2400,tick,0.0025,48)
        if not ok then resume(slow) run.started=true return end
        if ticket then
            w={start=tick,peer=0,phase="w",ticket=ticket}
            run.windup=w
            run.started=true
        end
    end
    if not w then return false end
    if w.phase=="w" then
        local key=table.concat({frame.map,frame.round,frame.action,c.targets,c.heroes,c.single,
            table.concat(c.life),c.events,c.cue}," ")
        w.key=w.key or key
        local t=w.ticket
        local current=sequence(actor)
        if not signal or not early or key~=w.key or slow~=t or tick>=t.expires or
            (world and not pcall(holdWorld,t,world)) or
            not valid(current) or not valid(t.player) or current:GetAddress()~=t.player:GetAddress() or
            not t.player:IsPlaying() or math.abs(t.player:GetPlayRate()-t.rate)>0.0001 then
            w.phase="x"
            resume(t)
        elseif signal.start==w.start and signal.peer>0 then
            if signal.decision==1 and w.peer==0 then
                w.peer=signal.peer
            elseif signal.decision==2 and w.peer==signal.peer then
                w.phase="a"
                resume(t)
                if not pcall(headStart,actor,delay,tick,world) then resume(slow) end
            end
        end
    end
    if w.phase=="w" then Battle.hint=Battle.hint.."  /  Syncing"
    elseif w.phase=="x" then Battle.hint="Missed attack sync  /  Check both games"
    elseif slow and (not early or tick>=slow.expires) then resume(slow) end
    c.opening=w
    c.header=c.header..":"..w.phase..w.start.."."..w.peer
    return true
end

local function timing(run,actor,delay,tick,frame,settings)
    if windup(run,actor,delay,tick,frame,settings.windup) then return end
    if slow and (tick>=slow.expires or actor.CurrentActionEffectNumber~=0 or #run.hits>0) then resume(slow) end
    if run.started or tick-run.first>2 or #run.hits>0 then return end
    local ok,err=pcall(headStart,actor,delay,tick)
    if not ok then
        print("[NativeCoop] sequence lead unavailable "..tostring(err).."\n")
        resume(slow)
    end
    run.started=slow~=nil or not ok or actor.CurrentActionEffectNumber~=0
end

local function oneHero(c)
    local target
    for s in (c.heroes..","..c.targets..","..c.single):gmatch("%d+") do
        local n=tonumber(s)
        if c.kinds[n]=="p" and c.life[n]=="a" then
            if target and target~=n then return end
            target=n
        end
    end
    return target
end

-- Luster uses independent 1.42s world delays on the three short cameras.
-- The melee sequence drives its own hit keys. Never infer a defense from
-- silence. Only the observer stops before contact, outside local input.
local strikes={
    SEQ_EnemyAttack5_CloseSide_Luster_1={1420},
    SEQ_EnemyAttack5_CloseSide_Luster_2={1420},
    SEQ_EnemyAttack5_CloseSide_Luster_3={1420},
    SEQ_LusterMeleeCombo_Simple={2033,3667},
    SEQ_LusterMeleeCombo={2033,2550,4133}
}

local function clockMs(player)
    assert(valid(player) and player:IsPlaying(),"missing defense clock")
    local now=player:GetCurrentTime()
    local t,r=now.Time,now.Rate
    local ms=(t.FrameNumber.Value+t.SubFrame)*1000*r.Denominator/r.Numerator
    assert(ms>=0 and ms<10000,"invalid defense clock")
    return ms
end

local function guardContact(run,world)
    if not reaction then
        assert(not hold and not slow,"another clock owns contact")
        local ticket={run=run}
        reaction=ticket
        ExecuteWithDelay(1500,function()
            ExecuteInGameThread(function()
                if reaction==ticket then
                    endReaction(true)
                    print("[NativeCoop] defense response expired. Reload the shared checkpoint.\n")
                end
            end)
        end)
    end
    assert(reaction.run==run)
    holdWorld(reaction,world)
end

local function playback(run,frame,settings,localSeat,row,tick)
    local c,w=frame.combat,run.windup
    if not settings.campaign then return end
    local name=frame.action:match("^act:BP_EnemyBattle_Luster_C%.[%w_.]+:Seq%.([%w_]+):0$")
    local marks=name and strikes[name]
    if not marks or c.single=="-" or c.single~=c.targets or c.single~=c.heroes then
        assert(not run.play,"changed defense identity")
        return
    end
    -- Never drop an expired campaign handshake back into pad mirroring.
    -- A camera may need a poll to start playing before it can be bound.
    assert(w or not run.started and #run.hits==0 and tick-run.first<=2,"defense opening unavailable")
    if not w or w.phase=="w" then return end
    assert(w.phase=="a","defense opening expired")
    local player=w.ticket.player
    local p=run.play
    if reaction then
        assert(reaction.run==run,"different defense hold")
        holdWorld(reaction,frame.world)
    end
    if not p then
        p={slot=c.single,beat=1,action=frame.action,localSeat=localSeat}
        run.play=p
    end
    assert(p.slot==c.single and p.action==frame.action and p.localSeat==localSeat)
    local beat=p.beat
    local response=settings.response
    local code
    if response and response.start==w.start and response.peer==w.peer and response.target==p.slot and
        response.seat==run.seat and response.beat==beat then code=response.code end
    if #run.hits>=beat then
        assert(#run.hits==beat and marks[beat],"unexpected contact")
        local result=run.hits[beat]
        local outcome=result:sub(1,1)
        assert(result:sub(2)==p.slot and (localSeat or outcome==p.grant),"unapproved defense")
        if outcome=="p" or outcome=="d" then
            assert(localSeat or p.pressed,"unrequested defense")
            if code~="a" then
                guardContact(run,frame.world)
                Battle.hint="Confirming defense with peer"
                return
            end
            endReaction(false)
        else
            assert(outcome=="h" and hold and hold.hit.run==run,"missing damage receipt")
        end
        p.beat,p.grant,p.pressed=beat+1,nil,nil
        return
    end
    if localSeat or not marks[beat] or hold or slow then return end
    local remaining=marks[beat]-clockMs(player)
    if remaining>275 then return end
    if not p.grant then
        assert(remaining>0,"missed contact gate")
        if code~="p" and code~="d" and code~="h" then
            guardContact(run,frame.world)
            Battle.hint="Waiting for "..label(settings,run.seat).." to defend"
            return
        end
        endReaction(false)
        p.grant=code
    end
    if p.pressed or p.grant=="h" or remaining>120 then return end
    assert(remaining>0,"defense replay missed contact")
    p.pressed=true
    local hero=row.object
    if p.grant=="p" then
        hero:TryStartParry({})
        assert(truth(hero.IsParrying),"parry refused")
    else
        hero:TryStartDodge({})
        assert(truth(hero.IsDodging),"dodge refused")
    end
end

local function personal(frame,settings,controller,tick,instance,actor,skill,enemy)
    local c=frame.combat
    local index=enemy and oneHero(c) or nil
    local row=c.source
    if enemy then row=index and frame.actors[c.ids[index]] end
    if not row or row.index<0 then releaseCue() return end
    local ok,seat,hero=pcall(assigned,row,controller,instance,settings.total)
    if not ok or not seat then
        releaseCue()
        if settings.slots then Battle.hint="Controller assignment unavailable" end
        return
    end
    local kind=enemy and "s" or "q"
    if solo and (solo.actor~=actor:GetAddress() or solo.skill~=skill:GetAddress()
        or solo.round~=frame.round or solo.kind~=kind or solo.ids~=table.concat(c.ids," ")) then releaseCue() end
    if not solo then
        Battle.hint=hero.."  /  "..label(settings,seat).."  /  Waiting for observer"
        local run={actor=actor:GetAddress(),skill=skill:GetAddress(),round=frame.round,kind=kind,
            ids=table.concat(c.ids," "),seat=seat,hero=hero,first=tick,hits={}}
        if enemy then
            if not observeHits() then return end
            run.stats={[row.stats:GetAddress()]=index}
        else
            if not observeQTE() then return end
            local found,manager=pcall(function() return actor.BattleManagerReference:GetOwner():GetAddress() end)
            if not found then return end
            run.manager=manager
        end
        solo=run
    end
    if solo.invalid or solo.seat~=seat or solo.hero~=hero then
        resume(slow)
        Battle.hint="Check combat controller assignments"
        return false
    end
    Battle.hint=(c.partySeat and "Party  /  " or "")..hero.."  /  "..label(settings,seat)..(enemy and " defends" or " attacks")
    c.cue=":"..kind..seat..":"..(#solo.hits==0 and "-" or table.concat(solo.hits,","))
    c.header=c.header..c.cue
    local localSeat=(seat<=settings.hosts)==settings.host
    timing(solo,actor,localSeat and 0 or settings.lead,tick,frame,settings)
    if enemy then
        local ok,err=pcall(playback,solo,frame,settings,localSeat,row,tick)
        if not ok then
            failed=true
            endReaction(true)
            print("[NativeCoop] defense playback stopped "..tostring(err).."\n")
            return false
        end
    end
    if not enemy and settings.campaign then
        solo.localSeat=localSeat
        c.attack=solo
    end
end

-- PerformActionByAI_Internal clears the action at 5, then calls the
-- enemy at 244. The reviewed direct selectors each consume one
-- RandomBool and dispatch one of two local skill handles. Cruler has
-- separate shield and tutorial branches. See Formal/TestSelectors.py.
local selectors={
    BP_EnemyBattle_ChromaMaelle_C={"chromamaelle","Skill Hande_ChromaFencing","Skill Handle_CounterStrike"},
    BP_EnemyBattle_CultistFlying_C={"cultistflying","Skill Handle_ComboAoe","Skill Handle_MeleeCombo"},
    BP_EnemyBattle_Gault_C={"gault","SkilHandle_MonoAtk1","Skill Handle Mono Atk 2"},
    BP_EnemyBattle_GaultT2_C={"gaultt2","Skill Handle_Combo1","Skill Handle_Combo2"},
    BP_EnemyBattle_GestralBuff_FeintFight_C={"gestralbuff_feintfight","Skill_FeintFight_1","Skill_FeintFight_2"},
    BP_EnemyBattle_Lancelier_C={"lancelier","Skill Handle_FastHit","Skill Handle_SlowHit"},
    BP_EnemyBattle_Luster_C={"luster","Skill Handle_3HitCombo","Skill Handle_UnleashFury"},
    BP_EnemyBattle_SpringMeadowElementalGrunt_C={"springmeadowelementalgrunt","Skill Handle_MeleeAttack","Skill Handle_ElementalAttack"},
    BP_EnemyBattle_Volester_C={"volester","Skill Handle_SpeedShot","Skill Handle_RegularShot"},
    BP_EnemyBattle_YellowForest_Chevaliere_B_C={"yellowforest_chevaliere_b","Skill Handle_AoeCombo","Skill Handle_MonoTargetAttack"},
    BP_EnemyBattle_YellowForest_Chevaliere_C_C={"yellowforest_chevaliere_c","Skill Handle_AoeCombo","Skill Handle_AoeCombo2"},
    BP_EnemyBattle_YellowForest_Sapling_C={"yellowforest_sapling","SkillHandle_RangeAttackExhaust","Skill Handle_RangeAttackMarked"},
}
local function selector(id)
    local class=id and id:match("^([%w_]+)%.")
    if class=="BP_EnemyBattle_Ramasseur_C" then return "ramasseur" end
    return class and (selectors[class] or class=="BP_EnemyBattle_Cruler_C" and "cruler")
end
-- Map_Find on SkillInstances compares the complete FRoutedEventHandle.
local routing
local aiHooks={}
local guidName="GUID_2_DFA374874639D7D56F0B8E8613D03461"
local debugName="DebugName_5_D63B100D4FC5622781141188F0888B8E"
local function readHandle(actor,key)
    local g=actor[key][guidName]
    local label=actor[key][debugName]
    if type(label)~="string" then label=label:ToString() end
    assert(type(label)=="string" and #label<128,"unknown skill label")
    local a={g.A,g.B,g.C,g.D,label}
    for i=1,4 do assert(type(a[i])=="number" and a[i]%1==0,"missing skill GUID") end
    assert(a[1]~=0 or a[2]~=0 or a[3]~=0 or a[4]~=0,"empty skill GUID")
    return a
end

local function writeHandle(actor,key,value)
    local original=readHandle(actor,key)
    if original[5]~=value[5] then actor[key][debugName]=value[5] end
    local g=actor[key][guidName]
    g.A,g.B,g.C,g.D=value[1],value[2],value[3],value[4]
    local ok=readHandle(actor,key)
    for i=1,5 do assert(ok[i]==value[i],"could not write skill handle field "..i) end
end

local function undoRoute()
    local r=routing
    if not r then return end
    local restored=true
    for i=#r.saved,1,-1 do
        local item=r.saved[i]
        if not valid(r.actor) or not pcall(writeHandle,r.actor,item.key,item.before) then restored=false end
    end
    assert(restored,"enemy skill restoration failed")
    routing=nil
end

local function route(actor,keys,selected)
    local originals,seen={},{}
    for i,key in ipairs(keys) do
        local value=readHandle(actor,key)
        local name=table.concat(value,".")
        assert(not seen[name],"ambiguous enemy skills")
        originals[i],seen[name]=value,true
    end
    routing={actor=actor,saved={}}
    for i,key in ipairs(keys) do
        if i~=selected then
            table.insert(routing.saved,{key=key,before=originals[i]})
            writeHandle(actor,key,originals[selected])
        end
    end
end

-- GetAllEnemiesExceptSelf iterates the manager array. GetCurrentShieldPoints
-- delegates to PuppetedBy. Keep the predicate local and reject invalid chains.
local function unshielded(actor,mgr)
    local n,any=0,false
    assert(#mgr.Enemies<=32,"enemy array too large")
    mgr.Enemies:ForEach(function(_,p)
        local other=p:get()
        assert(valid(other),"invalid enemy")
        n=n+1
        if other:GetAddress()~=actor:GetAddress() then
            local stats=other.AC_jRPG_CharacterStats
            assert(valid(stats),"missing enemy stats")
            local hp=stats.CurrentHP
            local visited={}
            while valid(stats.PuppetedBy) do
                local a=stats:GetAddress()
                assert(not visited[a],"cyclic shield owner")
                visited[a]=true
                stats=stats.PuppetedBy
            end
            local shields=stats.CurrentShieldPoints
            assert(type(shields)=="number" and shields>=0,"missing enemy shields")
            if hp>0 and shields==0 then any=true end
        end
    end)
    assert(n==#mgr.Enemies,"incomplete enemy array")
    return any
end

local function beforeAI(ctx,reason)
    if not inside or failed or not stream or not stream.enabled or not stream.campaign then return end
    local actor=ctx:get()
    if not valid(actor) then return end
    local id=byActor[actor:GetAddress()]
    local spec=selector(id)
    if not spec then return end
    local why=reason:get()
    if type(why)~="string" then why=why:ToString() end
    if why~="PerformActionByAIInternal" then return end
    local mgr=actor.BattleManagerReference
    assert(not routing and valid(mgr) and valid(mgr.CurrentCharacter) and
        mgr.CurrentCharacter:GetAddress()==actor:GetAddress() and mgr.TurnCount>0,"wrong enemy turn")
    if spec=="ramasseur" then
        -- Build 23765773 chooses an initial coin once, then inverts
        -- FlipFlopA before every dispatch. Seed only the first choice.
        -- Read back each native toggle instead of rerolling every turn.
        local bit=actor.FlipFlopA
        assert(bit==true or bit==false or bit==1 or bit==0,"missing Ramasseur branch")
        stream.alternating=stream.alternating or {}
        local prior=stream.alternating[id]
        if prior then
            assert(prior.address==actor:GetAddress() and mgr.TurnCount>prior.turn and
                truth(bit)==prior.next,"unexpected Ramasseur branch")
        else
            local key=rolls.event(stream.map,encounter,mgr.TurnCount,"ai",id,id,0,spec)
            local first=rolls.word(stream.seed,key,0)<2147483648
            if truth(bit)~=first then actor.FlipFlopA=first end
            assert(truth(actor.FlipFlopA)==first,"Ramasseur branch refused")
        end
        local selected=truth(actor.FlipFlopA)
        stream.alternating[id]={address=actor:GetAddress(),turn=mgr.TurnCount,next=not selected}
        routing={actor=actor,saved={},toggle=selected}
        print("[NativeCoop] approved Ramasseur turn "..mgr.TurnCount.." skill "..(selected and 1 or 2).."\n")
        return
    end
    if spec=="cruler" then
        local key=rolls.event(stream.map,encounter,mgr.TurnCount,"ai",id,id,0,"cruler")
        local tutorial=truth(actor.ShouldPlayTutorial)
        local shield=not tutorial and truth(actor.CanApplyShield)
        local selected=rolls.cruler(tutorial,shield,shield and unshielded(actor,mgr),
            rolls.word(stream.seed,key,0),rolls.word(stream.seed,key,1))
        route(actor,{"SkillHandleShieldTeam","Skill Handle_Hammer2xCombo","Skill Handle_JumpCombo"},selected)
        print("[NativeCoop] approved Cruler turn "..mgr.TurnCount.." skill "..selected.."\n")
        return
    end
    local key=rolls.event(stream.map,encounter,mgr.TurnCount,"ai",id,id,0,spec[1])
    local selected=rolls.word(stream.seed,key,0)<2147483648 and 1 or 2
    route(actor,{spec[2],spec[3]},selected)
    print("[NativeCoop] approved "..spec[1].." turn "..mgr.TurnCount.." skill "..selected.."\n")
end

local function bindAI()
    local path="/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base.BP_jRPG_Character_Battle_Base_C:"
    local function bind(name,fn)
        if aiHooks[name] then return end
        local a,b=RegisterHook(path..name,function(...)
            local ok,err=pcall(fn,...)
            if not ok then
                failed=true
                pcall(undoRoute)
                print("[NativeCoop] enemy routing stopped "..tostring(err).."\n")
            end
        end)
        assert(type(a)=="number" or type(b)=="number","missing AI callback")
        aiHooks[name]=true
    end
    bind("PerformActionByAI_Internal",function(ctx)
        if routing and routing.actor:GetAddress()==ctx:get():GetAddress() then
            if routing.toggle~=nil then
                local bit=routing.actor.FlipFlopA
                assert((bit==true or bit==false or bit==0 or bit==1) and
                    truth(bit)~=routing.toggle,"Ramasseur did not alternate")
            end
            undoRoute()
        end
    end)
    bind("ClearActionEffectNumber",beforeAI)
end

function Battle.controls(frame,settings,controller,tick,instance)
    if routing then
        undoRoute()
        failed=true
        return false
    end
    if stream then
        stream.campaign=settings and settings.campaign
        if stream.campaign and not aiHooks.ClearActionEffectNumber then
            for _,id in pairs(byActor) do
                if selector(id) then
                    local ok,err=pcall(bindAI)
                    if not ok then
                        failed=true
                        print("[NativeCoop] enemy hook unavailable "..tostring(err).."\n")
                        return false
                    end
                    break
                end
            end
        end
    end
    local c=frame and frame.combat
    if not settings or not c then Battle.release() return end
    -- Unleash Fury uses a new camera for each hero, so no individual
    -- frame declares multiple simultaneous targets. Grant Party control
    -- throughout each of its three windows, keeping the real hit target.
    if settings.campaign and (settings.seat or 0)>0 and
        frame.action:match("^act:BP_EnemyBattle_Luster_C%.[%w_.]+:Seq%.SEQ_EnemyAttack5_CloseSide_Luster_[123]:0$") then
        c.partySeat=settings.seat
    end
    if settings.slots and not assignRoster(settings,controller,frame.action:sub(1,7)=="choose:",instance,c.partySeat) then
        Battle.release()
        Battle.hint="Waiting for co-op assignments"
        return false
    end
    -- A queued revival temporarily removes the target from oneHero.
    -- Preserve the original opening and defender until the native callback.
    if hold and hold.hit.run==solo and (next(hold.reviving) or table.concat(c.life):find("q")) then
        Battle.hint="Waiting for hit callbacks"
        return
    end
    local actor=c and c.source and c.source.object
    local skill=actor and frame.skill
    if not actor or not valid(skill) then
        releaseCue()
        if c.active and c.active.index>=0 and frame.action:sub(1,7)=="choose:" and not truth(c.active.object["Enemy?"]) then
            local ok,seat,hero=pcall(assigned,c.active,controller,instance,settings.total)
            if ok and seat then
                Battle.hint=hero.."  /  "..label(settings,seat,true).." chooses"
                c.cue=":t"..seat..":-"
                c.header=c.header..c.cue
            elseif settings.slots then Battle.hint="Controller assignment unavailable" end
        end
        return
    end
    if group and (group.actor~=actor:GetAddress() or group.skill~=skill:GetAddress()
        or group.round~=frame.round or group.player~=settings.seat-1
        or group.ids~=table.concat(c.ids," ")) then releaseCue() end
    local enemy=truth(actor["Enemy?"])
    if not group then
        if not enemy or not several(c,c.heroes) and not several(c,c.targets) and not areaAttack(c,actor) then
            return personal(frame,settings,controller,tick,instance,actor,skill,enemy)
        end
        releaseCue()
        group={actor=actor:GetAddress(),skill=skill:GetAddress(),round=frame.round,
            player=settings.seat-1,first=tick,ids=table.concat(c.ids," "),hits={}}
    end
    if slow and (tick>=slow.expires or actor.CurrentActionEffectNumber~=0) then resume(slow) end
    if settings.seat==0 then
        if settings.campaign then
            local present,mask={},0
            for i,id in ipairs(c.ids) do
                if c.kinds[i]=="p" and c.life[i]=="a" then
                    local ok,n=pcall(assigned,frame.actors[id],controller,instance,settings.total)
                    if not ok or not n then return false end
                    if not present[n] then
                        present[n]=true
                        mask=mask+2^(n-1)
                    end
                end
            end
            if mask==0 then return false end
            c.cue=string.format(":i%d:-",mask)
            c.header=c.header..c.cue
        end
        Battle.hint="GROUP ATTACK  /  Defend individually"
        return
    end
    if not group.config then
        local config=coopConfig(controller)
        if not config then
            Battle.hint="GROUP ATTACK  /  Individual defense - co-op config unavailable"
            return
        end
        local before={}
        for i,key in ipairs(assignments) do
            local v=config[key]
            if type(v)~="number" or v%1~=0 or v<0 or v>2 then
                Battle.hint="GROUP ATTACK  /  Individual defense - unknown assignments"
                return
            end
            before[i]=v
        end
        if not observeHits() then
            Battle.hint="GROUP ATTACK  /  Individual defense - hit observer unavailable"
            return
        end
        group.stats={}
        for i,id in ipairs(c.ids) do
            if c.kinds[i]=="p" then group.stats[frame.actors[id].stats:GetAddress()]=i end
        end
        group.config,group.before=config,before
        for _,key in ipairs(assignments) do config[key]=group.player end
    end
    local config=group.config
    for _,key in ipairs(assignments) do
        if not valid(config) or config[key]~=group.player then
            Battle.release()
            Battle.hint="GROUP ATTACK  /  Check controller assignments"
            return
        end
    end
    Battle.hint="GROUP ATTACK  /  "..label(settings,settings.seat).." defends all"
    if group.invalid then
        Battle.hint="GROUP ATTACK  /  Hit observations unavailable"
        return false
    end
    c.cue=":g"..settings.seat..":"..(#group.hits==0 and "-" or table.concat(group.hits,","))
    c.header=c.header..c.cue
    timing(group,actor,settings.delay,tick,frame,settings)
    if settings.campaign and group.windup and group.windup.phase=="a" then
        local g=group
        local function abort(err)
            failed=true
            endReaction(true)
            print("[NativeCoop] jump gate stopped "..tostring(err).."\n")
        end
        local ok,waiting=pcall(function()
            jump=jump or require("jump")
            local world=frame.world
            if reaction then
                assert(reaction.run==g,"changed Party defense hold")
                holdWorld(reaction,world)
            end
            return jump.poll(g,frame,settings,tick,require("transitions"),
                function() assert(g==group and not failed) guardContact(g,world) end,
                function() endReaction(false) end,abort,clockMs)
        end)
        if not ok then abort(waiting) return false end
        if waiting then
            Battle.hint=g.jump and g.jump.cruler and not g.jump.agreed and
                "Waiting for Party jump results" or "Confirming Party jump counter"
        end
    end
end

-- Passive effects can run even when a death and a revive both fit between
-- polls. Observe the native notifications. Never invoke or cancel them.
local function note(id,dead)
    if #history<129 then history[#history+1]={id=id,dead=dead} end
    known[id]=dead
end

local function observe(path,dead)
    local pre,post=RegisterHook(path,function(context)
        if not inside then return end
        local id=byActor[context:get():GetAddress()]
        if id then note(id,dead) end
    end)
    if type(pre)~="number" and type(post)~="number" then error("hook unavailable") end
end

-- Observe only the notification of a real roster target. The object's
-- address never leaves this process. Do not replay modifiers or reroll.
local function recordDamage(context)
    local obj=context:get()
    if not valid(obj.TargetCharacter) or not targetsByAddress[obj.TargetCharacter:GetAddress()] then return end
    assert(not hold,"another damage object crossed the hit barrier")
    if stream and stream.pending[obj:GetAddress()] then error("unconfirmed critical roll") end
    local reason=obj.DamageReason
    assert(#damage<512 and type(reason)=="number" and reason%1==0 and reason>=0 and reason<=255)
    damage[#damage+1]=string.format("%02X%d",reason,truth(obj.IsCriticalHit) and 1 or 0)
end

-- Build 23765773. Init sets ValueState_CriticalHitRoll to 2. RollCriticalHit
-- calls the threshold getter at 570, reads CriticalRoll at 593 and locks
-- the result at 665 (state 3). Ignore later calls from the modifier code.
local function replaceRoll(context,out)
    local obj=context:get()
    if not valid(obj) or obj.ValueState_CriticalHitRoll~=2 or truth(obj.IsCriticalHit) then return end
    local original=obj.CriticalRoll
    -- Both forced outcomes use endpoints. Leave them and pre-set flags alone.
    if original==0 or original==100 then return end
    if not valid(obj.SourceCharacter) or not valid(obj.TargetCharacter) then return end
    local source=targetsByAddress[obj.SourceCharacter:GetAddress()]
    local target=targetsByAddress[obj.TargetCharacter:GetAddress()]
    if not source or not target then return end
    local turn,action=stream.action(byActor)
    if not turn then return end
    local reason=obj.DamageReason
    local goal=out:get()
    assert(type(original)=="number" and original>0 and original<100)
    assert(type(goal)=="number" and math.abs(goal)<math.huge)
    assert(type(reason)=="number" and reason%1==0 and reason>=0 and reason<256)
    local address=obj:GetAddress()
    assert(not stream.pending[address])
    local event=rolls.event(stream.map,encounter,turn,action,source,target,reason,"crit")
    local draw,word=rolls.next(stream,event)
    local pending={draw=draw,result=draw<=goal,word=word}
    stream.pending[address]=pending
    -- Only an acknowledged single-target enemy opening has an owned
    -- sequence clock. Retain values and IDs, never the damage UObject.
    if solo and solo.kind=="s" and solo.windup and solo.windup.phase=="a" and
        source==stream.owner and stream.kinds[target]=="p" and goal>=0 and goal<=100 then
        assert(not hold and not stream.tracked[address])
        pending.hit={run=solo,action=action,turn=turn,source=source,target=target,
            reason=reason,occurrence=stream.counts[event]-1,word=word,critical=pending.result,
            goal=math.floor(goal*1000000+0.5),hp=obj.TargetCharacter.CurrentHP,
            shields=obj.TargetCharacter.CurrentShieldPoints,reactions=#solo.hits,phase=0}
    end
    obj.CriticalRoll=draw
    assert(obj.CriticalRoll==draw)
    return word
end

local function checkRoll(context)
    local obj=context:get()
    local address=obj:GetAddress()
    local expected=stream.pending[address]
    if not expected then return end
    stream.pending[address]=nil
    assert(obj.ValueState_CriticalHitRoll==3 and obj.CriticalRoll==expected.draw and
        truth(obj.IsCriticalHit)==expected.result)
    stream.verified=stream.verified+1
    if expected.hit then stream.tracked[address]=expected.hit end
    return expected.word
end

local function guard(fn)
    return function(...)
        if not inside or failed or not stream or not stream.enabled then return end
        local ok,word=pcall(fn,...)
        if ok then return word end
        failed=true
        pcall(endHold,hold,true)
        print("[NativeCoop] combat callback check failed. Reload a shared checkpoint. "..tostring(word).."\n")
    end
end

local path={"dealt","received","active","active","init","final"}
local tail={"notify","clamp","public","deathcheck","finish"}

-- Blueprint callbacks return after the native work. Slow the active
-- sequence at notification, before returning to the next animation beat.
-- The game thread never waits on a socket, timer, file or another thread.
local function beginHold(hit)
    local w=hit.run.windup
    assert(not hold and solo==hit.run and w.phase=="a")
    resume(slow)
    local player=w.ticket.player
    assert(valid(player) and player:IsPlaying() and player:GetPlayRate()==1)
    local h={player=player,rate=0.01,hit=hit,index=#damage,serial=stream.serial+1,
        phase="p",peer=0,reviving={}}
    hold=h
    ExecuteWithDelay(1500,function()
        ExecuteInGameThread(function()
            if hold~=h then return end
            endHold(h,true)
            print("[NativeCoop] hit "..h.serial.." timed out in "..h.phase..". Reload a shared checkpoint.\n")
        end)
    end)
    player:SetPlayRate(h.rate)
end

local function impact(h,ctx,...)
    local tag=h.tag
    if tag=="sequence.effect" then
        -- ActivateActionEffect dispatches to the manager at 1404. Only
        -- after damage returns does the owning actor increment at 1509.
        -- A poll seeing a new number without this exact return is unsafe.
        if not hold then return end
        local hit=hold.hit
        local actor=ctx:get()
        if not valid(actor) or byActor[actor:GetAddress()]~=hit.source then return end
        local prefix,n=hit.action:match("^(act:.-:)(%d+)$")
        local turn,action=stream.action(byActor)
        assert(prefix and hit.finished and not hit.returned and not hold.stable and
            hold.index==#damage and turn==hit.turn and action==prefix..(tonumber(n)+1),
            "unexpected enemy action effect return")
        hit.returned=action
        return
    end
    if h.mode=="stats" then
        if hold then
            local stats=ctx:get()
            local id=targetsByAddress[stats:GetAddress()]
            if id then
                if tag=="Resurrect" and stats.CurrentHP==0 then hold.reviving[id]=true
                elseif tag=="ResurrectInternal" then hold.reviving[id]=nil end
            end
        end
        return
    end
    local param=ctx
    if h.mode>0 then param=select(h.mode,...) end
    local obj=param and param:get()
    if not valid(obj) then return end
    local address=obj:GetAddress()
    local hit=stream.tracked[address]
    if not hit then return end
    assert(targetsByAddress[obj.SourceCharacter:GetAddress()]==hit.source and
        targetsByAddress[obj.TargetCharacter:GetAddress()]==hit.target and
        obj.DamageReason==hit.reason and truth(obj.IsCriticalHit)==hit.critical)
    -- Successful defenses leave through Cancel before the committed tail.
    if tag=="cancel" then
        assert(not hold)
        stream.tracked[address]=nil
        return
    end
    if tag=="active" and (hit.phase==0 or hit.phase>=#path) then return end
    if tag=="absorb" then
        assert(hit.phase==#path and not hit.absorbed)
        hit.absorbed=true
        return
    end
    hit.phase=hit.phase+1
    assert(tag==(path[hit.phase] or tail[hit.phase-#path]))
    if tag=="notify" then
        assert(truth(obj.IsAbsorbedByShield)==(hit.absorbed or false))
        beginHold(hit)
    elseif tag=="finish" then
        assert(hold and hold.hit==hit)
        stream.tracked[address]=nil
        hit.after=obj.TargetCharacter.CurrentHP
        hit.remaining=obj.TargetCharacter.CurrentShieldPoints
        hit.finished=true
        -- A short Luster camera can expire in the gap before the next
        -- bridge poll. Its latent timer runs on the world clock. Pause at
        -- the confirmed return for a living target, after the native death
        -- check. Leave lethal hits and queued revivals to checkpoint().
        if hit.run.play and hit.hp>0 and hit.after>0 and not next(hold.reviving) then
            holdWorld(hold,hit.run.windup.ticket.world)
        end
    end
end

function Battle.armRolls(frame,seed)
    if stream then stream.enabled=false end
    if not seed or not inside or not frame or not frame.combat then return true end
    if not criticalHooks then
        local ok,bound=pcall(function()
            rolls=require("rolls")
            local trace=require("combat_trace")
            return trace.bindCritical(guard(replaceRoll),guard(checkRoll)) and trace.watchImpact(guard(impact))
        end)
        criticalHooks=ok and bound
        if not criticalHooks then
            failed=true
            print("[NativeCoop] required critical roll hooks unavailable.\n")
            return false
        end
    end
    if not stream then
        stream=rolls.new(seed)
        stream.tracked,stream.serial={},0
        stream.map=frame.map
        stream.action=frame.rollAction
    end
    if seed~=stream.seed or frame.map~=stream.map then failed=true return false end
    stream.owner=frame.action:match("^act:([^:]+):")
    stream.kinds={}
    for i,id in ipairs(frame.combat.ids) do stream.kinds[id]=frame.combat.kinds[i] end
    stream.enabled=true
    return true
end

local function integer(v)
    assert(type(v)=="number" and v>=0 and v<=2147483647 and v%1==0)
    return string.format("%d",v)
end

local function health(v)
    assert(type(v)=="number" and v>=0 and v<=2147483647)
    return string.format("%.6f",v)
end

-- The receipt can settle one still-living defender. Never dispatch damage
-- twice. No remote address, actor name or action enters the local lookup.
local function settle(h,frame,signal,dst,host,commit)
    if not signal.outcome then return end
    local hit=h.hit
    local row=frame.actors[hit.target]
    local run=hit.run
    assert(solo==run and run.kind=="s" and signal.target==dst and signal.seat==run.seat and
        run.hits[#run.hits]=="h"..dst and frame.combat.life[dst]=="a" and
        not hit.absorbed and hit.shields==hit.remaining and row.stats.CurrentShieldPoints==hit.remaining and
        run.stats[row.stats:GetAddress()]==dst and health(row.hp)==health(hit.after) and
        health(row.stats.CurrentHP)==health(hit.after) and hit.hp>hit.after and hit.after>0 and
        signal.hp>0 and signal.hp<hit.hp and not h.applied,"invalid committed impact")
    if host then assert(health(hit.after)==health(signal.hp),"host impact changed") end
    if not commit then return end
    h.applied=true
    if not host and health(hit.after)~=health(signal.hp) then
        row.stats.CurrentHP=signal.hp
        row.hp=row.stats.CurrentHP
        assert(health(row.hp)==health(signal.hp),"host HP write failed")
    end
end

-- Resurrect can enqueue the target until ProcessNextPendingResurrect.
-- A paused sequence may never reach that callback. Confirm the exact
-- manager queue and parameters while the target is still dead. Never
-- drain it, set HP or dispatch a resurrection from the bridge.
local function queuedRevival(h,frame)
    if not next(h.reviving) then return "" end
    local c,id=frame.combat,h.hit.target
    if not h.reviving[id] or next(h.reviving,id) or next(h.reviving)~=id then return nil end
    local row=frame.actors[id]
    if not row or row.hp~=0 or h.hit.after~=0 or c.cue then return nil end
    local manager=row.object.BattleManagerReference
    if not valid(manager) then return nil end
    local queue=manager.PendingResurrects
    if not queue or #queue~=1 then return nil end
    local found
    queue:ForEach(function(_,item)
        local stats=item:get()
        if valid(stats) and stats:GetAddress()==row.stats:GetAddress() then found=true end
    end)
    if not found then return nil end
    local params=row.stats.NextResurrectParameters
    local target=params.TargetCharacter_9_72D2022545E79C284083B4938E31215C
    local source=params.SourceCharacter_7_FF361FF84BB086090F8FCE9467E3746F
    local amount=params.HPPercentage_6_3E862F8B4E6FCAAF92232E82C9DFABF7
    if not valid(target) or target:GetAddress()~=row.stats:GetAddress() or not valid(source) or
        type(amount)~="number" or not (amount>0 and amount<=2147483647) then return nil end
    local from,to
    for i,name in ipairs(c.ids) do
        if name==id and c.life[i]=="d" then to=i end
        if c.kinds[i]~="x" and frame.actors[name].stats:GetAddress()==source:GetAddress() then from=i end
    end
    if not from or not to then return nil end
    return string.format(",q%d.%d.%.17g",to,from,amount)
end

local function checkpoint(frame,settings,tick)
    local h=hold
    local hit,c=h.hit,frame.combat
    local player=c.source and sequence(c.source.object)
    assert(valid(player) and valid(h.player) and player:GetAddress()==h.player:GetAddress() and
        player:IsPlaying() and math.abs(player:GetPlayRate()-h.rate)<0.0001)
    assert(hit.finished and frame.action==(hit.returned or hit.action) and frame.round==hit.turn and
        hit.run.ids==table.concat(c.ids," ") and h.index==#damage,"impact changed after damage")
    Battle.hint="Syncing hit "..h.serial.." with host"
    local queued=queuedRevival(h,frame)
    local vitals,shields={},{}
    local src,dst
    for i,id in ipairs(c.ids) do
        if id==hit.source then src=i end
        if id==hit.target then dst=i end
        local row=frame.actors[id]
        if c.life[i]=="q" or not queued then
            assert(not h.start)
            h.stable=nil
            return false
        end
        shields[i]=c.kinds[i]=="x" and "0" or integer(row.stats.CurrentShieldPoints)
        vitals[i]=string.format("%.6f/%.6f/%d",row.hp,row.ap,row.turn)
    end
    assert(src and dst)
    assert((solo==hit.run and c.opening==hit.run.windup and c.opening.phase=="a") or
        (c.life[dst]=="d" and not c.cue))
    if c.life[dst]=="a" and not hit.absorbed and hit.hp>hit.after and hit.after>0 then
        -- The last hN in the history may belong to a previous contact.
        -- Wait for this callback instead of treating silence as a miss.
        if #hit.run.hits==hit.reactions then return false end
        assert(#hit.run.hits==hit.reactions+1 and hit.run.hits[#hit.run.hits]=="h"..dst,
            "missing or contradictory hit response")
    end
    holdWorld(h,frame.world)
    local evidence=table.concat({h.index,src,dst,hit.occurrence,string.format("%.0f",hit.word),
        integer(hit.goal),health(hit.hp),health(hit.after),integer(hit.shields),integer(hit.remaining),
        hit.absorbed and "1" or "0",table.concat(shields,".")},",")..queued
    -- Exclude the local poll revision. A death and automatic resurrection
    -- may complete in one poll, so compare the ordered life history as well.
    local key=table.concat({evidence,table.concat(vitals,","),table.concat(c.life),
        table.concat(c.defense),c.events,c.targets,c.heroes,c.single,c.cue or "-"}," ")
    if h.stable~=key then
        assert(not h.start)
        h.stable=key
        return false
    end
    h.start=h.start or tick
    local signal=settings.hit
    if signal and signal.start==h.start and signal.serial==h.serial and signal.peer>0 then
        if not settings.host and signal.decision==1 and h.phase=="p" then
            settle(h,frame,signal,dst,false,false)
            h.outcome=signal.outcome
            h.phase,h.peer="a",signal.peer
        elseif settings.host and signal.decision==2 and h.phase=="p" or
            not settings.host and signal.decision==3 and h.phase=="a" and signal.peer==h.peer then
            assert(settings.host or signal.outcome==h.outcome,"host changed the acknowledged impact")
            settle(h,frame,signal,dst,settings.host,true)
            local suffix=signal.outcome and ","..signal.outcome or ""
            stream.serial=h.serial
            stream.committed="~r,"..h.serial..","..h.start..","..signal.peer..suffix
            stream.expected="~r,"..h.serial..","..signal.peer..","..h.start..suffix
            endHold(h,false)
            return true
        end
    end
    c.header=c.header.."~"..table.concat({h.phase,h.serial,h.start,h.peer,evidence},",")..
        (h.outcome and ","..h.outcome or "")
    return true
end

function Battle.receipt(frame,settings,tick)
    if not frame or not frame.combat or not stream then return true end
    if hold then
        local ok,ready=pcall(checkpoint,frame,settings,tick)
        if not ok then
            endHold(hold,true)
            print("[NativeCoop] hit snapshot failed. Reload a shared checkpoint. "..tostring(ready).."\n")
            return false
        end
        if not ready then return false end
    end
    if not hold and stream.committed then frame.combat.header=frame.combat.header..stream.committed end
    return true
end

local function observeDamage(context)
    if not inside or failed then return end
    local ok,err=pcall(recordDamage,context)
    if not ok then
        failed=true
        print("[NativeCoop] damage notification stopped "..tostring(err).."\n")
    end
end

local function listen()
    if deaths and revivals and listening then return true end
    if not RegisterHook then return false end
    local path="/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base.BP_jRPG_Character_Battle_Base_C:"
    if not deaths then deaths=pcall(observe,path.."OnDeath",true) end
    if not revivals then revivals=pcall(observe,path.."OnResurrected",false) end
    if not listening then
        local ok,bound=pcall(function() return require("combat_trace").watchDamage(observeDamage) end)
        listening=ok and bound
    end
    return deaths and revivals and listening
end

local function outcome()
    return "!"..encounter..":"..finalTurn..":"..(#damage==0 and "-" or table.concat(damage))..
        (result and ":"..result or "")
end

local resultManager,resultBound
local function readResult(mgr)
    local value=mgr:GetBattleEndState()
    if value==1 or value==2 or value==3 then result=value
    elseif value==0 then result=nil end
end

-- Read the accepted enum after StartBattleEndFlow. The requested value
-- may have been ignored. Some exits complete between game-thread polls.
local function ended(context)
    if not inside or not resultManager then return end
    local ok=pcall(function()
        local mgr=context:get()
        if mgr:GetAddress()==resultManager then readResult(mgr) end
    end)
    if not ok then failed=true end
end

function Battle.results(mgr,reportingVictory)
    if not inside or not valid(mgr) or hold then return end
    resultManager=mgr:GetAddress()
    if not resultBound then resultBound=require("combat_trace").watchResult(ended) end
    if not reportingVictory and not mgr:IsBattleEnding() then
        if result==2 then readResult(mgr) end
        return
    end
    readResult(mgr)
    if not result then return end
    if reportingVictory and result==1 then
        return {mode="V",screen="verdict.1",outcome=outcome()}
    end
    if valid(mgr.BattleEndScreenReference) and mgr.BattleEndScreenReference:IsVisible() then
        return {mode="V",screen="result."..result,outcome=outcome()}
    end
end

function Battle.leave()
    undoRoute()
    Battle.release()
    if inside then
        if stream then
            if next(stream.pending) or next(stream.tracked) then failed=true end
            print("[NativeCoop] verified "..stream.verified.." of "..stream.total.." shared critical rolls\n")
            stream=nil
        end
        -- Persist evidence even if the companion missed the final battle tick.
        Battle.outcome=outcome()
        result,resultManager=nil,nil
        history,byActor,known={},{},{}
        damage,targetsByAddress,finalTurn={},{},0
    end
    inside=false
end

function Battle.failed() return failed end

function Battle.enter()
    if not inside then encounter=encounter+1 end
    inside=true
end

function Battle.reset()
    Battle.leave()
    encounter,high=0,0
    Battle.outcome,failed=nil,false
end

local function describe(row)
    if row.index<0 then return "x","x","0" end -- dummy or non-combatant
    local actor,stats=row.object,row.stats
    local enemy=truth(actor["Enemy?"])
    local dead=truth(actor["Dead?"])
    local queued=truth(stats.bIsDeathQueuedForTurnEnd) or dead~=(row.hp==0)
    local hit=truth(stats.HasReceivedHitDuringCurrentSkill)
    local parry=truth(stats.HasParriedAllHitsDuringCurrentSkill)
    return enemy and "e" or "p", queued and "q" or dead and "d" or "a",
        tostring((hit and 1 or 0)+(parry and 2 or 0))
end

local function target(c,object)
    if not object or not object:IsValid() then return "-" end
    local index=c.byAddress[object:GetAddress()]
    if not index or c.kinds[index]=="x" then return nil end
    return tostring(index)
end

-- Never cache a TArray wrapper or its elements beyond this game-thread tick.
local function collect(c,array,heroes)
    if #array==0 then return "-" end
    if #array>32 then return nil end
    local list={}
    array:ForEach(function(i,param)
        local index=target(c,param:get())
        if not index or index=="-" or heroes and c.kinds[tonumber(index)]~="p" then return true end
        list[i]=index
    end)
    if #list~=#array then return nil end
    return table.concat(list,",")
end

function Battle.capture(frame,owner,tick,guest)
    if not listen() then return nil,"waiting for battle result hooks" end
    finalTurn=math.max(finalTurn,frame.round)
    local c={encounter=encounter,ids={},byAddress={},kinds={},life={},defense={},guest=guest,active=owner and frame.actors[owner]}
    for id in pairs(frame.actors) do c.ids[#c.ids+1]=id end
    table.sort(c.ids)
    if #c.ids>32 then return nil,"too many battle actors" end
    local slots,actors,receivers={},{},{}
    for i,id in ipairs(c.ids) do
        local row=frame.actors[id]
        c.byAddress[row.object:GetAddress()]=i
        c.kinds[i],c.life[i],c.defense[i]=describe(row)
        if c.kinds[i]~="x" then
            actors[row.object:GetAddress()]=id
            receivers[row.stats:GetAddress()]=id
            slots[id]=i
            if c.life[i]~="q" then
                local dead=c.life[i]=="d"
                if known[id]~=nil and known[id]~=dead then note(id,dead) end
                known[id]=dead
            end
        end
    end
    byActor=actors
    targetsByAddress=receivers
    if #history>128 then return nil,"battle event limit reached" end
    local events={}
    for i,event in ipairs(history) do
        -- Summons and earlier waves can leave the roster. Keep their events
        -- in the comparison using the old identity, never a reused slot.
        events[i]=(event.dead and "d" or "r")..(slots[event.id] or "."..event.id)
    end
    c.events=#events==0 and "-" or table.concat(events,",")
    c.damageCount=#damage
    if #damage>0 then c.events=c.events.."#"..table.concat(damage) end
    c.eventCount=#history
    local targets,heroes,single="-","-","-"
    -- A choice cursor belongs to the player. Only synchronize a committed action.
    if owner and frame.action:sub(1,4)=="act:" then
        local source=frame.actors[owner]
        c.source=source
        targets=collect(c,source.stats.TargetedCharacters,false)
        heroes=collect(c,source.object.AcquiredHeroTargets,true)
        single=target(c,source.object.TargetedCharacter)
        if not targets or not heroes or not single then return nil,"waiting for battle targets" end
    end
    c.targets,c.heroes,c.single=targets,heroes,single
    c.header=table.concat({guest and "!G" or "!H",encounter,tick,table.concat(c.kinds),
        table.concat(c.life),table.concat(c.defense),targets,heroes,single,c.events},":")
    frame.combat=c
    return frame
end

local function indices(s,kinds,heroes)
    local list={}
    if s=="-" then return list end
    for index in s:gmatch("[^,]+") do
        local n=tonumber(index)
        if not n or not kinds[n] or kinds[n]=="x" or heroes and kinds[n]~="p"
            or tostring(n)~=index or #list>=32 then return nil end
        list[#list+1]=n
    end
    if table.concat(list,",")~=s then return nil end
    return list
end

local function replacement(c,old,new,heroes)
    local a,b=indices(old,c.kinds,heroes),indices(new,c.kinds,heroes)
    if not a or not b or #a~=#b then return nil end
    for i,n in ipairs(b) do
        if c.kinds[a[i]]~=c.kinds[n] or c.life[a[i]]~=c.life[n]
            or a[i]~=n and c.life[n]~="a" then return nil end
    end
    return b
end

local function redirect(frame,array,list)
    local ids=frame.combat.ids
    array:ForEach(function(i,param)
        local other=frame.actors[ids[list[i]]].object
        if param:get():GetAddress()~=other:GetAddress() then param:set(other) end
    end)
end

function Battle.install(frame,header,changes)
    local c=frame.combat
    if not inside or not c.guest or failed or hold or c.damageCount~=#damage then return false end
    if frame.trial then
        if header:sub(-#frame.trial)~=frame.trial then return false end
        header=header:sub(1,-#frame.trial-1)
    end
    if stream and stream.expected then
        if header:sub(-#stream.expected)~=stream.expected then return false end
        header=header:sub(1,-#stream.expected-1)
    end
    local targetOnly=false
    if c.opening then
        local base,phase,start,peer=header:match("^(.+):([wa])(%d+)%.(%d+)$")
        local w=c.opening
        if not base or phase~=w.phase or tonumber(start)==0 then return false end
        if phase=="w" then
            if peer~="0" or w.peer~=0 or c.source.object.CurrentActionEffectNumber~=0 then return false end
            targetOnly=true
        elseif tonumber(start)~=w.peer or tonumber(peer)~=w.start then return false end
        header=base
    end
    local crossSeat=false
    if c.cue then
        if header:sub(-#c.cue)~=c.cue then
            if not (c.cue:match("^:s[123]:%-$") and header:match(":s[123]:%-$")
                and c.source.object.CurrentActionEffectNumber==0) then return false,"waiting for combat observations" end
            crossSeat=true
        end
        header=header:sub(1,-#c.cue-1)
    end
    local battle,seq,kinds,life,defense,targets,heroes,single,events=
        header:match("^!H:(%d+):(%d+):([pex]+):([adqx]+):([0-3]+):([%d,%-]+):([%d,%-]+):([%d%-]+):([%w_.,#%-]+)$")
    seq=tonumber(seq)
    if tonumber(battle)~=encounter or not seq or seq<=high or seq>2147483647
        or kinds~=table.concat(c.kinds) or #life~=#c.ids or #defense~=#c.ids then return false end
    local t=replacement(c,c.targets,targets,false)
    local h=replacement(c,c.heroes,heroes,true)
    local one=replacement(c,c.single,single,false)
    if not t or not h or not one then return false,"waiting for matching target groups" end
    local different=targets~=c.targets or heroes~=c.heroes or single~=c.single
    if c.opening and different~=targetOnly then return false end
    local retarget=targetOnly or c.cue and c.cue:sub(2,2)=="s" and different
    if crossSeat and not retarget then return false,"waiting for combat controls" end
    if retarget and (#(group or solo).hits>0 or c.source.object.CurrentActionEffectNumber~=0) then return false end
    for i,id in ipairs(c.ids) do
        local value,goal=changes[id],life:sub(i,i)
        if (goal=="x")~=(c.kinds[i]=="x") or goal=="a" and value.hp==0
            or goal=="d" and value.hp~=0 then return false end
    end
    high=seq
    if life~=table.concat(c.life) or life:find("q") or c.events~=events or #history~=c.eventCount then
        return false,"waiting for natural KO agreement"
    end
    if c.source then
        if targets~=c.targets then redirect(frame,c.source.stats.TargetedCharacters,t) end
        if heroes~=c.heroes then redirect(frame,c.source.object.AcquiredHeroTargets,h) end
        if single~=c.single then c.source.object.TargetedCharacter=frame.actors[c.ids[one[1]]].object end
        -- Recapture the new target's real assignment before accepting stats or input.
        if retarget then releaseCue() return true end
    end
    for i,id in ipairs(c.ids) do
        local row,value=frame.actors[id],changes[id]
        if c.life[i]=="a" then
            local stats=row.stats
            -- Positive to positive only. Avoid HP callbacks, passive procs and
            -- any synthetic death, revive or damage events on the guest.
            if math.abs(row.hp-value.hp)>0.00001 then stats.CurrentHP=value.hp end
            if math.abs(row.ap-value.ap)>0.00001 then stats.CurrentAP=value.ap end
            if math.abs(row.initiative-value.initiative)>0.001 then stats.CurrentInitiative=value.initiative end
            if c.source and defense:sub(i,i)~=c.defense[i] then
                local bits=tonumber(defense:sub(i,i))
                stats.HasReceivedHitDuringCurrentSkill=bits%2==1
                stats.HasParriedAllHitsDuringCurrentSkill=bits>=2
            end
        end
    end
    return true
end

return Battle

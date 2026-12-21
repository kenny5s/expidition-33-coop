-- Both copies run the encounter. Only the host's game decides its results.
-- No UObject, function name or property name comes from a packet.
local Battle = {}
local encounter,inside,high = 0,false,0
local history,byActor,known = {},{},{}
local damage,targetsByAddress,finalTurn={},{},0
local listening,failed=false,false
local rolls,stream,criticalHooks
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

local function resume(ticket)
    if not ticket or ticket~=slow then return end
    local player=ticket.player
    if valid(player) and math.abs(player:GetPlayRate()-ticket.rate)<0.0001 then
        player:SetPlayRate(1)
    end
    slow=nil
end

local function releaseCue()
    resume(slow)
    restoreAssignments()
    group,solo=nil,nil
    Battle.hint=nil
end

function Battle.waiting()
    local run=group or solo
    return run and run.windup and run.windup.phase=="w"
end

function Battle.release()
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

local function headStart(actor,delay,tick)
    if delay<16 or delay>120 then return end
    slowOpening(actor,math.floor(delay*8/7+0.5),tick,0.125,4)
end

local function coopConfig(controller)
    local pad=controller()
    if valid(pad) and pad:GetClass():GetFName():ToString()=="CoopController_C"
        and valid(pad.ModActor) and valid(pad.ModActor.CoopConfig) then return pad.ModActor.CoopConfig end
end

local function assignRoster(settings,controller)
    local config=coopConfig(controller)
    if not config then return false end
    if roster and (not valid(roster.config) or roster.config:GetAddress()~=config:GetAddress()
        or roster.slots~=settings.slots) then Battle.release() end
    if roster then
        if group and group.config then return true end
        for i,key in ipairs(assignments) do
            if config[key]~=roster.applied[i] then return false end
        end
        return true
    end
    local r={config=config,slots=settings.slots,before={},applied={}}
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

local function label(settings,seat)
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
-- Unreal can still query it. Never change the rate between hits.
local function windup(run,actor,delay,tick,frame,signal)
    local c=frame.combat
    local w=run.windup
    local early=actor.CurrentActionEffectNumber==0 and #run.hits==0
    if not w and signal and not run.started and tick-run.first<=2 and early then
        local ok,ticket=pcall(slowOpening,actor,700,tick,0.01,14)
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
                if not pcall(headStart,actor,delay,tick) then resume(slow) end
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
    Battle.hint=hero.."  /  "..label(settings,seat)..(enemy and " defends" or " attacks")
    c.cue=":"..kind..seat..":"..(#solo.hits==0 and "-" or table.concat(solo.hits,","))
    c.header=c.header..c.cue
    local localSeat=(seat<=settings.hosts)==settings.host
    timing(solo,actor,localSeat and 0 or settings.lead,tick,frame,settings)
end

function Battle.controls(frame,settings,controller,tick,instance)
    local c=frame and frame.combat
    if not settings or not c then Battle.release() return end
    if settings.slots and not assignRoster(settings,controller) then
        Battle.release()
        Battle.hint="Waiting for co-op assignments"
        return false
    end
    local actor=c and c.source and c.source.object
    local skill=actor and frame.skill
    if not actor or not valid(skill) then
        releaseCue()
        if c.active and c.active.index>=0 and frame.action:sub(1,7)=="choose:" and not truth(c.active.object["Enemy?"]) then
            local ok,seat,hero=pcall(assigned,c.active,controller,instance,settings.total)
            if ok and seat then
                Battle.hint=hero.."  /  "..label(settings,seat).." chooses"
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
    if settings.seat==0 then Battle.hint="GROUP ATTACK  /  Defend individually" return end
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
    stream.pending[address]={draw=draw,result=draw<=goal,word=word}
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
    return expected.word
end

local function guard(fn)
    return function(...)
        if not inside or failed or not stream or not stream.enabled then return end
        local ok,word=pcall(fn,...)
        if ok then return word end
        failed=true
        print("[NativeCoop] critical roll check failed. Reload a shared checkpoint.\n")
    end
end

function Battle.armRolls(frame,seed)
    if stream then stream.enabled=false end
    if not seed or not inside or not frame or not frame.combat then return true end
    if not criticalHooks then
        local ok,bound=pcall(function()
            rolls=require("rolls")
            return require("combat_trace").bindCritical(guard(replaceRoll),guard(checkRoll))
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
        stream.map=frame.map
        stream.action=frame.rollAction
    end
    if seed~=stream.seed or frame.map~=stream.map then failed=true return false end
    stream.enabled=true
    return true
end

local function observeDamage(context)
    if inside and not failed and not pcall(recordDamage,context) then failed=true end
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

function Battle.leave()
    Battle.release()
    if inside then
        if stream then
            if next(stream.pending) then failed=true end
            print("[NativeCoop] verified "..stream.verified.." of "..stream.total.." shared critical rolls\n")
            stream=nil
        end
        -- Persist evidence even if the companion missed the final battle tick.
        Battle.outcome="!"..encounter..":"..finalTurn..":"..(#damage==0 and "-" or table.concat(damage))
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
    local c={ids={},byAddress={},kinds={},life={},defense={},guest=guest,active=owner and frame.actors[owner]}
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
    if not inside or not c.guest or failed or c.damageCount~=#damage then return false end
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

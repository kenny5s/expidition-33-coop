-- A single ordered stream per private campaign. Only local adapters create
-- continuations. A peer supplies evidence, never an object path or function.
local Tx={}
local run
local bound={}
local function valid(o) return o and o:IsValid() end
local function name(o) return o:GetFName():ToString() end
local function log(s) print("[NativeCoop] transition "..s.."\n") end

local function stop(r,why)
    if r.failed then return end
    log("stopped "..tostring(why))
    r.failed=true
    local q=r.queue[1] or {serial=r.serial+1,key="fault.bridge"}
    q.phase,q.apply,q.finish="x",nil,nil
    r.queue={q}
end

local function paused(v)
    local p=valid(v.world) and v.statics:IsGamePaused(v.world)
    return p==true or p==1
end

-- Teardown is distinct from admission. Disconnecting leaves the private
-- game to its own rules. Never clear a pause that was already present.
local function release(v)
    if not v or not v.held then return end
    if paused(v) then
        v.statics:SetGamePaused(v.world,false)
        assert(not paused(v),"cannot release campaign pause")
    end
    v.held=false
end

-- Only hide a queued skill during the synchronous call to the empty
-- TryProcessForcedSkill branch. Never replace a new game-owned queue.
local function restoreSkill(p)
    if p and p.hidden and valid(p.stats) then
        if not valid(p.stats.ForcedSkillOnNextTurn) and valid(p.skill) then
            p.stats.ForcedSkillOnNextTurn=p.skill
        end
        assert(valid(p.skill) and valid(p.stats.ForcedSkillOnNextTurn) and
            p.skill:GetAddress()==p.stats.ForcedSkillOnNextTurn:GetAddress(),"forced queue not restored")
        p.hidden=false
    end
end

local function clearForced(r)
    local ok,err=pcall(restoreSkill,r.forced)
    release(r.forced)
    r.forced=nil
    if not ok then stop(r,err) end
end

local function clearCombat(r)
    local g=r.grade
    if g then
        release(g)
        if g.blocked and valid(g.timeline) and not g.ended and not g.applied then
            g.timeline.CanGetInput=true
        end
    end
    if r.attack then r.attack.graded=nil end
    r.grade,r.attack,r.choice,r.pick,r.admitted=nil,nil,nil,nil,nil
end

function Tx.reset()
    if run then release(run.victory) release(run.turn) release(run.freeze) clearCombat(run) clearForced(run) end
    run=nil
end
function Tx.leave()
    local r=run
    if not r then return end
    if r.grade and r.grade.held or r.pick or r.forced or r.early then stop(r,"travel during combat decision") end
    r.early=nil
    clearForced(r)
    clearCombat(r)
    if r.victory and r.victory.held then
        stop(r,"travel during victory hold")
        release(r.victory)
    end
    release(r.freeze)
    r.freeze=nil
    if r.turn and r.turn.held then
        stop(r,"travel before turn approval")
        release(r.turn)
    end
    r.turn=nil
    r.victory,r.pc,r.manager=nil,nil,nil
    r.prompts,r.inspected,r.passing,r.exploring=nil,nil,nil,nil
    r.portal,r.portalCheck,r.crossing=nil,nil,nil
    for _,q in ipairs(r.queue) do
        if q.apply or q.finish then stop(r,"world replaced before release") break end
    end
    -- Retain only value evidence and the high water mark across travel.
    r.map,r.world,r.zones,r.inside=nil,nil,{},nil
end

function Tx.holding()
    return run and run.victory and run.victory.held or false
end

-- Stopping pad relay alone leaves a physical controller usable locally.
-- A terminal campaign conflict also holds local game time and input until
-- disconnect. A transient cue mismatch or network stall never calls this.
function Tx.freeze()
    local r=run
    if not r then return end
    stop(r,"campaign conflict")
    if not valid(r.pc) or Tx.holding() then return end
    local w=r.pc:GetWorld()
    if not valid(w) or w:GetAddress()~=r.world then return end
    local v=r.freeze or {world=w,statics=require("UEHelpers").GetGameplayStatics()}
    if paused(v) then return end
    v.statics:SetGamePaused(w,true)
    v.held=paused(v)
    r.freeze=v
end

function Tx.failed() return run and run.failed end

function Tx.turnHeld()
    return run and run.turn and run.turn.held or false
end

function Tx.gradeHeld()
    return run and run.grade and run.grade.held or false
end

function Tx.forcedHeld()
    return run and run.forced and run.forced.held or false
end

local trackCombat

-- A local pad can advance an early choice even when the relay is neutral.
-- Hold only a new P1 decision until Entry has seen its first fresh grant.
-- Never pause an attack, reaction, enemy turn or already admitted choice
-- just because an in-flight grant expires.
local function turn(r,frame,waiting,tick)
    local c=frame.combat
    local choosing=c and c.cue==":t1:-" and frame.action:sub(1,7)=="choose:" and frame.round>0
    trackCombat(r,frame,choosing,waiting,tick)
    if r.forced then return end
    local prior=r.turn
    local same=choosing and prior and prior.encounter==c.encounter and prior.round==frame.round
        and prior.action==frame.action
    if prior and prior.held then
        assert(same and tick-prior.first<=600 and paused(prior),"turn changed before agreement")
        if not waiting and not Tx.pending() then
            release(prior)
            log("admitted turn "..frame.round)
        end
        return
    end
    if not choosing or same then return end
    local v={encounter=c.encounter,round=frame.round,action=frame.action,first=tick}
    r.turn=v
    if not waiting and not Tx.pending() then return end
    v.world,v.statics=r.pc:GetWorld(),require("UEHelpers").GetGameplayStatics()
    assert(valid(v.world) and v.world:GetAddress()==r.world and not paused(v),"turn world unavailable")
    v.statics:SetGamePaused(v.world,true)
    v.held=paused(v)
    assert(v.held,"turn pause rejected")
    log("holding turn "..frame.round)
end

function Tx.turn(frame,waiting,tick)
    local r=run
    if not r or not r.world or r.failed or not frame then return end
    local ok,err=pcall(turn,r,frame,waiting,tick)
    if not ok then stop(r,err) end
end

-- Keep the accepted result visible during the victory camera. Without
-- this, coalescing the single committed frame makes the guest wait for
-- the host's results panel before it can even start its own camera.
function Tx.reportingVictory()
    local v=run and run.victory
    return v and (v.held or v.admitted and not v.rolled) or false
end

function Tx.pending() return run and run.queue[1]~=nil end

function Tx.accepts(serial)
    return run and not run.failed and not Tx.pending() and serial==run.serial+1
end

function Tx.request(kind,detail,apply,finish)
    local r=assert(run)
    if r.failed then return end
    local key=kind.."."..assert(r.map).."."..detail
    if #r.queue>=32 or #key>384 or not key:match("^[%w_.@%-]+$") or r.serial>=2147483646 then
        stop(r,"invalid or overflowing event queue")
        return
    end
    r.serial=r.serial+1
    table.insert(r.queue,{serial=r.serial,key=key,phase="p",apply=apply,finish=finish})
    log("queued "..r.serial.." "..key)
end

-- This hook runs after a pure predicate but BEFORE its parent branches,
-- writes trigger state, creates a save or dispatches the action wrapper.
-- A second overlap while waiting is the same intent. Re-enter the original
-- parent once on commit and let the game re-evaluate all its prerequisites.
local function overlap(r,ctx,result)
    local zone=ctx:get()
    if not valid(zone) or not valid(zone:GetWorld()) or zone:GetWorld():GetAddress()~=r.world then return end
    local address=zone:GetAddress()
    local eligible=result:get()
    if eligible~=true and eligible~=1 then return end
    if r.inside==address and not r.passed then r.passed=true return end
    result:set(false)
    assert(result:get()==false or result:get()==0,"cannot hold overlap predicate")
    if r.zones[address] or r.failed then return end
    local key=name(zone:GetClass()).."."..name(zone)
    r.zones[address]=true
    Tx.request("zone",key,function()
        assert(valid(zone) and zone:GetAddress()==address and zone:GetWorld():GetAddress()==r.world and
            name(zone:GetClass()).."."..name(zone)==key,"trigger changed")
        r.inside,r.passed=address,false
        local ok=pcall(function() zone:TryExecuteGameActionOnOverlap() end)
        r.inside,r.zones[address]=nil,nil
        assert(ok and r.passed,"trigger no longer eligible")
    end)
end

-- Two parents query the same pure predicate. Hold the output on the
-- first pass, then use the parent's own post-hook to identify the caller.
-- Prompt registration gets a local second pass, never a network round trip.
local function near(r,z)
    return valid(z) and valid(r.pc) and valid(r.pc.Pawn) and
        z:IsOverlappingActor(r.pc.Pawn) and r.pc:GetWorld():GetAddress()==r.world
end

local function interact(r,ctx,out)
    if not r.hasParents then return end
    local zone=ctx:get()
    if not valid(zone) or not valid(zone:GetWorld()) or zone:GetWorld():GetAddress()~=r.world then return end
    local addr=zone:GetAddress()
    r.inspected[addr]=nil
    if out:get()~=true and out:get()~=1 then return end
    local p=r.passing
    if p and p.addr==addr and not p.used and not r.failed then
        p.used=true
        return
    end
    out:set(false)
    assert(out:get()==false or out:get()==0,"cannot hold interaction")
    if not r.failed then r.inspected[addr]=true end
end

local function register(r,ctx)
    local zone=ctx:get()
    local addr=zone:GetAddress()
    if not r.inspected[addr] then return end
    r.inspected[addr]=nil
    if r.prompts[addr] and r.prompts[addr].proposed then return end
    r.prompts[addr]={zone=zone,addr=addr,key=name(zone:GetClass()).."."..name(zone),register=true}
end

local function pass(r,p,mode)
    local z=p.zone
    assert(not r.passing and near(r,z) and z:GetAddress()==p.addr and
        name(z:GetClass()).."."..name(z)==p.key,"changed interaction")
    local ticket={addr=p.addr}
    r.passing=ticket
    local ok=pcall(function()
        if mode=="register" then z:TryRegisterInteract()
        elseif mode=="request" then z:OnInteractionRequested(r.pc.Pawn,false)
        else z:ExecuteGameActionOnInteract() end
    end)
    r.passing=nil
    assert(ok and (mode=="register" or ticket.used),"interaction no longer eligible")
    return ticket.used
end

local function propose(r,p)
    if p.proposed then return end
    p.proposed=true
    Tx.request("interact",p.key,function()
        assert(r.exploring and r.prompts[p.addr]==p and not r.pc:IsInBattle() and
            not r.pc:IsInBattleBeginTransition(),"left interaction context")
        r.prompts[p.addr]=nil
        -- A real button press already ran the outer audio/unregister path.
        -- Only the inner action must be resumed on that computer.
        pass(r,p,p.pressed and "execute" or "request")
    end)
end

local function executed(r,ctx)
    local addr=ctx:get():GetAddress()
    if not r.inspected[addr] then return end
    r.inspected[addr]=nil
    local p=r.prompts[addr]
    assert(p and not p.register and near(r,p.zone),"interaction without a registered local prompt")
    p.pressed=true
    if not r.guest then propose(r,p) end
end

function Tx.canPrepare(guest,idle,count,serial,load,nextSerial,nextLoad,stamp,tick)
    return guest and idle and count==1 and nextSerial==serial+1 and nextLoad==load and Tx.current(stamp,tick,stamp)
end

function Tx.exitOffered(offer,tick)
    local r=run
    return offer and r and not r.failed and Tx.canPrepare(r.guest,not r.queue[1],1,r.serial,
        tonumber(r.map:match("@(%d+)$")),offer.serial,offer.load,offer.tick,tick)
end

local function prompts(r,offer,tick)
    local candidate,count=nil,0
    for addr,p in pairs(r.prompts) do
        if not near(r,p.zone) then
            assert(not p.proposed,"left interaction radius")
            r.prompts[addr]=nil
        else
            if p.register then
                p.register=false
                if not pass(r,p,"register") then r.prompts[addr]=nil end
            end
            if r.prompts[addr]==p then count,candidate=count+1,p end
        end
    end
    if offer and Tx.canPrepare(r.guest,not r.queue[1],count,r.serial,tonumber(r.map:match("@(%d+)$")),
            offer.serial,offer.load,offer.tick,tick) then
        propose(r,candidate)
    end
end

-- BP_jRPG_MapTeleportPoint.ProcessChangeMap. Suppressing the true branch
-- alone runs GameActionOnConditionFailed. Suppress the fallback as well
-- and bind the decision only after both results are available locally.
local function portalActor(r,context)
    local actor=context:get()
    if valid(actor) and name(actor:GetClass())=="BP_jRPG_MapTeleportPoint_C" and
        valid(actor:GetWorld()) and actor:GetWorld():GetAddress()==r.world then return actor end
end

local function portalKey(actor,allowed,fallback)
    local level=actor.LevelDestination
    assert(valid(level.DataTable) and level.RowName:ToString()~="None","invalid portal destination")
    local function label(obj) return valid(obj) and name(obj) or "None" end
    local wrapper=actor.GameActionOnConditionFailed
    local parts={name(actor),name(level.DataTable),level.RowName:ToString(),
        actor.DestinationSpawnPointTag.TagName:ToString(),actor.ReturnSpawnPointTag.TagName:ToString(),
        label(actor.ConditionToEnterLevel.ConditionChecker),label(wrapper.GameActionReference),
        label(wrapper.GameActionInline),allowed and "yes" or "no",fallback and "yes" or "no"}
    -- Gameplay tags can contain dots. Preserve field boundaries.
    for i,value in ipairs(parts) do parts[i]=tostring(#value).."_"..value end
    return table.concat(parts,".")
end

local function condition(r,_,_,context,out)
    if not r.portalHooks then return end
    local actor=portalActor(r,context)
    if not actor then return end
    local allowed=out:get()==true or out:get()==1
    local p=r.crossing
    local pass=p and not r.failed and not p.checked and p.addr==actor:GetAddress() and p.allowed==allowed
    if not pass then
        out:set(false)
        assert(out:get()==false or out:get()==0,"cannot hold teleport condition")
    end
    if pass then p.checked=true end
    if not pass or not allowed then
        r.portalCheck={addr=actor:GetAddress(),allowed=allowed,pass=pass}
    end
    if p and not pass then stop(r,"portal condition changed") end
end

local function fallback(r,_,_,context,out)
    local check=r.portalCheck
    if not check then return end
    local actor=portalActor(r,context)
    if not actor or actor:GetAddress()~=check.addr then return end
    r.portalCheck=nil
    local exists=out:get()==true or out:get()==1
    local p=r.crossing
    if check.pass and p and not r.failed and p.fallback==exists then
        p.rejected=true
        return
    end
    out:set(false)
    assert(out:get()==false or out:get()==0,"cannot hold portal fallback")
    if r.failed then return end
    assert(not p,"portal failure action changed")
    local key=portalKey(actor,check.allowed,exists)
    if r.portal then
        assert(r.portal.key==key and r.portal.addr==check.addr,"overlapping portals")
        return
    end
    local intent={key=key,addr=check.addr,allowed=check.allowed,fallback=exists,map=r.map,world=r.world,
        dest=actor.LevelDestination.RowName:ToString(),tag=actor.DestinationSpawnPointTag.TagName:ToString()}
    r.portal=intent
    Tx.request("portal",key,function()
        assert(r.portal==intent and intent.world==r.world and intent.map==r.map and near(r,actor)
            and actor:GetAddress()==intent.addr and actor:GetWorld():GetAddress()==r.world
            and portalKey(actor,intent.allowed,intent.fallback)==key,"stale portal")
        r.crossing=intent
        local ok=pcall(function() actor:ProcessChangeMap() end)
        r.crossing=nil
        assert(ok and intent.checked and (intent.allowed and intent.traveled or
            not intent.allowed and intent.rejected),"portal dispatch incomplete")
        if not intent.allowed then r.portal=nil end
    end)
end

local function travel(r,_,destination,spawn)
    local dest,tag=destination:get():ToString(),spawn:get().TagName:ToString()
    local p=r.crossing
    if p and p.allowed then
        assert(p.checked and not p.traveled and dest==p.dest and tag==p.tag,"unexpected portal travel")
        p.traveled=true
    end
    Tx.request("travel",dest.."."..tag)
end
local function cinema(_,_,params)
    local id=params:get().Cinematic_LevelSequence_ID_91_4BF2F07945DDA6A45F872BB126F199C0:ToString()
    assert(id~="None","unnamed cinematic")
    Tx.request("cinema",id)
end
local actions={LoadLevel=true,GoToCamp=true,TriggerBattle=true,TriggerEnemyBattle=true,
    Cinematic=true,CinematicWithLightingScenario=true,TeleportCharacterToSpawnPoint=true,
    LevelSequenceExecutor=true,ForceNPCDialogue=true}
local function action(_,_,instance)
    local obj=instance:get()
    if not valid(obj) then return end
    local kind=name(obj:GetClass()):match("^BP_GameActionInstance_(.+)_C$")
    if actions[kind] then Tx.request("action",kind) end
end
local library="/Game/jRPGTemplate/Blueprints/Basics/FL_jRPG_CustomFunctionLibrary"
local manager="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_BattleManager"
local trigger="/Game/LevelTools/MovementZone/BP_GameActionTriggerZone"

-- On build 23765773 the ordinary victory branch calls PreStopBattleSystems
-- before two latent camera delays. Pause game time here, after native death
-- effects. This cannot interrupt the synchronous no-camera branch.
local function scoped(r,ctx)
    local mgr=ctx:get()
    if r.battle and valid(mgr) and mgr:GetAddress()==r.manager then return mgr end
end

local function victory(r,ctx)
    local mgr=scoped(r,ctx)
    if not mgr or mgr:GetBattleEndState()~=1 or r.victory then return end
    assert(#mgr.PendingResurrects==0,"victory during revival")
    local world=r.pc:GetWorld()
    local v={world=world,statics=require("UEHelpers").GetGameplayStatics(),encounter=r.battle}
    assert(valid(world) and world:GetAddress()==r.world and not paused(v),"victory world unavailable")
    r.victory=v
    v.statics:SetGamePaused(world,true)
    v.held=paused(v)
    assert(v.held,"victory pause rejected")
    log("holding victory "..r.battle)
end

local function reward(r,ctx)
    if not scoped(r,ctx) then return end
    local v=r.victory
    assert(v and v.admitted and not v.rolled,"rewards outside victory agreement")
    v.rolled=true
    Tx.request("rewards",tostring(v.encounter))
end

function Tx.canRelease(result,pending,same,held,rolled)
    return result==1 and pending==0 and same and held and not rolled
end

local function checkVictory(r,v)
    assert(valid(r.pc),"lost victory controller")
    local mgr=r.pc.AC_jRPG_BattleManager
    local same=valid(mgr) and mgr:GetAddress()==r.manager and r.battle==v.encounter
        and r.pc:GetWorld():GetAddress()==r.world
    assert(same and Tx.canRelease(mgr:GetBattleEndState(),#mgr.PendingResurrects,same,
        v.held and paused(v),v.rolled),"victory conditions changed")
end

local function prepareVictory(r,frame)
    local v=r.victory
    if v and v.admitted then
        assert(v.proof==frame.outcome,"victory changed after release")
        return
    end
    checkVictory(r,v)
    local battle,turn=frame.outcome:match("^!(%d+):(%d+):[0-9A-F%-]+:1$")
    assert(tonumber(battle)==v.encounter,"wrong victory encounter")
    if v.proof then
        assert(frame.outcome==v.proof,"victory evidence changed")
        return
    end
    v.proof=frame.outcome
    Tx.request("verdict",battle.."."..turn..".1",function()
        assert(run==r and r.victory==v and r.screen=="verdict.1","lost victory screen")
        checkVictory(r,v)
        v.admitted=true
        release(v)
        log("released victory "..battle)
    end)
end

local targeting="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_TargetingManager"
local timeline="/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline"
local function yes(v) return v==true or v==1 end

-- The player-turn Blueprint checks auto attack before inspecting the queue.
-- Both branches bypass ConfirmTarget. A neutral team falls through to the
-- empty queue, whose output can defer StartPlayerTurnChoice as well.
local statsClass="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_CharacterBattleStats"
local targetsClass="/Game/Gameplay/Battle/Targeting/FL_TargetingHelpers"
local function sameObject(x,y)
    return valid(x) and valid(y) and x:GetAddress()==y:GetAddress()
end

local function hideSkill(p)
    local s=p.stats
    if valid(s.ForcedSkillOnNextTurn) then
        assert(sameObject(p.skill,s.ForcedSkillOnNextTurn),"changed queue during hold")
        p.hidden=true
        s.ForcedSkillOnNextTurn=nil
        assert(not valid(s.ForcedSkillOnNextTurn),"cannot defer forced skill")
    end
end

local function checkAuto(r,ctx,out)
    if r.readingAuto or not valid(r.pc) or not r.pc:IsInBattle() then return end
    local m=r.pc.AC_jRPG_BattleManager
    local a=valid(m) and m.CurrentCharacter
    local s=ctx:get()
    if not valid(a) or yes(a["Enemy?"]) or not sameObject(a.AC_jRPG_CharacterStats,s)
        or r.pc:GetWorld():GetAddress()~=r.world then return end
    -- UE4SS omits ReturnValue on this Blueprint. Read the same pure
    -- reference-counter predicate once, guarding its nested post hook.
    -- Named output parameters (Team, PreventPlayerChoice) stay writable.
    local raw
    if out then raw=out:get()
    else
        r.readingAuto=true
        local ok,value=pcall(function() return s:HasForcedAutoAttack() end)
        r.readingAuto=nil
        assert(ok,"cannot inspect forced auto predicate")
        raw=value
    end
    assert(yes(raw) or raw==false or raw==0,"invalid forced auto predicate")
    local auto=yes(raw)
    local skill=s.ForcedSkillOnNextTurn
    local p=r.forced
    if not p and not auto and not valid(skill) then return end
    if p and p.resuming and not p.used and not r.failed and sameObject(p.stats,s) and p.auto==auto then
        p.used=true
        return
    end
    local first=not p
    if first then
        p={stats=s,actor=a,manager=m,round=m.TurnCount,auto=auto,skill=valid(skill) and skill or nil}
        r.forced=p
    end
    if out and (not first or r.failed or not r.forcedHooks) then out:set(false) end
    assert(sameObject(p.stats,s),"overlapping forced players")
    hideSkill(p)
    assert(first and r.forcedHooks and not r.failed,"duplicate or unsupported forced turn")
    p.awaitTeam=auto
end

local function getTeam(r,ctx,out)
    local p=r.forced
    if not p or not p.auto or not sameObject(p.stats,ctx:get()) then return end
    if p.resuming and p.used and not p.teamPassed then
        if not r.failed and out:get()==p.team then p.teamPassed=true return end
        out:set(0)
        hideSkill(p)
        error("changed forced team")
    end
    if not p.awaitTeam then return end
    p.awaitTeam=false
    p.team=out:get()
    out:set(0)
    assert(out:get()==0 and (p.team==1 or p.team==2),"unsupported forced team")
end

local function checkedQueue(r,ctx,out)
    local p=r.forced
    if not p or not sameObject(p.stats,ctx:get()) then return end
    if p.resuming and p.used and not p.auto and not p.consumed and not r.failed then
        p.consumed=true
        assert(not valid(p.stats.ForcedSkillOnNextTurn) and yes(out:get())~=p.allow,
            "forced skill result changed")
        return
    end
    local empty=not yes(out:get())
    out:set(true)
    restoreSkill(p)
    assert(not p.deferred and empty and yes(out:get()) and not p.awaitTeam,"cannot defer forced choice")
    p.deferred=true
end

local function playerTurn(r,ctx)
    local p=r.forced
    if not p or not sameObject(p.manager,ctx:get()) then return end
    restoreSkill(p)
    if p.resuming then
        assert(not p.returned and p.used and (p.auto and p.targeted or not p.auto and p.consumed),
            "forced action missing native evidence")
        p.returned=true
        return
    end
    assert(p.deferred and not p.world,"forced turn did not stop")
    p.world,p.statics=r.pc:GetWorld(),require("UEHelpers").GetGameplayStatics()
    assert(not paused(p),"forced turn already paused")
    p.statics:SetGamePaused(p.world,true)
    p.held=paused(p)
    assert(p.held,"forced turn pause rejected")
end

-- Array_Random consumes a draw as usual. Its caller-local out array has
-- identical entries, so the native random index cannot affect the target.
-- No array or parameter wrapper survives this callback.
local function pool(r,context,out,team)
    local p=r.forced
    if not p or not p.resuming or not p.teamPassed or p.targeted or
        not sameObject(context:get(),p.manager) then return end
    assert(p.team==team,"wrong forced pool")
    local array=out:get()
    local seen,chosen={},nil
    assert(#array==p.count and #array>0,"changed forced pool size")
    array:ForEach(function(_,param)
        local obj=param:get()
        local n=assert(p.pool[obj:GetAddress()],"unexpected forced candidate")
        assert(valid(obj) and not seen[n],"invalid forced candidate")
        seen[n]=true
        if n==p.target then chosen=obj end
    end)
    assert(valid(chosen),"missing forced candidate")
    array:ForEach(function(_,param)
        param:set(chosen)
        assert(sameObject(param:get(),chosen),"cannot bind forced target")
    end)
    p.targeted=true
end
local function heroes(r,_,context,out) pool(r,context,out,1) end
local function enemies(r,_,context,out) pool(r,context,out,2) end

function Tx.forcedRank(word,count)
    return 1+word%count
end

local function forcedKey(r,p,f,seed)
    local m,c=p.manager,f.combat
    assert(c and c.encounter==r.battle and f.round==p.round and f.round>0 and
        valid(m) and m:GetAddress()==r.manager and sameObject(m,r.pc.AC_jRPG_BattleManager)
        and sameObject(p.actor,m.CurrentCharacter) and sameObject(p.actor,c.active.object)
        and sameObject(p.stats,p.actor.AC_jRPG_CharacterStats) and m.TurnCount==p.round
        and not valid(p.actor.CurrentBattleSkill) and not yes(m.CurrentTurn_CanChooseAction)
        and r.pc:GetWorld():GetAddress()==r.world and r.pc:IsInBattle() and p.held and paused(p)
        and not table.concat(c.life):find("q"),"changed forced actor, turn or world")
    local slot=assert(c.byAddress[p.actor:GetAddress()])
    assert(c.kinds[slot]=="p" and c.life[slot]=="a","inactive forced actor")
    local q=p.stats.ForcedSkillOnNextTurn
    assert(sameObject(p.skill,q) or p.skill==nil and not valid(q),"changed forced queue")
    -- The same slot number can refer to a new summon, or to a new
    -- instance with the same class and name. Addresses stay local.
    local roster={}
    for i,id in ipairs(c.ids) do
        local obj=f.actors[id].object
        assert(valid(obj) and c.byAddress[obj:GetAddress()]==i,"changed forced slot")
        roster[i]=table.concat({id,c.kinds[i],c.life[i],obj:GetAddress()},":")
    end
    local identity=table.concat(roster,"|")
    assert(not p.identity or p.identity==identity,"changed forced roster")
    p.identity=identity
    local ids={r.battle,p.round,slot}
    if p.auto then
        local kind=p.team==1 and "p" or "e"
        local eligible={}
        p.pool={}
        for i,id in ipairs(c.ids) do
            if c.kinds[i]==kind and c.life[i]=="a" then
                local obj=f.actors[id].object
                p.pool[obj:GetAddress()]=i
                eligible[#eligible+1]=i
            end
        end
        p.count=#eligible
        assert(p.count>0 and seed,"missing forced candidates or host seed")
        local event="auto|"..r.map.."|"..table.concat(ids,".").."|"..kind
        p.target=eligible[Tx.forcedRank(require("rolls").word(seed,event,0),p.count)]
        ids[4],ids[5]=kind,p.target
    else
        local label=name(q:GetClass())
        assert(label~="None" and #label<=160 and label:match("^[%w_%-]+$"),"invalid forced skill")
        local targets=q:GetForcedSkillPreviousTargets()
        local allow=q:DoesForcedSkillAllowPlayerChoice()
        assert((yes(allow) or allow==false or allow==0) and #targets<=32,"invalid queued action")
        p.allow=yes(allow)
        ids[4],ids[5],ids[6]="skill",label,p.allow and 1 or 0
        local function append(i,obj)
            assert(valid(obj),"invalid forced target")
            local n=assert(c.byAddress[obj:GetAddress()],"unknown forced target")
            assert(c.kinds[n]~="x" and i==#ids-5,"invalid forced target")
            ids[#ids+1]=n
        end
        -- UE4SS can copy Blueprint array return values into a Lua
        -- sequence. Reflected array properties use parameter wrappers.
        if type(targets)=="table" and targets.ForEach==nil then
            for i in pairs(targets) do
                assert(type(i)=="number" and i%1==0 and i>=1 and i<=#targets,"invalid forced target index")
            end
            for i=1,#targets do append(i,targets[i]) end
        else targets:ForEach(function(i,v) append(i,v:get()) end) end
        assert(#ids==6+#targets,"incomplete forced targets")
    end
    return table.concat(ids,".")
end

local function prepareForced(r,settings,tick)
    local p=r.forced
    local seed=settings and settings.seed
    p.first=p.first or tick
    assert(tick-p.first<=600 and p.held and paused(p),"lost forced turn hold")
    p.ready=nil
    if not seed or not p.frame or tick~=r.tick then return end
    p.ready=tick
    local key=forcedKey(r,p,p.frame,seed)
    if p.key then
        assert(p.key==key and p.seed==seed,"changed forced decision")
        return
    end
    p.key,p.seed=key,seed
    Tx.request("forced",key,nil,function()
        assert(r.forced==p and p.ready==r.tick and r.forcedHooks,"stale forced frame or missing hooks")
        assert(forcedKey(r,p,p.frame,p.seed)==key,"changed forced decision at release")
        p.resuming=true
        local ok=pcall(function() p.manager:OnPlayerCharacterTurnStart() end)
        p.resuming=false
        restoreSkill(p)
        assert(ok and p.returned and not r.failed,"forced turn replay refused")
        clearForced(r)
    end)
end

-- ConfirmTarget checks ValidateTargetCandidates before RequestActionExecution.
-- Retain only positions in the ordered local roster. A peer cannot supply
-- a skill name, change the highlighted target or grant a failed predicate.
local function selection(r,t)
    local f=r.choice
    local m=r.pc.AC_jRPG_BattleManager
    assert(f and valid(m) and m:GetAddress()==r.manager and m.TurnCount==f.round and
        f.combat.encounter==r.battle and yes(m.CurrentTurn_CanChooseAction),"lost turn")
    local c=f.combat
    local a=c.active.object
    assert(valid(a) and not yes(a["Enemy?"]) and valid(m.CurrentCharacter) and
        a:GetAddress()==m.CurrentCharacter:GetAddress() and not valid(a.CurrentBattleSkill) and
        valid(t) and t:GetAddress()==m:GetTargetingManager():GetAddress() and
        yes(t["TargetingEnabled?"]) and not yes(t.IsPretargeting),"inactive targeting")
    local action=m.SelectedAction
    local skill=m.SelectedSecondaryAction:ToString()
    assert(type(action)=="number" and action%1==0 and action>=0 and action<=255 and
        skill~="None" and #skill<=160 and skill:match("^[%w_%-]+$"),"unknown selected action")
    local ids={r.battle,f.round,assert(c.byAddress[a:GetAddress()]),action,skill}
    local targets=t.TargetedCharacters
    assert(#targets>=1 and #targets<=32,"empty or oversized target list")
    targets:ForEach(function(i,v)
        local obj=v:get()
        assert(valid(obj) and yes(obj.CanBeTargeted) and i==#ids-4,"unavailable target")
        local n=assert(c.byAddress[obj:GetAddress()],"unknown target")
        assert(c.kinds[n]~="x" and c.life[n]~="q","unstable target")
        ids[#ids+1]=n
    end)
    assert(#ids==5+#targets,"incomplete selection")
    return table.concat(ids,".")
end

local function validate(r,ctx,_,out)
    if not r.battle or not valid(r.pc) or not r.pc:IsInBattle() then return end
    local t=ctx:get()
    if not valid(t) or t:GetWorld():GetAddress()~=r.world or not yes(out:get()) then return end
    local p=r.pick
    if p and p.resuming and not p.used and not r.failed then
        local ok,key=pcall(selection,r,t)
        if ok and key==p.key and t:GetAddress()==p.addr then p.used=true return end
    end
    out:set(false)
    assert(not yes(out:get()),"cannot hold confirmation")
    if r.failed or p or not r.choice or Tx.turnHeld() then return end
    if r.guest and not r.preparing or not r.guest and not r.admitted then return end
    if Tx.pending() then return end
    p={addr=t:GetAddress(),key=selection(r,t)}
    r.pick=p
    Tx.request("pick",p.key,nil,function()
        assert(r.pick==p and valid(t) and t:GetAddress()==p.addr and
            selection(r,t)==p.key,"changed skill or targets")
        p.resuming=true
        local ok=pcall(function() t:ConfirmTarget() end)
        p.resuming=false
        assert(ok and p.used,"native target confirmation refused")
        r.pick=nil
        r.choice=nil
    end)
end

local function preparePick(r,offer,tick)
    if not r.choice or not r.pickHook or r.pick or Tx.turnHeld() or not Tx.exitOffered(offer,tick) then return end
    local t=r.pc.AC_jRPG_BattleManager:GetTargetingManager()
    if not valid(t) or not yes(t["TargetingEnabled?"]) or yes(t.IsPretargeting) or
        #t.TargetedCharacters==0 then return end
    r.preparing=true
    local ok=pcall(function() t:ConfirmTarget() end)
    r.preparing=nil
    assert(ok and r.pick,"guest targeting refused")
end

-- Only one prompt may own a pause. The owner grades locally. Its peer
-- cannot consume a physical or relayed press on this timeline. Neither
-- machine synthesizes an outcome from elapsed time.
local function checkWindow(r,g)
    local a,t=r.attack,g.timeline
    local w=a and a.windup
    assert(r.grade==g and a==g.attack and w and w.phase=="a" and
        valid(t) and t:GetAddress()==g.addr and t.TrackIndex==g.track and
        valid(t.BattleCharacter) and t.BattleCharacter:GetAddress()==a.actor and
        t.BattleCharacter.CurrentBattleSkill:GetAddress()==a.skill and
        t.BattleCharacter.BattleManagerReference:GetAddress()==r.manager and
        r.pc.AC_jRPG_BattleManager.TurnCount==a.round and
        r.pc:GetWorld():GetAddress()==r.world,"changed QTE")
end

local function holdGrade(r,g)
    checkWindow(r,g)
    g.waiting=true
    g.world,g.statics=r.pc:GetWorld(),require("UEHelpers").GetGameplayStatics()
    assert(not paused(g),"QTE pause already owned")
    g.statics:SetGamePaused(g.world,true)
    g.held=paused(g)
    assert(g.held,"QTE pause rejected")
end

-- TickBattleSequenceTimeline checks this out parameter before Map_Find,
-- dispatch and Map_Remove. Pausing the world alone cannot stop a tick
-- already in flight. Never write the sequence player or advance its map.
function Tx.visibleTime(waiting,time,deadline)
    if waiting and time>=deadline then return deadline-0.001 end
    return time
end

local function nextAction(t,deadline)
    local action
    t.CurrentBattleSequenceTimeline:ForEach(function(k,v)
        if k:get()==deadline then
            action=v:get().ActionType_7_0B741BF041C3787D2F89AEB5282B2A8B
            return true
        end
    end)
    return action
end

-- QueueNextBattleSequenceKeyframe reads the selected map entry and
-- passes its action type, then LastBattleSequenceAction, to this pure
-- check. Some UE4SS builds cannot iterate the reflected timeline map.
-- Hold the observation only for this queue call on this exact window.
local function verifyNext(r,ctx,key,prior)
    local g=r.grade
    -- Follow Up queues anticipation at 50 ms. This may be before the
    -- first battle poll can attach its owner. Bind to the queued local
    -- key now, before TickCustomTimers has a prompt to advance.
    if not g and r.battle and key:get()==1 and prior:get()==0 then
        local t=ctx:get()
        local hero=t.BattleCharacter
        local m=r.pc.AC_jRPG_BattleManager
        if not valid(hero) or yes(hero["Enemy?"]) or not sameObject(hero,m.CurrentCharacter)
            or not sameObject(hero.BattleManagerReference,m) or not valid(hero.CurrentBattleSkill) then return end
        local w=r.attack and r.attack.windup
        if w and w.phase=="a" and r.attack.actor==hero:GetAddress() and
            r.attack.skill==hero.CurrentBattleSkill:GetAddress() and r.attack.round==m.TurnCount then return end
        assert(not r.early,"overlapping anticipation")
        r.early={addr=t:GetAddress(),track=t.TrackIndex,actor=hero:GetAddress(),
            skill=hero.CurrentBattleSkill:GetAddress(),round=m.TurnCount,first=r.tick,
            deadline=t.NextBattleSequenceActionTime}
        return
    end
    if not g or g.applied then return end
    local t=ctx:get()
    if not valid(t) or t:GetAddress()~=g.addr then return end
    g.candidate={deadline=t.NextBattleSequenceActionTime,action=key:get(),prior=prior:get(),track=t.TrackIndex}
    g.queued=nil
end

local function queued(r,ctx)
    local g=r.grade
    if not g or g.applied then return end
    local t=ctx:get()
    if not valid(t) or t:GetAddress()~=g.addr then return end
    local c=g.candidate
    g.queued,g.candidate=nil,nil
    if c and c.deadline==t.NextBattleSequenceActionTime and c.track==g.track and
        c.prior==t.LastBattleSequenceAction then
        g.queued=c
    end
end

local function timelineClock(r,ctx,out)
    local e=r.early
    if e then
        local t=ctx:get()
        if valid(t) and t:GetAddress()==e.addr then
            local a=r.attack
            local hero=t.BattleCharacter
            local m=r.pc.AC_jRPG_BattleManager
            local same=valid(hero) and hero:GetAddress()==e.actor and sameObject(m.CurrentCharacter,hero) and
                valid(hero.CurrentBattleSkill) and hero.CurrentBattleSkill:GetAddress()==e.skill and
                m:GetAddress()==r.manager and m.TurnCount==e.round and t.TrackIndex==e.track and
                t.NextBattleSequenceActionTime==e.deadline and r.pc:GetWorld():GetAddress()==r.world
            if same and not r.failed and a and a.actor==e.actor and a.skill==e.skill and a.round==e.round and
                a.windup and a.windup.phase=="a" then
                r.early=nil
            else
                if out:get()>=e.deadline then
                    out:set(Tx.visibleTime(true,out:get(),e.deadline))
                    assert(out:get()<e.deadline,"cannot hold anticipation")
                    if not e.held then log("holding anticipation until combat opening") e.held=true end
                end
                assert(same,"changed anticipation context")
                return
            end
        end
    end
    local g=r.grade
    if not g or g.applied then return end
    local t=ctx:get()
    if not valid(t) or t:GetAddress()~=g.addr then return end
    local time,deadline=out:get(),t.NextBattleSequenceActionTime
    assert(type(time)=="number" and type(deadline)=="number" and math.abs(time)<1000000 and
        math.abs(deadline)<1000000,"invalid sequence clock")
    if time<deadline then return end
    local waiting=g.waiting or r.failed
    local timer=false
    if not waiting then
        -- Leave the owner's real expiry callback and non-effect keys
        -- reachable. Never infer a miss from elapsed time.
        local ok,value=pcall(nextAction,t,deadline)
        local action=ok and value or nil
        local c=g.queued
        local verified=c and c.deadline==deadline and c.track==t.TrackIndex and c.prior==t.LastBattleSequenceAction
        local mismatch=verified and action~=nil and action~=c.action
        if verified and not mismatch then action=c.action end
        if not mismatch and (action==0 or action==2 and not g.started or action==3 and g.started) then return end
        -- Perfect Recovery can exhaust its sequenced keys at Pre. The
        -- stale deadline is still queried, but TickCustomTimers runs first
        -- on undilated time. Keep Map_Find unreachable while the real
        -- timer can advance the prompt. This never synthesizes a grade.
        local due=t.NextBattleKeyframeRealTime
        local phase=t.LastBattleSequenceAction
        timer=not mismatch and type(due)=="number" and due>=0 and due<math.huge and
            (phase==1 and not g.started or phase==2 or phase==3 and g.started)
        if timer then
            if not g.timerHold then log("holding sequenced keys for the real-time QTE") end
            g.timerHold=true
        else
            log("QTE deadline "..tostring(deadline).." observed "..tostring(value)..
                " queued "..tostring(c and c.action).." validated "..tostring(verified)..
                " previous "..tostring(phase).." timer "..tostring(due).." started "..tostring(g.started))
        end
    end
    out:set(Tx.visibleTime(true,time,deadline))
    assert(out:get()<deadline,"timeline hold rejected")
    assert(waiting or timer,"effect or unknown key before QTE result")
end

local function effectReached(r,ctx)
    local g=r.grade
    if g and not g.applied and ctx:get():GetAddress()==g.addr then
        -- Observation only. The earlier clock check is the actual gate.
        stop(r,"skill effect bypassed QTE agreement")
    end
end

local function playGrade(r,g)
    local t=g.timeline
    assert(g.blocked and not yes(t.CanGetInput) and yes(t.IsInSkillComboWindow) and
        not yes(t.IsQTEInterrupted) and not yes(t.IsSkillComboSuccessful) and
        not yes(t.IsSkillComboPerfect),"follower window no longer open")
    if g.code=="m" then return end
    -- The original parent handles feedback, IsLastSkillComboSuccessful
    -- and the failure interrupt. Only the pure Perfect predicate is
    -- overridden, for this one synchronous call and this timeline.
    g.playing=true
    local ok=pcall(function()
        if g.code=="f" then t:StopAllowSkillCombo() end
        t.CanGetInput=true
        local actor=t.BattleCharacter
        actor["Try Activate Skill Combo"](actor)
    end)
    g.playing=false
    t.CanGetInput=false
    assert(ok and g.observed==g.code and (g.code=="f" or g.checked) and
        yes(t.IsSkillComboSuccessful)==(g.code~="f") and yes(t.IsSkillComboPerfect)==(g.code=="p"),
        "native QTE grade mismatch")
end

local function proposeGrade(r,g,code)
    assert(not g.code and g.held and paused(g),"duplicate QTE grade")
    g.code=code
    local detail=table.concat({r.battle,g.attack.round,g.h,g.g,g.attack.seat,g.ordinal,code..g.track},".")
    Tx.request("grade",detail,nil,function()
        checkWindow(r,g)
        assert(g.held and paused(g) and not g.applied,"lost QTE hold")
        if not g.attack.localSeat then playGrade(r,g) end
        g.applied=true
        release(g)
    end)
end

local function prepareGrade(r,offer,tick)
    local g=r.grade
    if not g or g.attack.localSeat or not g.held or g.code or Tx.pending() or
        offer.serial~=r.serial+1 or tonumber(r.map:match("@(%d+)$"))~=offer.load or
        not Tx.current(offer.tick,tick,offer.tick) then return end
    checkWindow(r,g)
    assert(g.h==offer.h and g.g==offer.g and g.ordinal==offer.ordinal and g.track==offer.track,
        "wrong QTE track or opening")
    proposeGrade(r,g,offer.code)
end

local function graded(r,a,code,index)
    local g=r.grade
    assert(g and a==g.attack and index==g.track and not g.observed and not g.applied,"unexpected QTE result")
    g.observed=code
    if a.localSeat then
        holdGrade(r,g)
        if yes(g.timeline.CanGetInput) then
            g.timeline.CanGetInput=false
            g.blocked=true
        end
        proposeGrade(r,g,code)
    else
        assert(g.playing and g.code==code,"unapproved follower QTE")
    end
end

local function prompt(r,ctx)
    local a=r.attack
    if not a then return end
    local t=ctx:get()
    if valid(t) and valid(t.BattleCharacter) and t.BattleCharacter:GetAddress()==a.actor then return t end
end

local function preWindow(r,ctx)
    assert(not r.early or ctx:get():GetAddress()~=r.early.addr,"anticipation before opening")
    local t=prompt(r,ctx)
    if not t or yes(t.IsQTEInterrupted) then return end
    local a=r.attack
    local w=a.windup
    local n=t.TrackIndex
    assert(w and w.phase=="a" and r.comboHooks and (not r.grade or r.grade.ended and r.grade.applied)
        and type(n)=="number" and n%1==0 and n>=0 and n<=255 and yes(t.CanGetInput),
        "unsupported or overlapping QTE window")
    a.ordinal=(a.ordinal or 0)+1
    assert(a.ordinal<=128,"too many QTE windows")
    local g={timeline=t,addr=t:GetAddress(),attack=a,ordinal=a.ordinal,track=n,first=r.tick,
        h=r.guest and w.peer or w.start,g=r.guest and w.start or w.peer}
    r.grade=g
    checkWindow(r,g)
    if not a.localSeat then
        t.CanGetInput=false
        g.blocked=true
        assert(not yes(t.CanGetInput),"cannot block follower QTE")
    end
end

local function startWindow(r,ctx)
    local t=prompt(r,ctx)
    if not t or yes(t.IsQTEInterrupted) then return end
    local g=assert(r.grade,"QTE window without anticipation")
    assert(g.addr==t:GetAddress() and not g.started,"different QTE timeline")
    g.started=true
    g.candidate,g.queued=nil,nil
    if not g.attack.localSeat then holdGrade(r,g) end
end

local function perfect(r,ctx,out)
    local g=r.grade
    if not g or not g.playing then return end
    assert(not g.checked and ctx:get():GetAddress()==g.addr and (g.code=="p" or g.code=="s"),
        "unrelated Perfect predicate")
    -- UE4SS exposes a Blueprint ReturnValue through the Lua callback
    -- return on builds that omit the out wrapper. playGrade still checks
    -- the actual native success and Perfect flags after the full call.
    if not out then
        g.checked=true
        return g.code=="p"
    end
    out:set(g.code=="p")
    assert(yes(out:get())==(g.code=="p"),"Perfect override rejected")
    g.checked=true
end

local function endWindow(r,ctx)
    local t=prompt(r,ctx)
    if not t then return end
    local g=r.grade
    if yes(t.IsQTEInterrupted) and (not g or g.ended or g.addr~=t:GetAddress()) then return end
    assert(g and g.addr==t:GetAddress() and not g.ended,"unmatched window end")
    g.ended=true
    if g.attack.localSeat and not g.observed then
        assert(g.started and not yes(t.IsSkillComboSuccessful) and not yes(t.IsSkillComboPerfect),
            "unobserved success")
        holdGrade(r,g)
        proposeGrade(r,g,"m")
    else
        assert(g.applied and not g.held,"QTE deadline crossed before agreement")
    end
end

trackCombat=function(r,f,choosing,waiting,tick)
    r.tick=tick
    if r.early then
        local e=r.early
        e.first=e.first or tick
        assert(tick-e.first<=50 and f.round==e.round,"lost anticipation opening")
    end
    if r.forced then
        assert(not choosing and not r.pick and not Tx.turnHeld() and not Tx.gradeHeld(),
            "forced turn overlaps another decision")
        r.forced.frame=f
    end
    local c=f.combat
    local a=c and c.attack
    if r.attack~=a then
        assert(not r.grade or r.grade.applied,"left QTE before agreement")
        assert(not r.pick,"attack began before target agreement")
        clearCombat(r)
        r.attack=a
        if a then
            a.graded=function(code,index)
                local ok,err=pcall(graded,r,a,code,index)
                if not ok then stop(r,err) end
            end
        end
    end
    r.choice=choosing and c.active and f or nil
    assert(not r.choice or r.pickHook,"missing target validation hook")
    r.admitted=choosing and not waiting
    if r.pick then assert(r.choice,"left choice before release") end
    if r.grade and r.grade.held then
        checkWindow(r,r.grade)
        assert(tick-r.grade.first<=600 and paused(r.grade),"lost QTE hold")
    elseif r.grade and r.grade.timerHold and not r.grade.applied then
        checkWindow(r,r.grade)
        assert(tick-r.grade.first<=600,"real-time QTE did not resolve")
    end
end

local hooks={
    {timeline,"VerifyBattleSequenceActionChange",verifyNext},
    {timeline,"QueueNextBattleSequenceKeyframe",queued},
    {timeline,"GetCurrentBattleSequenceTime",timelineClock},
    {timeline,"OnSkillEffectReached",effectReached},
    {statsClass,"TryProcessForcedSkill",checkedQueue},
    {statsClass,"GetTeam",getTeam},
    {targetsClass,"GetAllAliveHeroes",heroes},
    {targetsClass,"GetAllAliveEnemies",enemies},
    {manager,"OnPlayerCharacterTurnStart",playerTurn},
    {statsClass,"HasForcedAutoAttack",checkAuto},
    {targeting,"ValidateTargetCandidates",validate},
    {timeline,"OnSkillComboWindowPreReached",preWindow},
    {timeline,"OnSkillComboWindowStartReached",startWindow},
    {timeline,"IsInPerfectWindow",perfect},
    {timeline,"OnSkillComboWindowEndReached",endWindow},
    {manager,"PreStopBattleSystems",victory},
    {manager,"RollBattleRewards",reward},
    {trigger,"ShouldExecuteGameActionOnOverlap",overlap},
    {trigger,"TryRegisterInteract",register},
    {trigger,"ExecuteGameActionOnInteract",executed},
    {trigger,"ShouldExecuteGameActionOnInteract",interact},
    {"/Game/Gameplay/ConditionChecker/BP_FunctionLibrary_ConditionCheckerHelpers","CheckOptionalCondition",condition},
    {"/Game/Gameplay/GameActionsSystem/FL_GameActionHelpers","IsValidGameActionWrapper",fallback},
    {"/Game/Gameplay/GameActionsSystem/BP_GameActionExecutorComponent","ExecuteGameActionInternal",action},
    {"/Game/Gameplay/CinematicSystem/BP_CinematicSystem","TriggerCinematic",cinema},
    {library,"ChangeMapByName",travel},
    {library,"ChangeMapByAssetName",travel}
}
local function install(spec)
    local asset,method,callback=spec[1],spec[2],spec[3]
    local path=asset.."."..asset:match("([^/]+)$").."_C:"..method
    local fn=StaticFindObject(path)
    if not valid(fn) then return false end
    if bound[path]==fn:GetAddress() then return true end
    local a,b=RegisterHook(path,function(...)
        local r=run
        if not r or not r.world or r.failed and callback~=overlap and callback~=interact and callback~=validate
            and callback~=checkAuto and callback~=checkedQueue and callback~=getTeam and callback~=playerTurn
            and callback~=timelineClock and callback~=condition and callback~=fallback then return end
        local ok,err=pcall(callback,r,...)
        if not ok then
            stop(r,err)
            if callback==checkAuto then return false end
        elseif callback==perfect then
            return err
        end
    end)
    if type(a)=="number" or type(b)=="number" then
        bound[path]=fn:GetAddress()
        log("bound "..method)
        return true
    end
end

function Tx.begin(pc,frame,guest,tick)
    if not frame or not valid(pc) or not frame.map:match("@[1-9]%d*$") then return end
    run=run or {queue={},guest=guest,serial=0,zones={}}
    local r=run
    if r.failed then return end
    local world=pc:GetWorld():GetAddress()
    if r.guest~=guest or r.map and (frame.map~=r.map or world~=r.world) then
        stop(r,"campaign identity changed")
        return
    end
    if not r.map then
        r.map,r.world,r.retry,r.pc=frame.map,world,tick,pc
        r.prompts,r.inspected={},{}
        r.battle,r.result,r.inventory=nil,nil,false
        Tx.request("map","arrive")
    end
    if tick>=r.retry or frame.mode=="B" and (not r.pickHook or not r.forcedHooks or frame.skill and not r.comboHooks) then
        r.retry=tick+40
        local parents,combos,forced,portals=0,0,0,0
        for _,spec in ipairs(hooks) do
            local ok,linked=pcall(install,spec)
            if not ok then stop(r,linked) break end
            if linked and (spec[3]==register or spec[3]==executed) then parents=parents+1 end
            if linked and (spec[3]==condition or spec[3]==fallback or spec[3]==travel and spec[2]=="ChangeMapByName") then
                portals=portals+1
            end
            if spec[1]==targeting then r.pickHook=linked end
            if linked and spec[1]==timeline then combos=combos+1 end
            if linked and (spec[1]==statsClass or spec[1]==targetsClass or spec[3]==playerTurn) then forced=forced+1 end
        end
        r.hasParents=parents==2
        r.portalHooks=portals==3
        r.comboHooks=combos==8
        r.forcedHooks=forced==6
    end
    if frame.mode=="B" and not r.forcedHooks then stop(r,"missing forced turn hooks") end
end

-- Entry has resolved the local menu, row or enemy. Preserve the order of
-- admission followed by arrival even when both happen in a single poll.
function Tx.observe(frame)
    local r=run
    if not r or not r.map or r.failed or not frame then return end
    r.screen=frame.screen
    r.exploring=frame.mode=="W"
    if frame.screen=="verdict.1" then
        local ok,err=pcall(prepareVictory,r,frame)
        if not ok then stop(r,err) end
        return
    end
    if Tx.holding() and frame.mode~="B" then stop(r,"lost victory hold") return end
    if frame.mode=="B" and frame.combat and frame.combat.encounter~=r.battle then
        if Tx.holding() then stop(r,"battle changed during victory") return end
        r.victory=nil
        local mgr=r.pc.AC_jRPG_BattleManager
        r.manager=valid(mgr) and mgr:GetAddress() or nil
        r.battle=frame.combat.encounter
        if frame.trial and not r.guest then
            local enemy=frame.trial:sub(2,2)=="E"
            Tx.request(enemy and "enemy" or "tower",r.battle.."."..frame.trial:sub(enemy and 3 or 2))
        end
        Tx.request("battle",tostring(r.battle))
    elseif frame.mode=="W" or frame.mode=="V" then
        local inventory=frame.screen and frame.screen:match("^inventory%.")~=nil or false
        if not r.guest and inventory~=r.inventory then Tx.request("menu",inventory and "open" or "close") end
        r.inventory=inventory
        if frame.outcome and frame.outcome~=r.result then
            local encounter,result=frame.outcome:match("^!(%d+):%d+:[0-9A-F%-]+:([123])$")
            if result then
                if result=="1" and r.battle and not (r.victory and r.victory.admitted) then
                    stop(r,"victory without agreement")
                    return
                end
                r.result=frame.outcome
                Tx.request("result",encounter.."."..result)
            end
        end
    end
end

function Tx.current(first,now,ticket)
    return first and first>0 and first<=ticket and ticket<now and now-ticket<=6 and now-first<=600 or false
end

function Tx.step(settings,tick)
    local r=run
    if r and r.portalCheck then stop(r,"missing synchronous portal fallback") end
    if r and r.forced and not r.failed then
        local ok,err=pcall(prepareForced,r,settings,tick)
        if not ok then stop(r,err) end
        if r.forced.ready~=tick then return end
    end
    if r and not r.failed and settings and (settings.pick or settings.grade) then
        local ok,err=pcall(settings.pick and preparePick or prepareGrade,r,settings.pick or settings.grade,tick)
        if not ok then stop(r,err) end
    end
    if r and r.exploring and not r.failed and next(r.prompts) then
        local ok,err=pcall(prompts,r,settings and settings.interact,tick)
        if not ok then stop(r,err) end
    end
    local q=r and r.queue[1]
    if not q or r.failed then return end
    if q.first and tick-q.first>600 then stop(r,"timeout") return end
    local c=settings and settings.command
    if not c or c.serial~=q.serial or not Tx.current(q.first,tick,c.tick) then return end
    if q.phase=="p" and c.op==(r.guest and "d" or "c") then
        local apply=q.apply
        q.phase,q.apply=c.op,nil
        if apply then
            local ok,err=pcall(apply)
            if not ok then stop(r,err) end
        end
    elseif c.op=="v" and q.phase==(r.guest and "d" or "c") then
        -- Keep the original decision visible through c/d. A quick skill
        -- must not erase the evidence needed to admit the second copy.
        local finish=q.finish
        q.phase,q.finish="v",nil
        if finish then
            local ok,err=pcall(finish)
            if not ok then stop(r,err) end
        end
    elseif c.op=="r" and q.phase=="v" then table.remove(r.queue,1) end
end

function Tx.wire(tick)
    local q=run and run.queue[1]
    if not q then return "" end
    q.first=q.first or tick
    return "|"..q.serial..":"..q.phase..":"..tick..":"..q.key
end
return Tx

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
    if run then release(run.victory) release(run.turn) release(run.freeze) clearCombat(run) end
    run=nil
end
function Tx.leave()
    local r=run
    if not r then return end
    if r.grade and r.grade.held or r.pick then stop(r,"travel during combat decision") end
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

local trackCombat

-- A local pad can advance an early choice even when the relay is neutral.
-- Hold only a new P1 decision until Entry has seen its first fresh grant.
-- Never pause an attack, reaction, enemy turn or already admitted choice
-- just because an in-flight grant expires.
local function turn(r,frame,waiting,tick)
    local c=frame.combat
    local choosing=c and c.cue==":t1:-" and frame.action:sub(1,7)=="choose:" and frame.round>0
    trackCombat(r,frame,choosing,waiting,tick)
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

local function travel(_,_,destination,spawn)
    Tx.request("travel",destination:get():ToString().."."..spawn:get().TagName:ToString())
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
    g.world,g.statics=r.pc:GetWorld(),require("UEHelpers").GetGameplayStatics()
    assert(not paused(g),"QTE pause already owned")
    g.statics:SetGamePaused(g.world,true)
    g.held=paused(g)
    assert(g.held,"QTE pause rejected")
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
    if not g.attack.localSeat then holdGrade(r,g) end
end

local function perfect(r,ctx,out)
    local g=r.grade
    if not g or not g.playing then return end
    assert(not g.checked and ctx:get():GetAddress()==g.addr and (g.code=="p" or g.code=="s"),
        "unrelated Perfect predicate")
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
    end
end

local hooks={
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
        if not r or not r.world or r.failed and callback~=overlap and callback~=interact and callback~=validate then return end
        local ok,err=pcall(callback,r,...)
        if not ok then stop(r,err) end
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
    if tick>=r.retry or frame.mode=="B" and (not r.pickHook or frame.skill and not r.comboHooks) then
        r.retry=tick+40
        local parents,combos=0,0
        for _,spec in ipairs(hooks) do
            local ok,linked=pcall(install,spec)
            if not ok then stop(r,linked) break end
            if linked and (spec[3]==register or spec[3]==executed) then parents=parents+1 end
            if spec[1]==targeting then r.pickHook=linked end
            if linked and spec[1]==timeline then combos=combos+1 end
        end
        r.hasParents=parents==2
        r.comboHooks=combos==4
    end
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

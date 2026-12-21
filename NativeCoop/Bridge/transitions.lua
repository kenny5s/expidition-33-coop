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
    q.phase,q.apply="x",nil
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

function Tx.reset()
    if run then release(run.victory) release(run.turn) release(run.freeze) end
    run=nil
end
function Tx.leave()
    local r=run
    if not r then return end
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
        if q.apply then stop(r,"world replaced before release") break end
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

-- A local pad can advance an early choice even when the relay is neutral.
-- Hold only a new P1 decision until Entry has seen its first fresh grant.
-- Never pause an attack, reaction, enemy turn or already admitted choice
-- just because an in-flight grant expires.
local function turn(r,frame,waiting,tick)
    local c=frame.combat
    local choosing=c and c.cue==":t1:-" and frame.action:sub(1,7)=="choose:" and frame.round>0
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

function Tx.request(kind,detail,apply)
    local r=assert(run)
    if r.failed then return end
    local key=kind.."."..assert(r.map).."."..detail
    if #r.queue>=32 or #key>384 or not key:match("^[%w_.@%-]+$") or r.serial>=2147483646 then
        stop(r,"invalid or overflowing event queue")
        return
    end
    r.serial=r.serial+1
    table.insert(r.queue,{serial=r.serial,key=key,phase="p",apply=apply})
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

local hooks={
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
        if not r or not r.world or r.failed and callback~=overlap and callback~=interact then return end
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
    if tick>=r.retry then
        r.retry=tick+40
        local parents=0
        for _,spec in ipairs(hooks) do
            local ok,linked=pcall(install,spec)
            if not ok then stop(r,linked) break end
            if linked and (spec[3]==register or spec[3]==executed) then parents=parents+1 end
        end
        r.hasParents=parents==2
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
    elseif c.op=="v" and q.phase==(r.guest and "d" or "c") then q.phase="v"
    elseif c.op=="r" and q.phase=="v" then table.remove(r.queue,1) end
end

function Tx.wire(tick)
    local q=run and run.queue[1]
    if not q then return "" end
    q.first=q.first or tick
    return "|"..q.serial..":"..q.phase..":"..tick..":"..q.key
end
return Tx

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

function Tx.reset() run=nil end
function Tx.leave()
    local r=run
    if not r then return end
    for _,q in ipairs(r.queue) do
        if q.apply then stop(r,"world replaced before release") break end
    end
    -- Retain only value evidence and the high water mark across travel.
    r.map,r.world,r.zones,r.inside=nil,nil,{},nil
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
local hooks={
    {"/Game/LevelTools/MovementZone/BP_GameActionTriggerZone","ShouldExecuteGameActionOnOverlap",overlap},
    {"/Game/Gameplay/GameActionsSystem/BP_GameActionExecutorComponent","ExecuteGameActionInternal",action},
    {"/Game/Gameplay/CinematicSystem/BP_CinematicSystem","TriggerCinematic",cinema},
    {library,"ChangeMapByName",travel},
    {library,"ChangeMapByAssetName",travel}
}
local function install(spec)
    local asset,method,callback=spec[1],spec[2],spec[3]
    local path=asset.."."..asset:match("([^/]+)$").."_C:"..method
    local fn=StaticFindObject(path)
    if not valid(fn) or bound[path]==fn:GetAddress() then return end
    local a,b=RegisterHook(path,function(...)
        local r=run
        if not r or not r.world or r.failed and callback~=overlap then return end
        local ok,err=pcall(callback,r,...)
        if not ok then stop(r,err) end
    end)
    if type(a)=="number" or type(b)=="number" then
        bound[path]=fn:GetAddress()
        log("bound "..method)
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
        r.map,r.world,r.retry=frame.map,world,tick
        r.battle,r.result,r.inventory=nil,nil,false
        Tx.request("map","arrive")
    end
    if tick>=r.retry then
        r.retry=tick+40
        for _,spec in ipairs(hooks) do
            local ok,err=pcall(install,spec)
            if not ok then stop(r,err) break end
        end
    end
end

-- Entry has resolved the local menu, row or enemy. Preserve the order of
-- admission followed by arrival even when both happen in a single poll.
function Tx.observe(frame)
    local r=run
    if not r or not r.map or r.failed or not frame then return end
    if frame.mode=="B" and frame.combat and frame.combat.encounter~=r.battle then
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
            local encounter,result=frame.outcome:match("^!(%d+):%d+:[0-9%-]+:([123])$")
            if result then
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

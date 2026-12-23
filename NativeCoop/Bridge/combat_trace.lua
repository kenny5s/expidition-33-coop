-- Local read-only trace. All /Game/ hooks are post callbacks. Do not
-- return values to Unreal or retain UObjects or RemoteUnrealParams.
local Trace = {}
local current, directory, pending
local installed, hooks, reserved = {}, {}, {}
local tick, fileIndex, dynamicCount = 0, 0, 0
local profile={rev="default",mode="manual",detail="passives",extra={}}
local lastCommand, primed, retry, blocked, worldBattle = nil, false, 0, false, false
local function hook(tag,asset,fn,mode)
    local cls=asset:match("([^/]+)$")
    return {tag=tag,path=asset.."."..cls.."_C:"..fn,mode=mode}
end
local function add(tag,asset,fn,mode)
    local h=hook(tag,asset,fn,mode)
    reserved[h.path:lower()]=true
    hooks[#hooks+1]=h
end

local damage="/Game/Gameplay/Battle/BP_BattleDamages"
local buffs="/Game/Gameplay/Buffs/BP_BattleBuffComponent"
local stats="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_CharacterBattleStats"
local actor="/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base"
add("dealt",buffs,"ProcessDealtRawDamages",1)
add("received",buffs,"ProcessReceivedRawDamages",1)
add("active",damage,"ApplyActiveModifiers",0)
add("init",damage,"InitFinalDamages",0)
add("final",buffs,"ProcessFinalDamages",1)
add("absorb",damage,"SetAbsorbedByShield",0)
add("notify",damage,"NotifyListeners",0)
add("clamp",damage,"ApplyTargetClampAndRounding",0)
add("public",actor,"OnDamageReceivedPublic",1)
add("deathcheck",stats,"CheckForDeath",1)
add("finish",stats,"ReceiveDamageFromObject",7)
add("modifier",damage,"AddDamageModifier",0)
local core=#hooks
-- Cancel's first argument is the miss reason, independent of DamageReason.
add("cancel",damage,"Cancel",0)
-- These observations have no unambiguous parent damage parameter.
for _,name in ipairs({"ReduceHP","RecoverHP","ActivateBuff","GainAP","AddShieldPoints",
    "Resurrect","ResurrectInternal"}) do
    add(name,stats,name,"stats")
end
for _,name in ipairs({"OnDeathPublic","OnResurrectedPublic","OnHealedPublic","OnParrySuccess","OnDodgeSuccess"}) do
    add(name,actor,name,"actor")
end

-- Keep these markers in every profile. Turn owners use the same stats
-- identities as damage events. These are callback returns, not frame times.
local manager="/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_BattleManager"
local groups={stats=stats,actor=actor,manager=manager,damage=damage,buffs=buffs}
local milestones={
    {"battle.start","StartBattle"},{"battle.new","StartBattleNEW"},
    {"battle.trigger","TriggerBattleStartEvents"},{"battle.ready","OnAllBattleStartEventsTriggered"},
    {"battle.ending","StartBattleEndFlow"},{"battle.stop","StopBattleSystems"},
    {"turn.manager","StartCharacterTurn"},{"turn.skip","OnTurnSkipped"}
}
local markers=#hooks+1
for _,pair in ipairs(milestones) do add(pair[1],manager,pair[2],"marker") end
add("turn.start",actor,"OnTurnStart","actor")
add("turn.end",actor,"OnTurnEnded","actor")
add("sequence.start",actor,"OnBattleSequenceStarts","actor")
add("sequence.end",actor,"OnBattleSequenceFinished","actor")
add("sequence.effect",actor,"ActivateActionEffect","actor")

-- The control file selects data observers only. No evaluation, file paths,
-- object writes, or calls to game functions supplied by the operator.
local function read(name,limit)
    local f=io.open(directory..name,"rb")
    if not f then return end
    local data=f:read(limit+1) or ""
    f:close()
    return data
end
local function parse(data)
    assert(#data<=4096 and data:sub(-1)=="\n")
    local rev,mode,detail,rest=data:match("^(%x+) (%l+) (%l+)\n(.*)$")
    assert(rev and #rev==32 and (mode=="auto" or mode=="manual" or mode=="off"))
    assert(detail=="core" or detail=="effects" or detail=="passives")
    local spec={rev=rev,mode=mode,detail=detail,extra={}}
    local seen={}
    for name in rest:gmatch("[^\n]+") do
        local group,fn=name:match("^(%l+)%.([%a][%w_]*)$")
        assert(group and groups[group] and #fn<=96 and #spec.extra<16)
        assert(not fn:lower():find("^executeubergraph") and not fn:lower():find("delegatesignature"))
        local h=hook("probe."..name,groups[group],fn,group=="actor" and "actor" or "marker")
        local key=h.path:lower()
        assert(not reserved[key] and not seen[key])
        seen[key]=true
        spec.extra[#spec.extra+1]=h
    end
    return spec
end
local function manifest()
    local data=read("combat-hooks.txt",65536)
    if not data then return {} end
    assert(#data<=65536 and data:sub(-1)=="\n")
    local seen,result={},{}
    for row in data:gmatch("[^\r\n]+") do
        local side,asset=row:match("^([DR]) (/Game/Gameplay/Lumina/[%w_+/%-]+)$")
        local name=asset and (asset:match("/(BP_[%w_+%-]+)$") or asset:match("/(Foretell_FreeAimShotsConsumeForDMG%+)$"))
        assert(name and #asset<=240 and #result<244)
        local tag=side.."."..name
        assert(not seen[tag])
        seen[tag]=true
        result[#result+1]=hook(tag,asset,side=="D" and "ProcessDealtRawDamages" or "ProcessReceivedRawDamages",1)
    end
    return result
end

local function say(s) print("[NativeCoop] trace "..s.."\n") end
local function report(message)
    if profile.rev=="default" and not lastCommand then return end
    pcall(function()
        local f=assert(io.open(directory.."combat-status.txt","wb"))
        f:write(profile.rev.." "..profile.mode.." "..profile.detail.." "..message.."\n")
        f:close()
    end)
end
local function emit(s,line)
    if #s.lines>=2048 then s.failure="overflow" return end
    s.lines[#s.lines+1]=line.."\n"
end
local function flush(s)
    if #s.lines==0 then return end
    assert(s.file:write(table.concat(s.lines)))
    assert(s.file:flush())
    s.lines={}
end
local function stop(status)
    local s=current
    current=nil
    if not s then return end
    local reason=s.failure or (not s.ready and "missing-hooks") or status
    local ok=pcall(function()
        flush(s)
        assert(s.file:write("end "..s.count.." "..reason.."\n"))
        assert(s.file:close())
    end)
    if not ok then
        pcall(function() s.file:close() end)
        say("write failed, discard "..s.name)
    else report(reason.." "..s.name.." events="..s.count) say(reason.." "..s.name.." ("..s.count.." events)") end
end

local function address(obj)
    if obj and obj:IsValid() then
        local a=obj:GetAddress()
        if a and a~=0 then return a end
    end
end
local function id(s,obj)
    local a=address(obj)
    if not a then return 0 end
    if not s.ids[a] then
        s.last=s.last+1
        s.ids[a]=s.last
    end
    return s.ids[a]
end
local function param(p)
    return p and p:get()
end

-- Optional diagnostics for paired tests. These are post-callback values,
-- never calls to the RNG or the threshold getter. Missing parameters leave
-- the old nine-column marker intact. No float is used as a network decision.
local function criticalSample(tag,obj,out)
    if tag=="probe.damage.GetCriticalRollToBeat" then
        local draw,goal=obj.CriticalRoll,param(out)
        assert(type(draw)=="number" and draw>=0 and draw<=100)
        assert(type(goal)=="number" and math.abs(goal)<=10000)
        -- Compare before rounding for display. Forced rolls can be 0 or 100.
        return string.format(" %d %d %d",math.floor(draw*1000000+0.5),
            math.floor(goal*1000000+0.5),draw<=goal and 1 or 0)
    end
    local v=obj.IsCriticalHit
    assert(v==true or v==false or v==1 or v==0)
    return (v==true or v==1) and " 1" or " 0"
end

local function record(s,h,shared,ctx,...)
    if s.count>=50000 then s.failure="limit" return end
    local self=param(ctx)
    local key,src,dst,reason,critical,instance=0,0,0,0,0,0
    if h.mode=="stats" or h.mode=="actor" or h.mode=="marker" then
        if h.mode=="actor" then dst=id(s,self.AC_jRPG_CharacterStats)
        else dst=id(s,self) end
        assert(dst>0)
    else
        local obj=self
        if h.mode>0 then obj=param(select(h.mode,...)) end
        local a=address(obj)
        if not a then
            -- CheckForDeath also runs without damage. A missing hit object
            -- at return cannot complete an earlier, independently tracked hit.
            if h.tag=="deathcheck" or h.tag=="finish" then return end
            error("missing damage")
        end
        key=id(s,obj)
        src,dst=id(s,obj.SourceCharacter),id(s,obj.TargetCharacter)
        reason=obj.DamageReason
        if h.tag=="cancel" then reason=param(select(1,...)) end
        assert(type(reason)=="number" and reason%1==0 and reason>=0 and reason<256)
        local crit=obj.IsCriticalHit
        assert(crit==true or crit==false or crit==1 or crit==0)
        critical=(crit==true or crit==1) and 1 or 0
        if h.tag:sub(2,2)=="." then
            instance=id(s,self)
            assert(instance>0)
        end
        if h.tag=="finish" then s.ids[a]=nil end
    end
    local extra=""
    if h.tag=="probe.damage.GetCriticalRollToBeat" or h.tag=="probe.damage.RollCriticalHit" then
        local ok,value=pcall(criticalSample,h.tag,self,...)
        if ok then extra=value end
        if shared and s.bound["probe.damage.GetCriticalRollToBeat"] and s.bound["probe.damage.RollCriticalHit"] then
            assert(ok)
            extra=extra..string.format(" shared %d",shared)
        end
    end
    s.count=s.count+1
    emit(s,string.format("%d %d %s %d %d %d %d %d %d",s.count,tick-s.start,h.tag,
        key,src,dst,reason,critical,instance)..extra)
end

local onHook,damageObserver,impactObserver
local gameplay={}
local function bind(h)
    local path=h.path:lower()
    if installed[path] then return installed[path]==h.tag end
    local extra=h.tag:sub(1,6)=="probe."
    if extra and dynamicCount>=64 then return false end
    if StaticFindObject then
        local fn=StaticFindObject(h.path)
        if not fn or not fn:IsValid() then return false end
    end
    local pre,post=RegisterHook(h.path,function(...)
        -- The game bridge owns these callbacks independently of F6 and
        -- probe selection. A trace observes the value the game will read.
        local shared
        if gameplay[h.tag] then shared=gameplay[h.tag](...) end
        if h.tag=="notify" and damageObserver then damageObserver(...) end
        if impactObserver and h.impact then impactObserver(h,...) end
        if (current or profile.mode=="auto") and not pcall(onHook,h,shared,...) then
            if current then current.failure="unreadable-"..h.tag end
        end
    end)
    if type(pre)~="number" and type(post)~="number" then return false end
    installed[path]=h.tag
    if extra then dynamicCount=dynamicCount+1 end
    return true
end

-- Reuse the same post hooks as F6. Gameplay never depends on recording.
function Trace.watchImpact(callback)
    for i,h in ipairs(hooks) do
        if (i<=core and h.tag~="modifier") or h.tag=="cancel" or
            h.tag=="Resurrect" or h.tag=="ResurrectInternal" or h.tag=="sequence.effect" then
            if not bind(h) then return false end
            h.impact=true
        end
    end
    impactObserver=callback
    return true
end

function Trace.bindCritical(beforeComparison,afterRoll)
    local getter=hook("probe.damage.GetCriticalRollToBeat",damage,"GetCriticalRollToBeat","marker")
    local roll=hook("probe.damage.RollCriticalHit",damage,"RollCriticalHit","marker")
    if not bind(getter) or not bind(roll) then return false end
    gameplay[getter.tag],gameplay[roll.tag]=beforeComparison,afterRoll
    return true
end

-- Share one post-hook with the live relay. It runs even with tracing off,
-- without opening a recording or binding the rest of the trace profile.
function Trace.watchDamage(callback)
    for _,h in ipairs(hooks) do
        if h.tag=="notify" and bind(h) then
            damageObserver=callback
            return true
        end
    end
    return false
end

function Trace.watchResult(callback)
    for _,h in ipairs(hooks) do
        if h.tag=="battle.ending" and bind(h) then
            gameplay[h.tag]=callback
            return true
        end
    end
    return false
end

-- Discover equipped classes at a boundary, never every few seconds.
local function loadedPassives()
    local active={}
    local any=false
    for _,obj in ipairs(FindAllOf("BP_BattleBuffInstance_C") or {}) do
        if obj:IsValid() then
            local cls=obj:GetClass():GetFName():ToString():gsub("_C$","")
            if cls:match("^BP_LU_") then any=true end
            active[cls]=true
        end
    end
    if any then return active end
end
local function prepare(spec,discover)
    local result={tags={},bound={},missing={},ready=true}
    local function selectHook(h)
        local ok,found=pcall(bind,h)
        if ok and found then
            result.tags[#result.tags+1]=h.tag
            result.bound[h.tag]=true
            return true
        end
        result.missing[#result.missing+1]=h.tag
        return false
    end
    for i=1,core do
        if not selectHook(hooks[i]) then result.ready=false end
    end
    -- The transition markers must be available before the first encounter.
    for i=markers,#hooks do selectHook(hooks[i]) end
    if not result.ready then return result end
    for i=core+1,markers-1 do
        if spec.detail~="core" or hooks[i].tag=="cancel" then selectHook(hooks[i]) end
    end
    for _,h in ipairs(spec.extra) do selectHook(h) end
    if discover and spec.detail=="passives" and #spec.passives>0 then
        local ok,loaded=pcall(loadedPassives)
        -- A manual request may do a one-off exhaustive lookup. Do not
        -- stall a live battle if class discovery is unavailable.
        local all=spec.mode=="manual" and (not ok or not loaded)
        if not all and (not ok or not loaded) then
            result.missing[#result.missing+1]="passive-discovery"
        else
            for _,h in ipairs(spec.passives) do
                if all or loaded[h.tag:sub(3)] then selectHook(h) end
            end
        end
    end
    return result
end

local function activate(s,p,origin)
    if not p or not p.ready then return end
    local initial=not s.ready
    s.bound=p.bound
    emit(s,"scope "..s.count.." "..profile.mode.." "..profile.detail.." "..origin.." "..#p.missing)
    for _,tag in ipairs(p.tags) do emit(s,"hook "..tag) end
    emit(s,"ready")
    s.ready=true
    if #p.missing>0 then say("unavailable "..table.concat(p.missing,",")) end
    if initial then say("recording "..s.name.." (F6 to finish)") end
    report("recording "..s.name.." "..origin.." hooks="..#p.tags.." missing="..#p.missing)
end

local function start(origin)
    if current then return end
    local name
    repeat
        fileIndex=fileIndex+1
        name="combat-"..os.time().."-"..fileIndex..".e33trace"
        local exists=io.open(directory..name,"rb")
        if not exists then break end
        exists:close()
    until false
    local file=assert(io.open(directory..name,"wb"))
    current={file=file,name=name,start=tick,ids={},last=0,lines={},count=0,bound={},
        auto=origin~="manual",turns=0,seenWorld=worldBattle}
    emit(current,"E33TRACE 2 23765773")
    activate(current,primed,origin)
    if not current.ready then say("waiting for required hooks") end
    flush(current)
end

local function finish(status)
    if current and current.auto then blocked=true end
    stop(status)
end

onHook=function(h,shared,...)
    local tag=h.tag
    local beginning=tag=="battle.start" or tag=="battle.new" or tag=="battle.trigger"
    if profile.mode=="auto" and not current and
        (beginning or (not blocked and (tag=="battle.ready" or tag=="turn.start"))) then
        start(beginning and "manager" or "late")
    end
    local s=current
    if not s then return end
    if s.ready and not s.failure and s.bound[tag] then record(s,h,shared,...) end
    if tag=="turn.start" then
        s.turns=s.turns+1
        s.boundary=true
        if s.auto and s.turns==1 then s.discover=true end
    elseif tag=="battle.ready" then
        if s.auto then s.discover=true end
    elseif tag=="battle.stop" and s.auto then
        finish("ok")
    end
end

local function configure(spec)
    spec.passives=spec.detail=="passives" and manifest() or {}
    return spec
end

local function controls()
    local data=read("combat-control.txt",4096)
    if not data or lastCommand==data then return end
    lastCommand=data
    local ok,spec=pcall(function() return configure(parse(data)) end)
    if not ok then say("invalid trace configuration") report("rejected") return end
    if spec.mode=="off" then
        pending=nil
        if current then finish("disabled") end
        profile,primed,worldBattle,blocked=spec,false,false,false
        report("off")
    elseif current then
        pending=spec
        report("pending "..spec.rev.." until next turn or battle")
    else
        profile,primed,retry=spec,false,0
        report("configured")
    end
end

local function step()
    if tick==1 or tick%20==0 then controls() end
    local s=current
    if s and s.failure then finish(s.failure) return end
    if pending and (not s or s.boundary) then
        local p=prepare(pending,s~=nil)
        if p.ready or not s then
            profile,primed,pending=pending,p,nil
            if s then
                s.discover=false
                activate(s,p,"change")
            else report("configured") end
        end
    end
    if not s then
        if profile.mode=="auto" and (not primed or not primed.ready) and tick>=retry then
            primed=prepare(profile,false)
            retry=tick+40
            report(primed.ready and "armed" or "waiting")
        end
        return
    end
    if not s.ready and (tick-s.start)%20==0 then
        primed=prepare(profile,true)
        activate(s,primed,"late")
    elseif s.ready and s.discover and profile.detail=="passives" then
        local p=prepare(profile,true)
        if p.ready then primed=p activate(s,p,"discovery") end
    end
    s.boundary,s.discover=nil,nil
    flush(s)
end

function Trace.poll()
    tick=tick+1
    if not pcall(step) then
        if current then finish("io-error") end
        say("could not update trace")
    end
end

-- Independent of F8 and co-op state. A polling fallback is labelled so a
-- late attachment cannot masquerade as a manager-observed battle start.
function Trace.world(pc)
    if profile.mode~="auto" and not (current and current.auto) then return end
    local active=pc:IsInBattle()
    if active~=true and active~=false then return end
    worldBattle=active
    if active then
        if not current and not blocked then start("world") end
        if current then current.seenWorld=true current.away=nil end
    else
        blocked=false
        local s=current
        if s and s.auto and s.seenWorld then
            s.away=(s.away or 0)+1
            if s.away>=20 then finish("world-exit") blocked=false end
        end
    end
end

function Trace.install(folder)
    directory=folder
    if not Key.F6 then return end
    RegisterKeyBind(Key.F6,function()
        ExecuteInGameThread(function()
            if current then finish("ok") return end
            if profile.mode=="off" then return end
            local ok=pcall(function()
                profile=configure(profile)
                primed=prepare(profile,true)
                start("manual")
            end)
            if not ok then finish("io-error") say("could not start") end
        end)
    end)
end

function Trace.leave()
    if current then finish("map-change") end
    worldBattle,blocked,primed,retry=false,false,false,0
end
return Trace

-- F6 is a local diagnostic. All /Game/ hooks are post callbacks. Never
-- return a value to Unreal or retain a UObject or RemoteUnrealParam.
local Trace = {}
local current, directory
local installed, hooks = {}, {}
local tick, fileIndex = 0, 0
local function add(tag, asset, fn, mode)
    local cls=asset:match("([^/]+)$")
    hooks[#hooks+1]={tag=tag,path=asset.."."..cls.."_C:"..fn,mode=mode}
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

-- Developer-only manifest from the pinned local atlas. It can only select
-- Lumina classes and the two raw damage methods. No arbitrary Lua or paths.
local regularHooks=#hooks
local function manifest()
    local f=io.open(directory.."combat-hooks.txt","rb")
    if not f then return end
    local data=f:read(65537) or ""
    f:close()
    assert(#data<=65536 and data:sub(-1)=="\n")
    local seen={}
    for row in data:gmatch("[^\r\n]+") do
        local side,asset=row:match("^([DR]) (/Game/Gameplay/Lumina/[%w_+/%-]+)$")
        local name=asset and (asset:match("/(BP_[%w_+%-]+)$") or asset:match("/(Foretell_FreeAimShotsConsumeForDMG%+)$"))
        assert(name and #asset<=240 and #hooks<300)
        local tag=side.."."..name
        assert(not seen[tag])
        seen[tag]=true
        add(tag,asset,side=="D" and "ProcessDealtRawDamages" or "ProcessReceivedRawDamages",1)
    end
end

local function say(s) print("[NativeCoop] trace "..s.."\n") end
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
    else say(reason.." "..s.name.." ("..s.count.." events)") end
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
local function record(s,h,ctx,...)
    if s.count>=50000 then s.failure="limit" return end
    local self=param(ctx)
    local key,src,dst,reason,critical,instance=0,0,0,0,0,0
    if h.mode=="stats" or h.mode=="actor" then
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
    s.count=s.count+1
    emit(s,string.format("%d %d %s %d %d %d %d %d %d",s.count,tick-s.start,h.tag,
        key,src,dst,reason,critical,instance))
end

local function bind(h)
    if installed[h.tag] then return true end
    if StaticFindObject then
        local fn=StaticFindObject(h.path)
        if not fn or not fn:IsValid() then return false end
    end
    local pre,post=RegisterHook(h.path,function(...)
        local s=current
        if s and s.ready and not s.failure and s.bound[h.tag] then
            if not pcall(record,s,h,...) then s.failure="unreadable-"..h.tag end
        end
    end)
    if type(pre)~="number" and type(post)~="number" then return false end
    installed[h.tag]=true
    return true
end
-- Missing StaticFindObject lookups are expensive on a large map. Discover
-- instances once at the quiet turn. Never rescan during an attack.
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
local function tryBind(s,h)
    if s.bound[h.tag] then return true end
    local ok,found=pcall(bind,h)
    if not ok or not found then return false end
    s.bound[h.tag]=true
    emit(s,"hook "..h.tag)
    return true
end
local function scan(s)
    -- Core hooks come first in the list. A late load must not cause
    -- expensive optional discovery before the battle classes exist.
    local missing
    for i=1,core do
        local h=hooks[i]
        if not tryBind(s,h) then missing=missing or h.tag end
    end
    if missing then
        if s.missing~=missing then say("waiting for "..missing.." to load") end
        s.missing=missing
        return
    end
    for i=core+1,regularHooks do tryBind(s,hooks[i]) end
    if #hooks>regularHooks then
        local ok,loaded=pcall(loadedPassives)
        for i=regularHooks+1,#hooks do
            local h=hooks[i]
            if not ok or not loaded or loaded[h.tag:sub(3)] then tryBind(s,h) end
        end
    end
    emit(s,"ready")
    s.ready=true
    say("recording "..s.name.." (F6 to finish)")
end
local function start()
    local name
    repeat
        fileIndex=fileIndex+1
        name="combat-"..os.time().."-"..fileIndex..".e33trace"
        local exists=io.open(directory..name,"rb")
        if not exists then break end
        exists:close()
    until false
    local file=assert(io.open(directory..name,"wb"))
    current={file=file,name=name,start=tick,ids={},last=0,lines={},count=0,bound={}}
    emit(current,"E33TRACE 1 23765773")
    scan(current)
    flush(current)
end

function Trace.poll()
    tick=tick+1
    local s=current
    if not s then return end
    if s.failure then stop(s.failure) return end
    local ok=pcall(function()
        if not s.ready and (tick-s.start)%20==0 then scan(s) end
        flush(s)
    end)
    if not ok then stop("io-error") end
end

function Trace.install(folder)
    directory=folder
    if not Key.F6 then return end
    local loaded=false
    RegisterKeyBind(Key.F6,function()
        ExecuteInGameThread(function()
            if current then stop("ok") return end
            if not loaded then
                if not pcall(manifest) then
                    while #hooks>regularHooks do table.remove(hooks) end
                    say("invalid combat-hooks.txt")
                    return
                end
                loaded=true
            end
            if not pcall(start) then stop("io-error") say("could not start") end
        end)
    end)
end

function Trace.leave()
    if current then stop("map-change") end
end
return Trace

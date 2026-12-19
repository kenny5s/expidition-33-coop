-- Both copies run the encounter. Only the host's game decides its results.
-- No UObject, function name or property name comes from a packet.
local Battle = {}
local encounter,inside,high = 0,false,0
local history,byActor,known = {},{},{}
local deaths,revivals=false,false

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

local function listen()
    if deaths and revivals then return true end
    if not RegisterHook then return false end
    local path="/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base.BP_jRPG_Character_Battle_Base_C:"
    if not deaths then deaths=pcall(observe,path.."OnDeath",true) end
    if not revivals then revivals=pcall(observe,path.."OnResurrected",false) end
    return deaths and revivals
end

function Battle.leave()
    if inside then history,byActor,known={},{},{} end
    inside=false
end

function Battle.enter()
    if not inside then encounter=encounter+1 end
    inside=true
end

function Battle.reset()
    Battle.leave()
    encounter,high=0,0
end

local function truth(v)
    if v==true or v==1 then return true end
    if v==false or v==0 then return false end
    error("unsupported battle flag")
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
    if not listen() then return nil,"waiting for death and resurrection hooks" end
    local c={ids={},byAddress={},kinds={},life={},defense={},guest=guest}
    for id in pairs(frame.actors) do c.ids[#c.ids+1]=id end
    table.sort(c.ids)
    if #c.ids>32 then return nil,"too many battle actors" end
    local slots,actors={},{}
    for i,id in ipairs(c.ids) do
        local row=frame.actors[id]
        c.byAddress[row.object:GetAddress()]=i
        c.kinds[i],c.life[i],c.defense[i]=describe(row)
        if c.kinds[i]~="x" then
            actors[row.object:GetAddress()]=id
            slots[id]=i
            if c.life[i]~="q" then
                local dead=c.life[i]=="d"
                if known[id]~=nil and known[id]~=dead then note(id,dead) end
                known[id]=dead
            end
        end
    end
    byActor=actors
    if #history>128 then return nil,"battle event limit reached" end
    local events={}
    for i,event in ipairs(history) do
        -- Summons and earlier waves can leave the roster. Keep their events
        -- in the comparison using the old identity, never a reused slot.
        events[i]=(event.dead and "d" or "r")..(slots[event.id] or "."..event.id)
    end
    c.events=#events==0 and "-" or table.concat(events,",")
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
    if not inside or not c.guest then return false end
    local battle,seq,kinds,life,defense,targets,heroes,single,events=
        header:match("^!H:(%d+):(%d+):([pex]+):([adqx]+):([0-3]+):([%d,%-]+):([%d,%-]+):([%d%-]+):([%w_.,%-]+)$")
    seq=tonumber(seq)
    if tonumber(battle)~=encounter or not seq or seq<=high or seq>2147483647
        or kinds~=table.concat(c.kinds) or #life~=#c.ids or #defense~=#c.ids then return false end
    local t=replacement(c,c.targets,targets,false)
    local h=replacement(c,c.heroes,heroes,true)
    local one=replacement(c,c.single,single,false)
    if not t or not h or not one then return false,"waiting for matching target groups" end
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

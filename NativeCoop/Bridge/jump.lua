-- Reviewed jump-counter prefix for build 23765773. The actor, skill
-- and flags are always resolved by the local adapter.
local Jump={}
local function valid(o) return o and o:IsValid() end
local function same(a,b) return valid(a) and valid(b) and a:GetAddress()==b:GetAddress() end
local function enabled(v) return v==true or v==1 end
local function blocked(v) return v==false or v==0 end

local function success(hero,handle)
    local own=hero.SD_JumpSuccess
    return own and handle and same(own.DataTable,handle.DataTable) and
        own.RowName:ToString()==handle.RowName:ToString()
end

function Jump.bind(opening,hero,attacker,skill,current,identity)
    assert(opening and valid(hero) and valid(attacker) and valid(skill))
    identity=identity or function() return attacker.CurrentBattleSkill end
    local world=hero:GetWorld()
    local window={}
    local captured,requested,confirmed,spent,expired=false,false,false,false,false
    local function live()
        return not expired and not spent and current(opening) and valid(hero) and valid(attacker)
            and same(hero:GetWorld(),world) and same(attacker:GetWorld(),world)
            and same(identity(),skill) and same(hero.JumpAttacker,attacker)
    end
    -- 58057. The caller supplies the local row handle and context. A
    -- counter sound or a callback for another hero must never disarm it.
    function window.sound(handle,who)
        if not same(who,hero) or spent or expired then return end
        if not success(hero,handle) then return end
        if not live() or not enabled(hero.CanDoJumpCounterAttack) then return end
        hero.CanDoJumpCounterAttack=false
        assert(blocked(hero.CanDoJumpCounterAttack),"jump veto rejected")
        if captured then expired=true error("second jump in one beat") end
        captured=true
        return true
    end
    -- Nested automatic or later manual attempt after the native flag test.
    -- A refused attempt has no native effects. Collapse repeated input.
    function window.attempt(who)
        if same(who,hero) and captured and live() and blocked(hero.CanDoJumpCounterAttack) then
            requested=true
            return true
        end
    end
    function window.opened(who,source)
        if not same(who,hero) then return end
        if confirmed or not captured or not live() or not same(source,attacker)
            or not blocked(hero.CanDoJumpCounterAttack) then
            expired=true
            error("native jump window missed")
        end
        confirmed=true
    end
    function window.landed() return confirmed end
    function window.accept(ticket)
        assert(ticket==opening and confirmed and live() and blocked(hero.CanDoJumpCounterAttack))
        requested=true
    end
    function window.cancel() expired=true end
    function window.ready()
        if captured and not live() then expired=true end
        return confirmed and requested and live() and blocked(hero.CanDoJumpCounterAttack)
    end
    -- Call only for a verified room release, never directly from a sound
    -- or network callback. The engine alone plays and spends the counter.
    function window.release(ticket)
        if ticket~=opening or not window.ready() then return false end
        spent=true
        hero.CanDoJumpCounterAttack=true
        local ok=pcall(function() hero:TryTriggerJumpCounterAttack() end)
        if valid(hero) and enabled(hero.CanDoJumpCounterAttack) and same(hero.JumpAttacker,attacker) then
            hero.CanDoJumpCounterAttack=false
            error("native counter did not consume its flag")
        end
        assert(ok,"counter invocation failed")
        return true
    end
    return window
end

-- Only private campaign attacks with the same explicit group on both
-- games qualify. Register the hooks once. Resolve every receiver locally.
local active
local hooks={}
local function hook(owner,name,fn)
    if hooks[name] then return end
    local path="/Game/jRPGTemplate/Blueprints/Basics/"..owner.."."..owner.."_C:"..name
    local pre,post=RegisterHook(path,function(...)
        local j=active
        if not j or j.closed then return end
        local ok,err=pcall(fn,j,...)
        if not ok then j.closed=true j.abort(err) end
    end)
    assert(type(pre)=="number" or type(post)=="number","jump hook unavailable")
    hooks[name]=true
end

local function bindHooks()
    local actor="BP_jRPG_Character_Battle_Base"
    local function receiver(j,who)
        if valid(who) then return j.receivers[who:GetAddress()] end
    end
    hook("FL_jRPG_CustomFunctionLibrary","PlaySoundEventRowHandle_UI",function(j,_,handle,context)
        local hero=context:get()
        local w=receiver(j,hero)
        -- PerformStandardHitOnCharacter writes CanBeJumped at offset 19
        -- and calls ReceiveDamage at 161 in the same script invocation.
        -- Check it here. Polling between frames can miss the entire flag.
        if not w or not enabled(j.source.IsCurrentAttackJumpable) or not success(hero,handle:get()) then return end
        -- The synchronous sound precedes this hero's ReceiveDamage post hook.
        -- A prior beat can be complete before the next bridge poll.
        local beat=math.floor(#j.hits/#j.slots)+1
        if beat~=j.beat then
            if j.pending then
                hero.CanDoJumpCounterAttack=false
                error("another jump during counter agreement")
            end
            j.arm(beat)
            w=receiver(j,hero)
        end
        if w.sound(handle:get(),hero) then j.captured=true end
    end)
    hook(actor,"TryTriggerJumpCounterAttack",function(j,context)
        local hero=context:get()
        local w=receiver(j,hero)
        if w then w.attempt(hero) end
    end)
    hook(actor,"BeginJumpCounterAttackWindow",function(j,context,source)
        local hero=context:get()
        local w=receiver(j,hero)
        if w then w.opened(hero,source:get()) end
    end)
end

local function skillOf(actor)
    if valid(actor.CurrentBattleSkill) then return actor.CurrentBattleSkill end
    local combo=actor.CurrentComboSequence
    if valid(combo) then return combo.LevelSequenceActor end
end

local function start(group,frame,settings,abort)
    local c=frame.combat
    local declared=c.targets
    if #group.hits>0 or declared~=c.heroes or declared=="-" then return end
    local j={slots={},receivers={},windows={},source=c.source.stats,abort=abort,targets=declared,seat=settings.seat,
        owner=(settings.seat<=settings.hosts)==settings.host,round=frame.round,encounter=c.encounter}
    local attacker=c.source.object
    local w=group.windup
    local people={}
    j.people=people
    j.cruler=frame.action:match("^act:BP_EnemyBattle_Cruler_C%.[%w_.]+:Seq%.SEQ_Cruler_JumpAOE:0$")~=nil
    j.hits=group.hits
    j.h,j.g=w.start,w.peer
    if not settings.host then j.h,j.g=j.g,j.h end
    for n in declared:gmatch("%d+") do
        local i=tonumber(n)
        if c.kinds[i]~="p" or c.life[i]~="a" or people[i] then return end
        people[i]=frame.actors[c.ids[i]].object
        table.insert(j.slots,i)
    end
    if #j.slots<2 or #j.slots>3 or c.single~="-" and not people[tonumber(c.single)] then return end
    table.sort(j.slots)
    function j.arm(beat)
        for _,old in pairs(j.windows) do old.cancel() end
        j.beat,j.captured=beat,false
        local function current(key)
            return active==j and not j.closed and j.beat==beat and key==w and group.windup==w and w.phase=="a"
        end
        for i,hero in pairs(people) do
            local window=Jump.bind(w,hero,attacker,frame.skill,current,function() return skillOf(attacker) end)
            j.windows[i]=window
            j.receivers[hero:GetAddress()]=window
        end
    end
    j.arm(1)
    bindHooks()
    assert(not active,"overlapping group jumps")
    group.jump,active=j,j
    return j
end

function Jump.clear(group)
    if group and group.jump and active==group.jump then
        active.closed=true
        active=nil
    end
end

local function allContacts(j,hits)
    local width=#j.slots
    if #hits~=width*j.beat then return end
    local results
    for turn=1,j.beat do
        results={}
        for row=1,width do
            local token=hits[(turn-1)*width+row]
            local code,n=token:match("^([dhpj])(%d+)$")
            local i=tonumber(n)
            if not i or results[i] or not j.windows[i] or turn==j.beat and code=="p" then return end
            results[i]=code
        end
    end
    return results
end

-- The assigned game judges the jump normally. The observer holds just
-- before the tested jump time. One complete native report permits one
-- local attempt per actor. Never replay a dodge as a jump or set HP.
local function playback(j,w,frame,settings,hold,release,clockMs,order)
    if not j.cruler or j.agreed then return end
    local effect=tonumber(frame.action:match("^act:BP_EnemyBattle_Cruler_C%.[%w_.]+:Seq%.SEQ_Cruler_JumpAOE:(%d+)$"))
    assert(effect and effect<=2,"changed Cruler action")
    local o=settings.response
    local code
    if o and o.start==w.start and o.peer==w.peer and o.target==j.targets and
        o.seat==j.seat and o.beat==1 then code=o.code end
    if #j.hits>0 then
        local results=allContacts(j,j.hits)
        if not results then hold() return true end
        local result=results[j.slots[1]]
        assert(result=="j" or result=="h","unrecognized Cruler contact")
        for _,i in ipairs(j.slots) do
            assert(results[i]==result and (result~="j" or j.windows[i].landed()),"mixed Cruler contacts")
        end
        assert(j.owner or j.grant==result,"unapproved Cruler defense")
        -- A fresh, matching counter preparation proves that the owner
        -- saw our reply, even if the intermediate ack coalesced.
        if code~="a" and not (result=="j" and order) then hold() return true end
        j.agreed=true
        release()
        return
    end
    if j.owner or j.pressed or j.grant=="h" then return end
    local ms=clockMs(w.ticket.player)
    if ms<3000 then return end
    assert(ms<3400 and effect<2,"missed Cruler replay gate")
    if not j.grant then
        if code~="j" and code~="h" then hold() return true end
        j.grant=code
        release()
    end
    if j.grant=="h" or ms<3160 then return end
    j.pressed=true
    for n in j.targets:gmatch("%d+") do
        local hero=j.people[tonumber(n)]
        assert(valid(hero) and not enabled(hero.IsJumping),"unexpected local jump")
        hero:TryStartJump({})
        assert(enabled(hero.IsJumping),"Cruler replay refused")
    end
end

function Jump.poll(group,frame,settings,tick,tx,hold,release,abort,clockMs)
    if not settings.campaign or not group.windup or group.windup.phase~="a" then return end
    local j=group.jump or start(group,frame,settings,abort)
    if not j or j.closed or not (j.cruler or j.captured) then return end
    local c=frame.combat
    assert(j==active and j.targets==c.targets and j.targets==c.heroes and j.seat==settings.seat and
        j.encounter==c.encounter and j.round==frame.round,"changed jump group")
    local order=not j.owner and settings.jump
    if order and (not tx.accepts(order.serial) or not tx.current(order.tick,tick,order.tick) or
        order.load~=tonumber(frame.map:match("@(%d+)$")) or order.h~=j.h or order.g~=j.g or
        order.beat~=j.beat) then order=nil end
    if playback(j,group.windup,frame,settings,hold,release,clockMs,order) then return true end
    if not j.captured then return end
    local results=allContacts(j,group.hits)
    if j.pending then
        assert(results and j.action==frame.action,"lost jump confirmation")
        hold()
        return true
    end
    -- Neither the sound nor an early automatic attempt closes a second
    -- character's window. A missing native result grants nothing.
    if not results or tx.pending() then return end
    local wanted={}
    if j.owner then
        for _,i in ipairs(j.slots) do
            if j.windows[i].ready() then table.insert(wanted,i) end
        end
        if #wanted==0 then return end
    else
        if not order then return end
        for n in order.heroes:gmatch("%d+") do table.insert(wanted,tonumber(n)) end
        assert(#wanted>0 and #wanted<=#j.slots)
    end
    for _,i in ipairs(wanted) do
        local window=j.windows[i]
        assert(window and results[i]==(j.cruler and "j" or "d"),"no native jump response")
        if not j.owner then window.accept(group.windup) end
        assert(window.ready(),"jump window expired")
    end
    hold()
    j.pending,j.action=true,frame.action
    local detail=table.concat({j.encounter,j.round,j.h,j.g,j.seat,j.beat,table.concat(wanted,"-")},".")
    tx.request("jump",detail,nil,function()
        assert(active==j and j.pending and not j.closed and allContacts(j,group.hits),"expired jump")
        hold()
        for _,i in ipairs(wanted) do assert(j.windows[i].ready(),"jump counter no longer live") end
        -- One host-verified group decision, with at most one native
        -- invocation per selected hero. Never retry a partial release.
        j.pending=false
        for _,i in ipairs(wanted) do assert(j.windows[i].release(group.windup),"jump declined") end
        for _,window in pairs(j.windows) do window.cancel() end
        j.captured=false
        release()
    end)
    return true
end

return Jump

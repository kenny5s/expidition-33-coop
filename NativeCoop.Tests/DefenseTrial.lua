-- Only staged in a fresh local two-process test at tower trial one or seven.
-- The driver publishes the exact matching choice to both mailboxes.
-- No file supplies an actor, an engine function or a defense result.
local function defenseTrial(config,entry,battle,move,afterFirst)
    local step,controls=entry.step,battle.controls
    local stopped,skipped,enemy,last,proposed,ready
    local function yes(v) return v==true or v==1 end
    local function write(file,text,mode)
        local f=assert(io.open(config.folder..file,mode))
        f:write(text)
        f:close()
    end
    local function log(text) write("defense.txt",text.."\n","a") end
    local function guard(fn,...)
        if stopped then return end
        local ok,err=pcall(fn,...)
        if not ok then
            stopped=true
            log("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,180))
        end
    end
    local function drive(pc,f,settings,tick,tx,waiting)
        if not f or not f.combat or f.mode~="B" or f.round<1 or not settings or
            not settings.campaign or tx.pending() or tx.turnHeld() then return end
        assert(f.map=="Level_Side_CleasTower@1" and f.combat.encounter==1,"different battle")
        local hero=f.action:match("^choose:([%w_.]+):%-:0$")
        if not hero or skipped==f.round or enemy or afterFirst and f.round==1 then return end
        local row=f.actors[hero]
        if not row or yes(row.object["Enemy?"]) then return end
        local key=f.round.." "..hero
        local manager=pc.AC_jRPG_BattleManager
        assert(f.round<=32 and manager.TurnCount==f.round and
            manager.CurrentCharacter:GetAddress()==row.object:GetAddress(),"unexpected skip turn")
        if not yes(manager.CurrentTurn_CanChooseAction) or yes(manager.bIsSkipImpossible) then return end
        if not waiting and settings.approved and tick>settings.approved and tick-settings.approved<=6 then
            if proposed~=key then
                write("choice-ready.txt",key,"wb")
                proposed=key
                log("ready "..key)
            end
            ready=tick
        end
        if proposed~=key or tick-ready>6 then return end
        local file=io.open(config.folder.."choice-skip.txt","rb")
        if not file then return end
        local order=file:read(180)
        file:close()
        if order~=key then return end
        skipped=f.round
        log("skip "..key)
        manager:OnSelectSkip()
    end
    local pressed
    local jumpers,asked,owner,selected, requests
    if move=="j" then
        local module=require("jump")
        local original=module.bind
        module.bind=function(ticket,hero,...)
            local window=original(ticket,hero,...)
            local opened,release=window.opened,window.release
            window.opened=function(who,source)
                opened(who,source)
                local index=selected and selected[who:GetAddress()]
                if not index then return end
                log("window "..index)
                if not owner then return end
                assert(who.CanDoJumpCounterAttack==false or who.CanDoJumpCounterAttack==0,"missed veto")
                who:TryTriggerJumpCounterAttack()
                assert(window.ready(),"manual attempt not retained")
                requests=requests+1
                if requests==#jumpers then
                    asked=true
                    log("counter request "..requests)
                end
            end
            window.release=function(k)
                local result=release(k)
                local index=selected and selected[hero:GetAddress()]
                if index and result then log("released "..index) end
                return result
            end
            return window
        end
    end
    local function monitorSounds()
        local path="/Game/jRPGTemplate/Blueprints/Basics/FL_jRPG_CustomFunctionLibrary.FL_jRPG_CustomFunctionLibrary_C:"
        RegisterHook(path.."PlaySoundEventRowHandle_UI",function(_,handle,context)
            if not selected then return end
            guard(function()
                local who=context:get()
                local id=who and who:IsValid() and selected[who:GetAddress()]
                if not id then return end
                local row=handle:get().RowName:ToString()
                if row==who.SD_JumpSuccess.RowName:ToString() then log("success sound "..id) end
                if row==who.SD_JumpCounter.RowName:ToString() then log("counter sound "..id) end
            end)
        end)
    end
    local lastWindow
    local function jump(f,settings,seq,ms)
        if seq~="SEQ_Cruler_JumpAOE" then return end
        local c=f.combat
        if not c.opening or c.opening.phase~="a" or not c.cue or not c.cue:match("^:g[12]:") then return end
        if not jumpers and ms>=3160 then
            assert(ms<3400 and c.targets~="-" and c.targets==c.heroes,"missing group jump timing or targets")
            local actors={}
            for s in c.targets:gmatch("%d+") do
                local i=tonumber(s)
                assert(c.kinds[i]=="p" and c.life[i]=="a","not a living hero")
                actors[#actors+1]=f.actors[c.ids[i]].object
            end
            assert(#actors>=2 and #actors<=3,"not a group")
            monitorSounds()
            jumpers,selected,requests=actors,{},0
            owner=settings.host==(settings.seat<=settings.hosts)
            for s in c.targets:gmatch("%d+") do
                local hero=f.actors[c.ids[tonumber(s)]].object
                selected[hero:GetAddress()]=s
            end
            if owner then
                log("jump input "..math.floor(ms).." "..c.targets)
                for _,actor in ipairs(actors) do
                    actor:TryStartJump({})
                    assert(yes(actor.IsJumping),"local jump refused")
                end
            end
        end
        if jumpers and not owner and not pressed then
            local ready=true
            for _,hero in ipairs(jumpers) do ready=ready and yes(hero.IsJumping) end
            if ready then
                pressed=true
                log("jump replay "..math.floor(ms).." "..c.targets)
            end
        end
        if jumpers and not asked then
            local state={}
            for _,hero in ipairs(jumpers) do
                local source=hero.JumpAttacker
                local ok=source and source:IsValid() and source:GetAddress()==c.source.object:GetAddress()
                state[#state+1]=(ok and "bound" or "idle")..(yes(hero.CanDoJumpCounterAttack) and "+" or "-")
            end
            local summary=table.concat(state," ")
            if summary~=lastWindow then log("flags "..math.floor(ms).." "..summary) lastWindow=summary end
        end
    end
    local function attempt(f,settings,seq,ms)
        if move=="j" then return jump(f,settings,seq,ms) end
        if pressed or not move or not settings or not settings.campaign or
            not seq then return end
        local due=({SEQ_EnemyAttack5_CloseSide_Luster_1=1420,
            SEQ_LusterMeleeCombo=2033,SEQ_LusterMeleeCombo_Simple=2033})[seq]
        if not due then return end
        local c=f.combat
        if not c.opening or c.opening.phase~="a" or ms<due-115 then return end
        local seat=tonumber((c.cue or ""):match("^:s([123]):%-$"))
        if not seat or settings.host~=(seat<=settings.hosts) then return end
        local index=tonumber(c.single)
        assert(index and c.life[index]=="a" and c.kinds[index]=="p" and
            c.single==c.targets and c.single==c.heroes,"no single living defender")
        assert(ms<due and (move=="p" or move=="d"),"missed test press")
        local hero=f.actors[c.ids[index]].object
        pressed=true
        write("defense-input.txt",string.format("%s %d %s %.3f\n",move,seat,c.single,ms),"wb")
        if move=="p" then hero:TryStartParry({}) else hero:TryStartDodge({}) end
        assert(yes(move=="p" and hero.IsParrying or move=="d" and hero.IsDodging),"test press refused")
    end
    local function clock(actor,tick)
        local combo=actor.CurrentComboSequence
        if not combo or not combo:IsValid() then return end
        local level=combo.LevelSequenceActor
        if not level or not level:IsValid() then return end
        local player=level:GetSequencePlayer()
        if not player or not player:IsValid() or not player:IsPlaying() then return end
        local seq=level:GetSequence():GetFName():ToString()
        local now=player:GetCurrentTime()
        local rate=now.Rate
        local t=now.Time
        local ms=(t.FrameNumber.Value+t.SubFrame)*1000*rate.Denominator/rate.Numerator
        write("defense-clock.txt",string.format("%d %s %.3f %.4f\n",tick,seq,ms,player:GetPlayRate()),"a")
        return seq,ms
    end
    local noClock,firstEnemy,round,admitted
    local function observe(f,tick,settings)
        if not f or f.mode~="B" or not f.combat or afterFirst and enemy and f.round>enemy then return end
        local c=f.combat
        if not c.source or not yes(c.source.object["Enemy?"]) then return end
        if round~=f.round then round,firstEnemy,admitted=f.round,tick,false end
        if c.opening and c.opening.phase=="a" then admitted=true end
        assert(admitted or tick-firstEnemy<160,"enemy did not start an agreed attack")
        if not noClock and (not afterFirst or not enemy or not pressed) and c.opening and c.source.object.CurrentComboSequence then
            local ok,seq,ms=pcall(clock,c.source.object,tick)
            if not ok then
                noClock=true
                write("defense-clock.txt","unavailable "..tostring(seq).."\n","a")
                assert(not move,"missing input clock")
            else
                attempt(f,settings,seq,ms)
            end
        end
        local key=table.concat({f.round,f.action,c.targets,c.heroes,c.single,c.cue or "-",
            c.opening and c.opening.phase or "-",c.events}," ")
        if key~=last then
            last=key
            log("enemy "..tick.." "..key)
        end
        if c.opening and c.opening.phase=="a" and (move~="j" or jumpers) then enemy=f.round end
    end
    entry.step=function(pc,f,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,f,settings,guest,tick,tx)
        if ok then guard(drive,pc,f,settings,tick,tx,waiting) end
        return ok,hint,waiting
    end
    battle.controls=function(frame,settings,controller,tick,instance)
        local result=controls(frame,settings,controller,tick,instance)
        if result~=false then guard(observe,frame,tick,settings) end
        return result
    end
    return function() return enemy~=nil end
end

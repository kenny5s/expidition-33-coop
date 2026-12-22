-- Only staged in a fresh local two-process test at tower trial one.
-- The driver publishes the exact matching choice to both mailboxes.
-- No file supplies an actor, an engine function or a defense result.
local function defenseTrial(config,entry,battle)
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
        if not hero or skipped==f.round or enemy then return end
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
    end
    local noClock
    local function observe(f,tick)
        if not f or f.mode~="B" or not f.combat then return end
        local c=f.combat
        if not c.source or not yes(c.source.object["Enemy?"]) then return end
        if not noClock and c.opening and c.source.object.CurrentComboSequence then
            local ok,err=pcall(clock,c.source.object,tick)
            if not ok then
                noClock=true
                write("defense-clock.txt","unavailable "..tostring(err).."\n","a")
            end
        end
        local key=table.concat({f.round,f.action,c.targets,c.heroes,c.single,c.cue or "-",
            c.opening and c.opening.phase or "-",c.events}," ")
        if key~=last then
            last=key
            log("enemy "..tick.." "..key)
        end
        if c.opening and c.opening.phase=="a" then enemy=f.round end
    end
    entry.step=function(pc,f,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,f,settings,guest,tick,tx)
        if ok then guard(drive,pc,f,settings,tick,tx,waiting) end
        return ok,hint,waiting
    end
    battle.controls=function(frame,settings,controller,tick,instance)
        local result=controls(frame,settings,controller,tick,instance)
        if result~=false then guard(observe,frame,tick) end
        return result
    end
end

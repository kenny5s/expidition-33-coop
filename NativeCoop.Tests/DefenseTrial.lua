-- Only staged in a fresh local two-process test at tower trial one or seven.
-- The driver publishes the exact matching choice to both mailboxes.
-- No file supplies an actor, an engine function or a defense result.
local function defenseTrial(config,entry,battle,move)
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
    local pressed
    local jumpers,asked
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
            jumpers=actors
            log("jump input "..math.floor(ms).." "..c.targets)
            for _,actor in ipairs(actors) do
                actor:TryStartJump({})
                assert(yes(actor.IsJumping),"local jump refused")
            end
        end
        if jumpers and not asked and settings.host==(settings.seat<=settings.hosts) then
            local ready={}
            for _,actor in ipairs(jumpers) do
                local source=actor.JumpAttacker
                if source and source:IsValid() and source:GetAddress()==c.source.object:GetAddress() and
                    not yes(actor.CanDoJumpCounterAttack) then ready[#ready+1]=actor end
            end
            if #ready>=2 and #ready==#jumpers then
                asked=true
                log("counter request "..#ready)
                for _,actor in ipairs(ready) do actor:TryTriggerJumpCounterAttack() end
            end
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
        if not f or f.mode~="B" or not f.combat then return end
        local c=f.combat
        if not c.source or not yes(c.source.object["Enemy?"]) then return end
        if round~=f.round then round,firstEnemy,admitted=f.round,tick,false end
        if c.opening and c.opening.phase=="a" then admitted=true end
        assert(admitted or tick-firstEnemy<160,"enemy did not start an agreed attack")
        if not noClock and c.opening and c.source.object.CurrentComboSequence then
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
end

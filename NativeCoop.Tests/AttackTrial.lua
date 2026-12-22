-- Private test only. Simulate the same menu choice in both games. The
-- host alone confirms. Guest approval and execution use the live bridge.
local function attackTrial(config,entry,recovery,press,guestOwner)
    local step=entry.step
    local since,selected,secondary,done
    local watch,pressed
    local function yes(v) return v==true or v==1 end
    local function record(line)
        local f=assert(io.open(config.folder.."attack.txt","a"))
        f:write(line,"\n")
        f:close()
    end
    -- Only the assigned game presses. The actual Blueprint classifies
    -- the timing. Neither the owner nor the test harness sends a grade.
    local function pressOnce(pc)
        local t=watch
        assert(t and t:IsValid() and t.TrackIndex==0 and t.BattleCharacter:IsValid(),"unexpected QTE")
        local actor=t.BattleCharacter
        assert(pc.AC_jRPG_BattleManager.CurrentCharacter:GetAddress()==actor:GetAddress() and
            yes(t.CanGetInput) and not yes(t.IsQTEInterrupted),"unexpected QTE ownership")
        local phase=t.LastBattleSequenceAction
        if press=="f" then
            assert(phase==1 and not yes(t.IsInSkillComboWindow),"missed anticipation")
        else
            if phase==1 then return end
            assert(phase==2 and yes(t.IsInSkillComboWindow),"missed validity")
            if yes(t:IsInPerfectWindow())~=(press=="p") then return end
        end
        pressed=true
        record("native press in phase "..phase)
        actor["Try Activate Skill Combo"](actor)
    end
    local function drive(pc,f,settings,guest,tick,tx,waiting)
        if not f or f.mode~="B" or not f.combat or tx.pending() or tx.turnHeld() or waiting or
            not settings or not settings.campaign or not settings.approved then return end
        -- Entry runs before Battle.controls attaches a seat to this frame.
        -- The previous observation was admitted by the campaign grant.
        if f.map~="Level_Side_CleasTower@1" or f.combat.encounter~=1 or f.round~=1 or
            f.action~="choose:BP_Verso_Battle2_C.2.Verso:-:0" then return end
        local m=pc.AC_jRPG_BattleManager
        local target=m:GetTargetingManager()
        assert(target and target:IsValid(),"target manager unavailable")
        if not selected then
            since=since or tick
            if tick-since<(guest and 16 or 24) then return end
            assert(not yes(target["TargetingEnabled?"]) or yes(target.IsPretargeting),"unexpected preselection")
            selected=tick
            if recovery then
                local verso=f.actors["BP_Verso_Battle2_C.2.Verso"]
                assert(verso and verso.ap>=3,"insufficient AP")
                record("select skill menu")
                m:SelectAction(5)
            else
                record("select Attack")
                m:SelectAction(1)
            end
            return
        end
        if recovery and not secondary and tick-selected>=6 then
            assert(m.SelectedAction==5,"skill menu unavailable")
            secondary=tick
            record("select PerfectRecovery")
            m:SelectSecondaryAction(FName("PerfectRecovery"))
            return
        end
        if tick-selected>180 then error("native targeting unavailable") end
        if tick-selected<15 or not yes(target["TargetingEnabled?"]) or yes(target.IsPretargeting) or #target.TargetedCharacters==0 then return end
        assert(m.SelectedAction==(recovery and 5 or 1) and
            m.SelectedSecondaryAction:ToString()==(recovery and "PerfectRecovery" or "Attack"),"unexpected targeting skill")
        if recovery and press and press~="m" and guest==guestOwner then
            local path="/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline.BP_BattleSequenceTimeline_C:OnSkillComboWindowPreReached"
            local a,b=RegisterHook(path,function(ctx)
                if not watch then watch=ctx:get() end
            end)
            assert(type(a)=="number" or type(b)=="number","cannot observe prompt")
            record("waiting for "..press.." timing")
        end
        done=true
        if guest then record("guest waiting for target approval") return end
        record("host confirming target")
        target:ConfirmTarget()
    end
    entry.step=function(pc,frame,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,frame,settings,guest,tick,tx)
        if ok and (not done or watch and not pressed) then
            local success,err=pcall(done and pressOnce or drive,pc,frame,settings,guest,tick,tx,waiting)
            if not success then
                done,pressed=true,true
                record("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,200))
            end
        end
        return ok,hint,waiting
    end
end

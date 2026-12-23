-- Private test only. Simulate the same menu choice in both games. The
-- host alone confirms. Guest approval and execution use the live bridge.
local function attackTrial(config,entry,skillName,press,guestOwner,followUp,skipProbe)
    local step=entry.step
    local since,selected,secondary,done
    local watch,pressed
    local queued,executions,handle=nil,0,{}
    local function yes(v) return v==true or v==1 end
    local function record(line)
        local f=assert(io.open(config.folder.."attack.txt","a"))
        f:write(line,"\n")
        f:close()
    end
    -- Read-only probe. Watch the engine's actual queue checks and dispatch
    -- calls, even on builds without reflected map iteration.
    local effect,held
    local function observeKeys(current,tx)
        local path="/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline.BP_BattleSequenceTimeline_C:"
        local function hook(name,fn)
            local x,y=RegisterHook(path..name,function(ctx,...)
                local ok,err=pcall(function(t,...)
                    if t.TrackIndex~=0 or not t.BattleCharacter:IsValid() or
                        t.BattleCharacter:GetAddress()~=current then return end
                    fn(t,...)
                end,ctx:get(),...)
                if not ok then record("probe error "..tostring(err):sub(1,150)) end
            end)
            assert(type(x)=="number" or type(y)=="number","no key observer")
        end
        hook("AddBattleSequenceActionKeyframe",function(t,deadline,key)
            record("add "..key:get().." "..deadline:get())
        end)
        hook("VerifyBattleSequenceActionChange",function(t,key,prior)
            record("queue "..key:get().." "..t.NextBattleSequenceActionTime.." from "..prior:get())
            if key:get()==4 then
                effect={timeline=t,deadline=t.NextBattleSequenceActionTime,count=0}
            end
        end)
        hook("OnBattleSequenceActionReached",function(t,key)
            record("dispatch "..key:get().." "..t.NextBattleSequenceActionTime)
        end)
        hook("OnSkillEffectReached",function(t)
            if effect and t:GetAddress()==effect.timeline:GetAddress() then
                effect.count=effect.count+1
                if tx.gradeHeld() or effect.count~=1 or effect.deadline~=t.NextBattleSequenceActionTime then
                    error("early, duplicate or changed effect")
                end
            end
            record("effect "..t.NextBattleSequenceActionTime)
        end)
    end
    local function sampleKey(tx,tick)
        if not effect or not tx.gradeHeld() then return end
        local t=effect.timeline
        assert(t:IsValid() and t.NextBattleSequenceActionTime==effect.deadline and effect.count==0,
            "key changed during agreement")
        if held then return end
        held=tick
        local present=false
        local readable=pcall(function()
            t.CurrentBattleSequenceTimeline:ForEach(function(k,v)
                if k:get()==effect.deadline then
                    present=v:get().ActionType_7_0B741BF041C3787D2F89AEB5282B2A8B==4
                end
            end)
        end)
        if readable then assert(present,"pending effect absent") end
        record("pending 4 "..effect.deadline.." "..(readable and "map" or "queue").." tick "..tick)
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
    -- Use the actual running skill so ResetCurrentSkill preserves it.
    -- Queue on turn one only. In Auto mode the other branch should
    -- take priority and the same pending script must survive.
    local function stage(pc,f)
        if not f or not f.combat or not f.skill or not f.skill:IsValid() or f.round~=1 then return end
        local m=pc.AC_jRPG_BattleManager
        local a=m.CurrentCharacter
        assert(f.map=="Level_Side_CleasTower@1" and f.combat.encounter==1 and
            a:GetAddress()==f.actors["BP_Verso_Battle2_C.2.Verso"].object:GetAddress() and
            f.skill:GetClass():GetFName():ToString()=="BP_Battle_SkillScript_PerfectRecovery_C","wrong staging actor or skill")
        local stats=a.AC_jRPG_CharacterStats
        assert(not stats.ForcedSkillOnNextTurn or not stats.ForcedSkillOnNextTurn:IsValid(),"already queued")
        queued=f.skill:GetAddress()
        stats:ForceSkillOnNextTurn(f.skill)
        assert(stats.ForcedSkillOnNextTurn:GetAddress()==queued,"queue rejected")
        local auto=followUp=="auto"
        if auto then stats:AddForcedAutoAttack(handle,"PrivateTrial") end
        record("queued current skill for turn two "..followUp)
        local path="/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base.BP_jRPG_Character_Battle_Base_C:"..
            (auto and "ExecuteAttackAction" or "ExecuteSkillScript")
        local x,y=RegisterHook(path,function(ctx,skill)
            if m.TurnCount~=2 or ctx:get():GetAddress()~=a:GetAddress() then return end
            executions=executions+1
            local q=stats.ForcedSkillOnNextTurn
            if executions~=1 or (auto and (not q or q:GetAddress()~=queued)) or
                (not auto and (q and q:IsValid() or skill:get():GetAddress()~=queued)) then
                record("FAIL forced skill count, identity or priority")
            else record("executed once "..followUp) end
        end)
        assert(type(x)=="number" or type(y)=="number","cannot observe forced execution")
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
            if skillName then
                local verso=f.actors["BP_Verso_Battle2_C.2.Verso"]
                assert(verso and verso.ap>=(skillName=="FollowUp" and 5 or 3),"insufficient AP")
                record("select skill menu")
                m:SelectAction(5)
            else
                record("select Attack")
                m:SelectAction(1)
            end
            return
        end
        if skillName and not secondary and tick-selected>=6 then
            assert(m.SelectedAction==5,"skill menu unavailable")
            secondary=tick
            record("select "..skillName)
            m:SelectSecondaryAction(FName(skillName))
            return
        end
        if tick-selected>180 then error("native targeting unavailable") end
        if tick-selected<15 or not yes(target["TargetingEnabled?"]) or yes(target.IsPretargeting) or #target.TargetedCharacters==0 then return end
        assert(m.SelectedAction==(skillName and 5 or 1) and
            m.SelectedSecondaryAction:ToString()==(skillName or "Attack"),"unexpected targeting skill")
        if skillName and followUp=="none" and not skipProbe then observeKeys(m.CurrentCharacter:GetAddress(),tx) end
        if skillName and press and press~="m" and guest==guestOwner then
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
        if ok and effect then
            local success,err=pcall(sampleKey,tx,tick)
            if not success then record("FAIL "..tostring(err):sub(1,150)) end
        end
        if ok and done and followUp and followUp~="none" and not queued then
            local success,err=pcall(stage,pc,frame)
            if not success then
                queued,pressed=true,true
                record("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,200))
            end
        end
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

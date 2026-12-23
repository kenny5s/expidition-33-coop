-- Private fixture only. AttackTrial handles Verso's first turn. Use normal
-- targeting after that, accept the enemy's attacks, then request one reload
-- through the host's F7 callback. Never supply a combat result or a save.
local function completeTrial(config,entry,requestReload,enemyActed)
    local step=entry.step
    local round,ready,selected,confirmed=1
    local panel,continued,closed,returned,reloaded,done
    local function valid(x) return x and x:IsValid() end
    local function yes(x) return x==true or x==1 end
    local function record(line)
        local f=assert(io.open(config.folder.."trial-drive.txt","a"))
        f:write(line,"\n")
        f:close()
    end
    local function drive(pc,f,s,guest,tick,tx,waiting)
        if not f or not s or not s.campaign or tx.pending() or tx.turnHeld() or tx.gradeHeld() then return end
        local approved=s.approved and s.approved<=tick and tick-s.approved<=6
        if f.map=="Level_Side_CleasTower@2" then
            if f.mode=="W" and not guest and reloaded and approved and s.reload==2 then
                done=true
                record("PASS fresh exploration grant")
            end
            return
        end
        if f.map~="Level_Side_CleasTower@1" then return end
        if f.mode=="B" and f.combat and f.round>1 and enemyActed() and not waiting and approved then
            local hero=f.action:match("^choose:([%w_.]+):%-:0$")
            local row=hero and f.actors[hero]
            if not row or yes(row.object["Enemy?"]) then return end
            local m=pc.AC_jRPG_BattleManager
            assert(f.combat.encounter==1 and f.round>=round and f.round<=48 and m.TurnCount==f.round and
                m.CurrentCharacter:GetAddress()==row.object:GetAddress(),"unexpected test turn")
            if f.round~=round then round,ready,selected,confirmed=f.round,tick,nil,false end
            if confirmed or tick-ready<(guest and 16 or 24) or not yes(m.CurrentTurn_CanChooseAction) then return end
            local target=m:GetTargetingManager()
            assert(valid(target),"missing targeting manager")
            if not selected then
                assert(not yes(target["TargetingEnabled?"]) or yes(target.IsPretargeting),"unexpected preselection")
                selected=tick
                record("attack "..round.." "..hero)
                m:SelectAction(1)
                return
            end
            assert(tick-selected<=120,"targeting timeout")
            if tick-selected<15 or not yes(target["TargetingEnabled?"]) or yes(target.IsPretargeting) or
                #target.TargetedCharacters==0 then return end
            assert(m.SelectedAction==1 and m.SelectedSecondaryAction:ToString()=="Attack","different action")
            confirmed=true
            if not guest then
                record("confirm "..round)
                target:ConfirmTarget()
            end
            return
        end
        if not f.outcome or not f.outcome:match("^!1:%d+:[0-9A-F%-]+:1$") then return end
        if f.mode=="V" and f.screen=="result.1" and not continued then
            panel=panel or tick
            if tick-panel<100 then return end
            local w=pc.AC_jRPG_BattleManager.BattleEndScreenReference
            if not valid(w) or not w:IsVisible() then return end
            assert(w:GetClass():GetFName():ToString()=="WBP_HUD_GM_EndBattle_Panel_C","unexpected panel")
            local prompt=w.WBP_GM_PromptGeneric_Continue
            if not valid(prompt) or not prompt:IsVisible() or not prompt:GetIsEnabled() then return end
            continued=true
            record("continue results")
            local event="BndEvt__WBP_HUD_GM_EndBattle_Panel_WBP_GM_PromptGeneric_Continue_K2Node_ComponentBoundEvent_0_OnPressed__DelegateSignature"
            w[event](w,prompt)
        end
        if guest or not continued then return end
        local d=pc.BP_DialogueSystemComponent
        if f.mode=="M" and f.reason=="painting" and not closed and valid(d.ActiveDialogue) and
            yes(d.IsWaitingForDialogInput) and valid(d.DialogueUI) then
            assert(d.ActiveDialogue:GetClass():GetFName():ToString()=="BP_Dialog_Frame_CleasTower_C","unexpected return")
            local box=d.DialogueUI.WBP_DialogueContainer
            if not valid(box) or #box.CurrentChoiceWidgets~=0 then return end
            closed=true
            record("close painting")
            d:OnNextClicked(box.WBP_GM_PromptGeneric_Confirm)
        end
        if f.mode=="W" and not reloaded and s.reload==1 and approved and not d:HasActiveDialogue() then
            returned=returned or tick
            if tick-returned<60 or pc:IsAnyMenuVisible() or pc:IsInBattleBeginTransition() then return end
            reloaded=true
            record("request reload")
            requestReload()
        end
    end
    entry.step=function(pc,f,s,guest,tick,tx)
        local ok,hint,waiting=step(pc,f,s,guest,tick,tx)
        if ok and not done then
            local success,err=pcall(drive,pc,f,s,guest,tick,tx,waiting)
            if not success then
                done=true
                record("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,180))
            end
        end
        return ok,hint,waiting
    end
end

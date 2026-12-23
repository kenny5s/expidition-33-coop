-- Explicit -FirstTrial only. Embedded into a fresh dual-game private
-- launcher after the profile marker check. Trial 7 requires the dedicated Cruler test.
local function firstTrial(config,entry,cruler)
    if config.role~="host" then return end
    local step=entry.step
    local since,opened,advanced,selected,blocked
    local function valid(obj) return obj and obj:IsValid() end
    local function log(s) print("[NativeCoop] encounter test "..s.."\n") end
    local function drive(pc,frame,settings,guest,tick,tx)
        if guest or not settings or not settings.campaign or not tx or tx.pending() or not frame or
            frame.map~="Level_Side_CleasTower@1" or frame.outcome or frame.mode=="B" then return end
        local d=pc.BP_DialogueSystemComponent
        if not opened then
            local stamp=settings.approved
            if frame.mode~="W" or not stamp or stamp>=tick or tick-stamp>6 or
                settings.reload~=1 or d:HasActiveDialogue() then since=nil return end
            local p=frame.pos
            if math.abs(p.X+32359.09)>3 or math.abs(p.Y+4519.29)>3 or math.abs(p.Z-268.90)>3 then
                error("unexpected private checkpoint")
            end
            since=since or tick
            if tick-since<55 or not pc:CanStartBattle() or
                not pc.BP_InteractionSystem:CanPlayerProcessInteraction() then return end
            opened=tick
            log("host native interaction")
            pc.BP_InteractionSystem:UpdateActiveInteraction()
            pc.BP_InteractionSystem:OnInteract()
            return
        end
        if tick-opened>300 then error("no host trial list") end
        if tick-opened<15 or not valid(d.ActiveDialogue) then return end
        assert(d.ActiveDialogue:GetClass():GetFName():ToString()=="BP_Dialog_Frame_CleasTower_C","different dialogue")
        if not valid(d.DialogueUI) then return end
        local box=d.DialogueUI.WBP_DialogueContainer
        if not valid(box) then return end
        local count=#box.CurrentChoiceWidgets
        if count==0 and not advanced and d.IsWaitingForDialogInput then
            advanced=true
            log("host dialogue next")
            d:OnNextClicked(box.WBP_GM_PromptGeneric_Confirm)
        elseif count==26 and frame.reason=="painting" then
            local row
            box.CurrentChoiceWidgets:ForEach(function(i,item) if i==(cruler and 7 or 1) then row=item:get() end end)
            assert(valid(row),"no test row")
            selected=true
            log(cruler and "host seventh of 25" or "host first of 25")
            box:OnChoiceClicked(row)
        end
    end
    entry.step=function(pc,frame,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,frame,settings,guest,tick,tx)
        if ok and not selected and not blocked then
            local success,err=pcall(drive,pc,frame,settings,guest,tick,tx)
            if not success then blocked=true log("stopped "..tostring(err)) end
        end
        return ok,hint,waiting
    end
end

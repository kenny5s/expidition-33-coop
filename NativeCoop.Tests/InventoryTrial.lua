-- Embedded only in the private dual-game test after both marker checks.
local function firstTrial(config,entry)
    local step=entry.step
    local since,opened,menu,selected,moved,done,prior,bound
    local focus,settled,editing,locked
    local function valid(o) return o and o:IsValid() end
    local function record(line)
        if line==prior then return end
        local file=assert(io.open(config.folder.."inventory.txt","a"))
        file:write(line,"\n")
        file:close()
        prior=line
    end
    local function roleTrial(settings,guest,tick)
        assert(settings.availableOnly,"missing host policy")
        local rev=settings.roleRevision or 0
        local expected=({"0000001","0000101","0000201","0000202"})[rev+1]
        assert((settings.heroes or "000000")..settings.seat==expected,"wrong assignments")
        if rev>0 then assert(settings.changed==(rev==3 and 7 or 5),"wrong edited role") end
        local label=require("menu").roleLabel()
        if not label or not label:IsVisible() then record("waiting for role label") return end
        local text=label:GetText():ToString()
        if not text:find("Roles "..rev.." ",1,true) then return end
        local name=text:match("Roles %d+ +(%a+)")
        if not name then return end
        if name=="Gustave" and not text:find("Unavailable",1,true) then error("expected locked Gustave") end
        if name=="Verso" and text:find("Unavailable",1,true) then error("expected available Verso") end
        record("roles "..rev.." "..expected.." "..text:gsub("[\r\n]"," "))
        if rev==3 then return text:find("Party    P2",1,true)~=nil end
        if guest or tick<(editing or 0) then return end
        local target=rev<2 and "Verso" or "Party"
        local inventory=require("inventory")
        local key=target==name and "RightBracket" or "LeftBracket"
        if name=="Gustave" then
            if not locked then
                key="RightBracket"
                locked="pressed"
                record("host tried unavailable Gustave")
            elseif locked=="pressed" then
                assert(rev==0,"unavailable edit accepted")
                locked="checked"
                record("host unavailable edit refused")
            end
        end
        local held=inventory.held
        inventory.held=function(pc,button)
            if button==key then
                inventory.held=held
                return true
            end
            return held(pc,button)
        end
        editing=tick+9
    end
    local function drive(pc,frame,settings,guest,tick,tx)
        if not settings or not settings.campaign or not tx or tx.pending() or not frame or
            frame.map~="Level_Side_CleasTower@1" or frame.outcome then return end
        if not opened and not guest then
            local stamp=settings.approved
            if frame.mode~="W" or not stamp or stamp>=tick or tick-stamp>6 or settings.reload~=1 or
                pc.BP_DialogueSystemComponent:HasActiveDialogue() then since=nil return end
            since=since or tick
            if tick-since<55 then return end
            opened=tick
            record("host open")
            pc:OpenMainMenu()
            return
        end
        if frame.mode~="V" or not frame.screen:match("^inventory%.") then return end
        local scene=pc.GameMenuSceneActor
        if not valid(scene) or not valid(scene.MainMenuUI) then return end
        local container=scene.MainMenuUI.WBP_GM_MainMenuContainer
        if not valid(container) or not valid(container.CurrentActiveWidget) then return end
        local panel=container.CurrentActiveWidget
        local kind=panel:GetClass():GetFName():ToString()
        menu=menu or tick
        local stamp=settings.approved
        local ready=stamp and stamp<tick and tick-stamp<=6
        if kind=="WBP_GM_TeamOverview3D_Page_C" then
            if tick-menu>380 then error("overview or roles timeout") end
            if not focus and (not ready or tick-menu<12 or not roleTrial(settings,guest,tick)) then return end
            if focus and ready then
                assert(settings.roleRevision==3 and settings.seat==2 and settings.heroes=="000020","lost role edit")
                record("PASS inventory "..focus.." returned to overview")
                done=true
            elseif not guest and not selected and ready and tick-menu>=28 then
                selected=tick
                record("enter items")
                container:SetActiveWidgetInSwitcher(1)
            end
            return
        end
        if kind~="WBP_Items_Panel_C" then return end
        local tile=panel.ItemsTileView
        local list=tile:GetListItems()
        if #list<2 then return end
        local target=list[2]:get()
        local id=target:GetItemDefinitionID():ToString()
        local current=frame.screen
        local ack=ready and " approved" or " waiting"
        local inventory=require("inventory")
        local detail,pos,_,widgets,info=inventory.inspect()
        local button=widgets and widgets[2] and widgets[2].BaseButton
        record(current..ack.." "..#list.." target "..id.." "..tostring(info).." focus "..tostring(pos).." button "..tostring(button~=nil))
        if tick-menu>500 then error("highlight timeout "..current.." "..tostring(info)) end
        if not guest and not moved and ready and tick-menu>55 then
            moved=tick
            tile:BP_NavigateToItem(target)
            record("host move")
        elseif not guest and moved and tick-moved>6 and button and pos~=2 then
            button:SetUserFocus(pc)
        end
        if not current:match("^inventory%.1%.row%.%d+%.2%.%d+%.%x+%.1%."..id.."$") or not ready then return end
        if not guest and not moved then return end
        focus=current
        settled=settled or tick
        if not guest and not bound and tick-settled>10 then
            bound=tick
            local read=inventory.held
            inventory.held=function(controller,key)
                local down=read(controller,key)
                if key=="Gamepad_FaceButton_Right" and tick==bound then
                    inventory.held=read
                    record("host back")
                    return true
                end
                return down
            end
        end
    end
    entry.step=function(pc,frame,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,frame,settings,guest,tick,tx)
        if not ok and not done then
            done=true
            record("FAIL screen admission")
        elseif ok and not done then
            local ran,err=pcall(drive,pc,frame,settings,guest,tick,tx)
            if not ran then
                done=true
                record("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,220))
            end
        end
        return ok,hint,waiting
    end
end

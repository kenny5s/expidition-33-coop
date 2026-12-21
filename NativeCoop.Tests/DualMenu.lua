-- Test wrapper only. Never use the ordinary profile or the shared mailbox.
local profiles = {
    {id="HOST_ID",role="host",folder=[[HOST_MAIL\]],keyboard=HOST_KEYS},
    {id="GUEST_ID",role="join",folder=[[GUEST_MAIL\]],keyboard=GUEST_KEYS}
}

-- Confined to the selected test process, after matching its private marker.
-- A menu probe has no lobby to advance pages. Show the current row and
-- return an acknowledgment for each keyboard selection. No gameplay binds.
local function setupKeyboard(config)
    local menu=require("menu")
    local draw,read=menu.draw,menu.read
    local active,focus,chosen
    local probing=TEST_MENU
    local rows=config.role=="host" and {"Player Names","Party Slots","Check Pads","Back"}
        or {"Player Names","Check Pads","Back"}
    local index=1
    if probing then
        local last=0
        menu.read=function(folder)
            local current=read(folder)
            if current then
                local file=active and io.open(config.folder.."navigate.txt","rb")
                if file then
                    local line=file:read(96) or ""
                    file:close()
                    local id,rev,row,mode=line:match("^(%x+) (%d+) ([1234]) (%a+)\n$")
                    row,rev=tonumber(row),tonumber(rev)
                    if id==config.id and id==current.id and rev>last and rows[row] and
                        (mode=="focus" or mode=="select") then
                        index,last,focus=row,rev,true
                        chosen=mode=="select" and rows[index] or nil
                        local f=io.open(config.folder.."keyboard.txt","wb")
                        if f then
                            f:write(chosen and "Selected " or "Focused ",rows[index],"\n")
                            f:close()
                        end
                    end
                end
                current.note=current.note:gsub("\n.*","").."\n"..(chosen and "Selected " or "Up / Down / Enter    ")..rows[index]
            end
            return current
        end
    end
    local owner
    menu.draw=function(world,pc,title,...)
        local ready=draw(world,pc,title,...)
        active=probing and title and ready
        if title and not ready then return ready end
        local id=pc:GetAddress()
        if owner==id and not focus then return ready end
        owner,focus=id,false
        local ok,err=pcall(function()
            local target
            if active then
                for _,o in ipairs(FindAllOf("WBP_MM_MainMenu_C") or {}) do
                    if o:IsValid() and o:GetWorld():GetAddress()==world:GetAddress() then
                        local box=o.TitleScreen.ButtonsBox
                        if box:GetChildrenCount()==8 then target=box:GetChildAt(index+1) end
                        break
                    end
                end
            end
            -- EMouseLockMode.DoNotLock. Keep the cursor visible during clicks.
            local lib=StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
            lib:SetInputMode_GameAndUIEx(pc,target,0,false,false)
            pc.bShowMouseCursor=true
            if target then target:SetUserFocus(pc) end
        end)
        if not ok then print("[NativeCoop] keyboard mode unavailable "..tostring(err).."\n") end
        return ready
    end
end
local function launch(Config)
    if Config.keyboard then setupKeyboard(Config) end
    -- BRIDGE_BODY
end

local pending,done=false,false
-- Let the engine initialize the local player before probing its profile.
local polls=0
LoopAsync(200,function()
    if done then return true end
    polls=polls+1
    if polls<25 then return false end
    if pending then return false end
    pending=true
    ExecuteInGameThread(function()
        pending=false
        if done then return end
        local lib=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        if not lib or not lib:IsValid() then return end
        local saved=lib:GetProjectSavedDirectory()
        if type(saved)~="string" then saved=saved:ToString() end
        for _,profile in ipairs(profiles) do
            local f=io.open(saved.."/NativeCoop-"..profile.id..".marker","rb")
            if f then
                local key=f:read(64)
                f:close()
                if key==profile.id then
                    done=true
                    launch(profile)
                    return
                end
            end
        end
    end)
    return false
end)

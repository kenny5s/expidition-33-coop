-- Test wrapper only. Never use the ordinary profile or the shared mailbox.
local profiles = {
    {id="HOST_ID",role="host",folder=[[HOST_MAIL\]]},
    {id="GUEST_ID",role="join",folder=[[GUEST_MAIL\]]}
}
local function launch(Config)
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

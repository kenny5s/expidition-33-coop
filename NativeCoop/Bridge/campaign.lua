-- This bridge only processes a fresh local launcher's fixed, numbered
-- campaign requests. No strings or paths from the network are executed.
local Campaign={}
local id,role,folder,epoch,slot,phase
local solo=false
local hooked,internal,travelling,worldSeen=false,false,false,false
local stable,previous,checked=0,"",nil
local function valid(o) return o and o:IsValid() end
local function str(value)
    if type(value)=="string" then return value end
    return value:ToString()
end
local function read(path)
    local f=io.open(path,"rb")
    if not f then return "" end
    local data=f:read(128) or ""
    f:close()
    return data
end
local function status(value)
    phase=value
    local line=id.." "..value.." "..epoch.."\n"
    if previous==line then return end
    local f=io.open(folder.."campaign-status.txt","wb")
    if f then f:write(line) f:close() previous=line end
end

local function private(key)
    local lib=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local saved=str(lib:GetProjectSavedDirectory())
    return read(saved.."/NativeCoop-"..key..".marker")==key
end

local function onRequest(context,request)
    if internal or not id or solo or phase~="loaded" then return end
    local ok,match=pcall(function()
        local data=request:get()
        local value=str(data.SlotName_8_25B121D2426F67EB5FBFD692AE35F65A)
        return value=="EXPEDITION_"..slot and context:get().SelectedSlot==slot
    end)
    -- Never report a backup or a different slot as a successful primary load.
    if not ok or not match or role~="host" then status("failed") return end
    worldSeen,stable=false,0
    status("native")
end

function Campaign.reload()
    if id and role=="host" and phase=="loaded" and not travelling then status("reload") end
end

function Campaign.before()
    travelling=true
    if phase=="loading" or phase=="native" then worldSeen=true end
end

function Campaign.after() travelling=false end

function Campaign.poll(current,gi)
    if not current then id=nil return end
    -- Confirm the user directory before opening a socket, even on the guest.
    if current.id~=checked and (current.page=="p1" or current.page=="p2" or current.page=="roomhost" or current.page=="roomjoin") then
        local config=read(current.folder.."campaign.txt")
        if config==current.id.." "..current.role.." probe 0 0\n" then
            local ok,match=pcall(private,current.id)
            local f=io.open(current.folder.."campaign-status.txt","wb")
            if not f then return end
            f:write(current.id,ok and match and " isolated 0\n" or " failed 0\n")
            f:close()
            checked=current.id
        end
    end
    local localPlay=current.page=="campaignsolo" and current.role=="host"
    if current.id~=id then
        if current.page~="campaignhost" and current.page~="campaignjoin" and not localPlay then return end
        id,role,folder=current.id,current.role,current.folder
        solo=localPlay
        epoch,slot,phase,previous=0,nil,"init",""
        stable,worldSeen=0,false
    end
    if current.role~=role or solo~=localPlay or
        (not localPlay and current.page~="campaignhost" and current.page~="campaignjoin") then id=nil return end
    if travelling or not valid(gi) or phase=="failed" then return end
    local line=read(folder.."campaign.txt")
    local key,owner,action,n,s=line:match("^(%x+) (%l+) (%l+) (%d+) (%d)\n$")
    if key~=id or owner~=role then return end
    n,s=tonumber(n),tonumber(s)
    local sm=gi.SaveManager
    if not valid(sm) then return end
    if phase=="init" then
        if not private(id) then status("failed") return end
        if not hooked and not solo then
            local path=sm:GetClass():GetFullName():match("^%S+ (.+)")
            RegisterHook(path..":RequestLoadGame",onRequest)
            hooked=true
        end
        status("isolated")
    end
    if solo and (action~="load" or n~=1 or epoch~=0) then return end
    if slot and s~=slot then return end
    if action=="prepare" and role=="join" and n==epoch+1 and (phase=="isolated" or phase=="loaded") then
        if sm:IsSaveOrLoadInProgress() then return end
        epoch,slot=n,s
        if not private(id) then status("failed") return end
        status("ready")
        return
    end
    if role=="join" then
        if action~="load" or phase~="ready" or n~=epoch then return end
    elseif n~=epoch+1 then return end
    if action=="follow" and role=="host" and phase=="native" then
        epoch=n
        status("loading")
        return
    end
    if action~="load" or (phase~="isolated" and phase~="ready" and phase~="reload") then return end
    if sm:IsSaveOrLoadInProgress() then return end
    epoch,slot,worldSeen,stable=n,s,false,0
    status("loading")
    if not private(id) then status("failed") return end
    internal=true
    local ok,err=pcall(function()
        local helper=StaticFindObject("/Game/Gameplay/Save/BP_FL_SaveGameHelpers.Default__BP_FL_SaveGameHelpers_C")
        assert(valid(helper),"missing save helper")
        sm:LoadSavesContainer()
        sm:SetSelectedSlot(slot)
        assert(sm.SelectedSlot==slot and str(sm:GetSaveNameForSelectedSlot())=="EXPEDITION_"..slot,"slot mismatch")
        helper:ForceLoadLastSave(gi:GetWorld())
    end)
    internal=false
    if not ok then status("failed") print("[NativeCoop] checkpoint error "..tostring(err).."\n") end
end

function Campaign.observe(frame)
    if not id then return end
    if phase=="loading" and not travelling and worldSeen and frame and frame.mode=="W" then
        stable=stable+1
        if stable>=3 then status("loaded") end
    else stable=0 end
    if phase then status(phase) end
end

function Campaign.solo() return id~=nil and solo end
function Campaign.active() return id~=nil and not solo end
-- ForceLoadLastSave can return while the old title widgets and world
-- are being torn down. They are not safe to sample just because no
-- LoadMap pre-hook has fired yet. Only the post-hook ends this interval.
function Campaign.waitingForWorld()
    return id~=nil and (phase=="loading" or phase=="native") and (not worldSeen or travelling)
end
function Campaign.ready() return id==nil or phase=="loaded" end
function Campaign.failed() if id then status("failed") end end
return Campaign

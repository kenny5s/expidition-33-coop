-- Simulated reflected save manager. The marker lives only in the test UserDir.
local files={}
local function read(path) return files[path] end
io={open=function(path,mode)
    if mode=="wb" then
        return {write=function(_,...) files[path]=table.concat({...}) end, close=function() end}
    end
    if files[path] then return {read=function() return files[path] end, close=function() end} end
end}

local valid=function() return true end
local sm={IsValid=valid,SelectedSlot=0}
function sm:GetClass() return {GetFullName=function() return "Class /Test/Manager" end} end
function sm:LoadSavesContainer() refreshed=true end
function sm:IsSaveOrLoadInProgress() return busy end
function sm:SetSelectedSlot(n) self.SelectedSlot=n end
function sm:GetSaveNameForSelectedSlot() return "EXPEDITION_"..self.SelectedSlot end
local gi={IsValid=valid,SaveManager=sm,GetWorld=function() return "localworld" end}
local hook
function RegisterHook(name,cb) assert(name=="/Test/Manager:RequestLoadGame") hook=cb end
local function request(slot)
    local data={SlotName_8_25B121D2426F67EB5FBFD692AE35F65A=slot}
    hook({get=function() return sm end},{get=function() return data end})
end
calls=0
function StaticFindObject(name)
    if name=="/Script/Engine.Default__KismetSystemLibrary" then return {GetProjectSavedDirectory=function() return "private" end} end
    assert(name=="/Game/Gameplay/Save/BP_FL_SaveGameHelpers.Default__BP_FL_SaveGameHelpers_C")
    return {IsValid=valid,ForceLoadLastSave=function(_,world)
        assert(world=="localworld" and refreshed)
        if hook then request(sm:GetSaveNameForSelectedSlot()) end
        calls=calls+1
    end}
end
local id=string.rep("a",32)
local current={id=id,role=role,folder="",page=role=="host" and "p1" or "p2"}
function stepCampaign(launcher,page,command)
    current.id,current.page=launcher,page
    files["private/NativeCoop-"..launcher..".marker"]=launcher
    files["campaign.txt"]=command
    campaign.poll(current,gi)
    return files["campaign-status.txt"]
end
function enterWorld()
    campaign.before()
    campaign.after()
    for i=1,3 do campaign.observe({mode="W"}) end
end
local function order(action,n)
    files["campaign.txt"]=id.." "..role.." "..action.." "..n.." "..(n==0 and 0 or 3).."\n"
    campaign.poll(current,gi)
end
local function expect(msg)
    assert(files["campaign-status.txt"]==id.." "..msg.."\n",files["campaign-status.txt"])
end
function testCampaign(allowed)
    campaign.poll(current,gi) -- order not yet published or briefly locked
    assert(not files["campaign-status.txt"] and calls==0)
    if allowed then files["private/NativeCoop-"..id..".marker"]=id end
    order("probe",0)
    expect(allowed and "isolated 0" or "failed 0")
    current.page=role=="host" and "campaignhost" or "campaignjoin"
    order("probe",0)
    if not allowed then
        order("load",1)
        expect("failed 0")
        assert(calls==0)
        return
    end
    busy=true
    order("load",1)
    assert(calls==0)
    busy=false
    if role=="join" then
        order("load",1)
        assert(calls==0)
        order("prepare",1)
        expect("ready 1")
    end
    order("load",1)
    order("load",1)
    assert(calls==1 and sm.SelectedSlot==3)
    local function complete(n)
        assert(campaign.waitingForWorld())
        for i=1,5 do campaign.observe({mode="W"}) end
        expect("loading "..n)
        campaign.before()
        campaign.observe({mode="M"})
        assert(campaign.waitingForWorld())
        campaign.after()
        assert(not campaign.waitingForWorld() and not campaign.ready())
        for i=1,3 do campaign.observe({mode="W"}) end
        expect("loaded "..n)
    end
    complete(1)
    campaign.reload()
    expect(role=="host" and "reload 1" or "loaded 1")
    if role=="join" then order("prepare",2) end
    order("load",2)
    assert(calls==2)
    complete(2)
    if role=="host" then
        request("EXPEDITION_3")
        expect("native 2")
        order("follow",3)
        assert(calls==2)
        complete(3)
        request("EXPEDITION_4")
        expect("failed 3")
    else
        order("follow",3)
        assert(calls==2)
        expect("loaded 2")
    end
end

function testPrivateSolo(mismatch)
    current.page="campaignsolo"
    files["private/NativeCoop-"..id..".marker"]=id
    order("probe",0)
    expect("isolated 0")
    assert(campaign.solo() and not campaign.active() and not hook)
    if mismatch then
        function sm:GetSaveNameForSelectedSlot() return "EXPEDITION_4" end
    end
    order("load",1)
    if mismatch then
        expect("failed 1")
        assert(calls==0)
        return
    end
    expect("loading 1")
    enterWorld()
    expect("loaded 1")
    order("load",1)
    order("load",2)
    assert(calls==1 and not hook and not campaign.active())
end

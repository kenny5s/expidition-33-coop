-- Only the native Items page of a private campaign. The guest receives a
-- local ordinal. Both connections compare the actual highlighted entry.
local Items={}
local active,bound
local function valid(o) return o and o:IsValid() end
local function same(a,b) return valid(a) and valid(b) and a:GetAddress()==b:GetAddress() end
local function class(o) return o:GetClass():GetFName():ToString() end
local function yes(v) return v==true or v==1 end
local function guard(s,button)
    if not valid(button) or not yes(button:GetIsEnabled()) then return end
    local id=button:GetAddress()
    if yes(button:IsInteractionEnabled()) then
        button:SetIsInteractionEnabled(false)
        s.locks[id]=button
    end
end
function Items.clear(r)
    local s=r.items
    if not s then return end
    if active==s then active=nil end
    r.items=nil
    for _,button in pairs(s.locks) do
        if valid(button) and not yes(button:IsInteractionEnabled()) then button:SetIsInteractionEnabled(true) end
    end
end

local function bind()
    if bound then return end
    local root="/Game/UI/Widgets/InGame_Menu/Items/"
    local row=root.."WBP_Inventory_Item_Row.WBP_Inventory_Item_Row_C:OnListItemObjectSet"
    if not valid(StaticFindObject(row)) then return end
    local a,b=RegisterHook(row,function(ctx,object)
        local s=active
        if not s then return end
        local ok,err=pcall(function()
            local w,v=ctx:get(),object:get()
            if valid(w) and valid(v) then
                s.widgets[w:GetAddress()]={widget=w,item=v}
                guard(s,w.BaseButton)
            end
        end)
        if not ok then s.error=tostring(err) end
    end)
    bound=type(a)=="number" or type(b)=="number"
end

-- Check focus on an instantiated button, never on TileView's cached selection.
-- The same row widget can be recycled while scrolling.
local function rows(s,normalize)
    local tile=s.panel.ItemsTileView
    local list=tile:GetListItems()
    local count=#list
    assert(count<=4096,"oversized inventory")
    local byAddress,values,ids={},{},{}
    for i=1,count do
        local v=list[i]:get()
        if not valid(v) then return nil,nil,nil,nil,"unavailable item" end
        local id=v:GetItemDefinitionID():ToString()
        if id=="None" or #id==0 or #id>80 then return nil,nil,nil,nil,"missing definition "..i end
        if not id:match("^[%w_%-]+$") or id:match("^encoded_") then
            id="encoded_"..id:gsub("[^%w%-]",function(b) return string.format("_%02X",b:byte()) end)
            assert(#id<=80,"long inventory identity")
        end
        assert(not byAddress[v:GetAddress()],"ambiguous inventory item")
        byAddress[v:GetAddress()]=i
        ids[i],values[i]=id,v
    end
    -- This list comes from local game objects. Equal sort keys in the
    -- default view can give two different orders after an identical load.
    -- Canonicalize the initial view only. Later filters and reorders must
    -- still pass the same ordered-list check before a click.
    if normalize and not s.sorted and count>0 then
        local order={}
        for i=1,count do order[i]=i end
        table.sort(order,function(a,b) return ids[a]<ids[b] or ids[a]==ids[b] and a<b end)
        s.sorted=true
        for i=1,count do
            if order[i]~=i then
                s.widgets={}
                tile:ClearListItems()
                for _,source in ipairs(order) do tile:AddItem(values[source]) end
                tile:RegenerateAllEntries()
                return nil,nil,nil,nil,"initial sort"
            end
        end
    end
    local buttons,focus={},nil
    for addr,row in pairs(s.widgets) do
        if not valid(row.widget) or not valid(row.item) then s.widgets[addr]=nil
        else
            local i=byAddress[row.item:GetAddress()]
            local b=row.widget.BaseButton
            if i and valid(b) and yes(b:IsVisible()) then
                guard(s,b)
                buttons[i]=row.widget
                if yes(b:HasAnyUserFocus()) then
                    assert(not focus,"ambiguous inventory focus")
                    focus=i
                end
            end
        end
    end
    local bytes=table.concat(ids,"|")
    local x,y=0,0
    for i=1,#bytes do
        local b=bytes:byte(i)
        x,y=(x*257+b)%4294967296,(y*65599+b)%4294967296
    end
    local detail
    if focus then
        detail=string.format("%d.%d.%08X%08X.%d.%s",focus,count,x,y,
            yes(buttons[focus].BaseButton:GetIsEnabled()) and 1 or 0,ids[focus])
    end
    return detail,focus,values,buttons,"list "..string.format("%08X%08X",x,y)
end

function Items.inspect()
    if not active or not valid(active.panel) then return end
    return rows(active)
end

local function check(s,expected)
    assert(s==active and valid(s.container) and same(s.container.CurrentActiveWidget,s.panel) and not s.error,
        "inventory panel changed")
    local detail,i,_,widgets=rows(s)
    assert(detail and expected==detail,"inventory selection changed")
    return widgets[i]
end

local function action(r,s,key)
    local detail=s.detail
    local kind=key=="b" and "back." or "edit."
    r.tx.request("menu",kind..s.committed:sub(13),function() check(s,detail) end,function()
        local row=check(s,detail)
        if key=="b" then
            s.container:SetActiveWidgetInSwitcher(0)
        else
            assert(yes(row.BaseButton:GetIsEnabled()),"item no longer available")
            s.panel:OnInventoryItemClicked(row)
        end
    end)
end

-- Suppress the ordinary click path. Re-enter the local panel only on v.
-- An input edge observed while waiting is consumed, never queued for later.
function Items.press(r,key)
    local s=r.items
    if r.guest or not s or not s.granted or r.tx.pending() or not s.detail or
        (key~="b" and key~="e") or key=="e" and not s.detail:match("%.1%.[^.]+$") then return end
    check(s,s.detail)
    s.granted=false
    action(r,s,key)
    return true
end

function Items.held(pc,name) return yes(pc:IsInputKeyDown({KeyName=FName(name)})) end
local function poll(r,s,pc)
    local function held(name) return Items.held(pc,name) end
    local key=held("Escape") or held("Gamepad_FaceButton_Right")
    key=key and "b" or (held("Enter") or held("Gamepad_FaceButton_Bottom")) and "e" or false
    if key and s.last==false then Items.press(r,key) end
    s.last=key
end

local function navigate(s,pc,tick,values,widgets,index)
    if not values or not values[index] or tick<(s.retry or 0) then return end
    s.retry=tick+3
    local widget=widgets[index]
    if widget then
        -- Navigating the tile after a focus request can clear the same
        -- button on the next Slate frame. Scroll only to spawn a missing row.
        widget.BaseButton:SetUserFocus(pc)
    else
        s.panel.ItemsTileView:BP_NavigateToItem(values[index])
    end
end

local roles={"Gustave","Maelle","Lune","Sciel","Verso","Monoco","Party"}
-- TeamOverview3D.LoadCharacters clears and repopulates this grid with
-- the available team, including reserves. Never carry a card across ticks.
local function available(panel)
    local grid=panel.CharacterStatusGrid
    if not valid(grid) then return end
    local n=grid:GetChildrenCount()
    if n<1 or n>6 then return end
    local seen={}
    for i=0,n-1 do
        local card=grid:GetChildAt(i)
        if not valid(card) or class(card)~="WBP_TeamCard_CharacterStatus_C" then return end
        local data=card.CharacterData
        if not valid(data) then return end
        local name=data.HardcodedNameID:ToString()
        if not name or name=="" or name=="None" or seen[name] then return end
        seen[name]=true
    end
    return seen
end

local function overview(r,s,pc,panel,settings,tick)
    if not settings or not settings.campaign or settings.fixedRoom or not settings.names or not settings.slots then return end
    local edit=settings.edit
    local rev=settings.roleRevision or 0
    local prior=(settings.heroes or "000000")..settings.seat
    local function allowed(i)
        if not settings.availableOnly or i==7 then return true end
        local ok,list=pcall(available,panel)
        return ok and list and list[roles[i]]==true
    end
    local index
    if not r.guest then
        -- The first sample only arms the edge detector. Consume both edges
        -- even during a pending edit. A held key cannot change a second role.
        local select=Items.held(pc,"LeftBracket") or Items.held(pc,"Gamepad_LeftThumbstick")
        local change=Items.held(pc,"RightBracket") or Items.held(pc,"Gamepad_RightThumbstick")
        local ready=not r.tx.pending() and s.roleReady and settings.approved and
            settings.approved<tick and tick-settings.approved<=6
        s.role=s.role or 1
        if ready then
            if select and not change then s.role=s.role%7+1
            elseif change and not select then index=s.role end
        end
        s.roleReady=not select and not change
    elseif r.tx.exitOffered(edit,tick) and edit.revision==rev+1 and edit.prior==prior then
        index=edit.index
    end
    if index and allowed(index) then
        local function check()
            assert(active==s and same(s.container.CurrentActiveWidget,panel) and allowed(index),"role unavailable or left editor")
        end
        r.tx.request("menu","roles."..(rev+1).."."..prior.."."..index,check,check)
    end
    local selected=r.guest and (settings.changed or 1) or s.role
    local seat=tonumber(prior:sub(selected,selected))
    local tag="P"..seat
    local name=seat==0 and (selected==7 and "Individual" or "Follow slot") or
        (settings.names[seat]==tag and tag or tag.." "..settings.names[seat])
    if seat==2 and settings.sharedName then name=settings.sharedName end
    local action=r.tx.pending() and "Waiting for agreement" or (r.guest and "Host edits roles" or
        "L3 or [  Next     R3 or ]  Change")
    if not allowed(selected) then
        name="Unavailable"
        action=r.guest and "Available only" or "Available only     L3 or [  Next"
    end
    r.roleHint="Roles "..rev.."    "..roles[selected].."    "..name.."\n"..action
end

function Items.step(r,pc,c,frame,settings,tick)
    if not valid(c) or not valid(c.CurrentActiveWidget) then return end
    if not r.items or not same(c,r.items.container) then
        Items.clear(r)
        active={container=c,widgets={},locks={}}
        r.items=active
    end
    local s=r.items
    assert(not s.error,s.error)
    bind()
    local panel=c.CurrentActiveWidget
    local kind=class(panel)
    local offer=settings and settings.inventory
    if not r.guest or not r.tx.exitOffered(offer,tick) then offer=nil end
    if kind=="WBP_GM_TeamOverview3D_Page_C" then
        if s.entered and not r.tx.pending() then
            Items.clear(r)
            return
        end
        if r.guest then guard(s,panel.InventoryButton) end
        overview(r,s,pc,panel,settings,tick)
        if offer and offer.op=="i" then
            r.tx.request("menu","items",function()
                assert(active==s and same(c.CurrentActiveWidget,panel),"inventory overview changed")
                c:SetActiveWidgetInSwitcher(1)
                s.entered=true
            end)
        end
        return
    end
    if kind~="WBP_Items_Panel_C" then Items.clear(r) return end
    s.panel=panel
    frame.screen="inventory.1.items"
    guard(s,panel.WBP_CommonBoundActionButton_Back)
    guard(s,panel.WBP_CommonBoundActionButton_Edit)
    if not s.entered then
        if not r.tx.pending() and (not r.guest or offer and offer.op=="i") then
            r.tx.request("menu","items",function()
                assert(active==s and same(c.CurrentActiveWidget,panel),"inventory entry changed")
                s.entered=true
            end)
        end
        return
    end
    local detail,i,values,widgets=rows(s,true)
    if s.detail and s.detail==detail then frame.screen=s.committed end
    if r.tx.pending() then return end
    if not r.guest and not detail and not s.detail and widgets and widgets[1] and not s.initialFocus then
        widgets[1].BaseButton:SetUserFocus(pc)
        s.initialFocus=true
        return
    end
    if r.guest then
        if not offer then
            if s.index and s.index~=i and r.itemRevision==s.revision then
                navigate(s,pc,tick,values,widgets,s.index)
            end
            return
        end
        if offer.op=="b" or offer.op=="e" then
            if s.committed and frame.screen==s.committed and offer.revision==s.revision and i==offer.index and
                (offer.op=="b" or detail:match("%.1%.[^.]+$")) then action(r,s,offer.op) end
            return
        end
        if offer.op~="r" or offer.revision~=(r.itemRevision or 0)+1 or not values or not values[offer.index] then return end
        if i~=offer.index then
            navigate(s,pc,tick,values,widgets,offer.index)
            return
        end
    elseif s.detail and frame.screen==s.committed then
        poll(r,s,pc)
        return
    elseif not detail then return
    elseif detail~=s.candidate then
        s.candidate=detail
        return
    end
    if not detail then return end
    local rev=(r.itemRevision or 0)+1
    local key="row."..rev.."."..detail
    s.index,s.last=i,nil
    s.detail,s.candidate,s.revision,s.committed=detail,nil,rev,"inventory.1."..key
    frame.screen=s.committed
    r.tx.request("menu",key,function() check(s,detail) end,function()
        check(s,detail)
        s.retry=nil
        r.itemRevision=rev
    end)
end
return Items

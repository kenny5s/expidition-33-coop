-- Minimal CommonUI stand-ins. Exercise the shipped Lua page changes, press
-- and release hooks and the actual companion mailbox without using Steam.
local n = 20
local function yes() return true end
local function noop() end
local function widget()
    n=n+1
    local w=object(n,"Widget")
    w.GetClass=function() return {GetFullName=function() return "Class /Test/Button" end} end
    w.GetVisibility=function() return 0 end
    w.SetVisibility=function(self,value) self.hidden=value==1 end
    w.IsVisible=function(self) return not self.hidden end
    w.GetIsEnabled=yes
    w.IsHovered=yes
    w.IsA=yes
    w.ButtonContent=w
    w.AddChild=noop
    w.AddChildToOverlay=function(self,child) self.heading=child return widget() end
    w.SetHorizontalAlignment=noop
    w.SetVerticalAlignment=noop
    w.SetShadowOffset=noop
    w.SetShadowColorAndOpacity=noop
    w.SetText=noop
    w.SetPadding=noop
    w.SetUserFocus=noop
    w.SetRenderOpacity=function(self,value) self.opacity=value end
    w.UpdateText=noop
    return w
end

local callbacks, rows, headings={},{},{}
function verifyRow(index,label,opacity)
    assert(headings[index].ContentText==label and rows[index].opacity==opacity,label)
end
function RegisterHook(path,cb) callbacks[path]=cb end
function FText(s) return s end
function StaticConstructObject() return widget() end
function StaticFindObject()
    return {Create=function()
        local w=widget()
        if #rows==#headings then table.insert(rows,w) else table.insert(headings,w) end
        return w
    end}
end
local title = {IsValid=yes,ButtonsBox=widget(),ContinueButton=widget(),NewGameButton=widget(),SettingsButton=widget(),
    SettingsText=widget(),QuitButton=widget()}
local root=widget()
root.TitleScreen=title
root.WidgetTree={RootWidget=widget()}
function FindAllOf(class) assert(class=="WBP_MM_MainMenu_C") return {root} end
title.ButtonsBox.GetChildrenCount=function() return 4 end
title.ButtonsBox.GetChildAt=function(_,index) return index==2 and title.SettingsButton or title.QuitButton end
title.ButtonsBox.RemoveChild=noop
title.ButtonsBox.AddChildToVerticalBox=widget

function clickRow(page, index, label)
    lobby="1000 "..launchId.." "..ack.." "..page.." idle -\n"
    assert(menu.read("").page==page)
    menu.draw(world,pc,true,20)
    local button=rows[index]
    assert(not button.hidden and headings[index].ContentText==label, label)
    local context={get=function() return button end}
    choice=nil
    callbacks["/Test/Button:BP_OnPressed"](context)
    callbacks["/Test/Button:BP_OnReleased"](context)
    return choice
end

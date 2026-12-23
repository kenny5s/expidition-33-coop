-- Buttons live in the title screen's own vertical box. No process outside
-- the game draws this UI. Only a fresh local launcher can receive actions.
local Menu = {}
local pages = {
    home={{"Singleplayer","single"},{"Multiplayer","multi"}},
    single={{"Back","back"}},
    campaignsolo={},
    main={{"Host","host"},{"Join","join"},{"Controllers and Rooms","controllers"},{"Back","back"}},
    pads={{"Host Room","room"},{"Guest Setup","join"},{"Share Reactions","shared"},{"Back","back"}},
    rooms={{"Change PC Count","size"},{"Change Layout","ports"},{"Next","reserve"},{"Back","back"}},
    roomhost={{"Open Room","open"},{"Names and Roles","roomoptions"},{"Passphrase","password"},{"Back","back"}},
    roomoptions={{"Player Names","players"},{"Next Role","nextrole"},{"Change Owner","nextowner"},{"Back","back"}},
    roomjoin={{"Connect","connect"},{"Player Names","players"},{"Passphrase","password"},{"Back","back"}},
    shared={{"Host P1 and P2","sharehost"},{"Guest P2 and P3","shareguest"},{"Back","back"}},
    layout={{"Host 1   Guest 1","pair"},{"Host 2   Guest 1","twohost"},{"Host 1   Guest 2","twoguest"},{"Back","back"}},
    invite={{"Paste Invite","paste"},{"Back","back"}},
    p1={{"Open Lobby","open"},{"Players","players"},{"Group Defense","defense"},{"Back","back"}},
    players={{"Player Names","names"},{"Party Slots","slots"},{"Character Roles","heroes"},{"Back","back"}},
    heroes={{"Next Character","nextHero"},{"Change Controller","nextPad"},{"Role Options","policy"},{"Back","back"}},
    policy={{"Toggle Available Only","restrict"},{"Check Pads","test"},{"Back","back"}},
    guests={{"Player Names","names"},{"Check Pads","test"},{"Back","back"}},
    names={{"First Local Pad","local1"},{"Second Local Pad","local2"},{"Lobby Name","title"},{"Back","back"}},
    slots={{"Cycle Slot 1","slot1"},{"Cycle Slot 2","slot2"},{"Cycle Slot 3","slot3"},{"Back","back"}},
    edit={{"Controller Keypad","keys"},{"Paste Name","pasteName"},{"Save Name","save"},{"Cancel","back"}},
    keys={{"A - I","range0"},{"J - R","range1"},{"S - Z and Space","range2"},{"Edit or Done","more"}},
    more={{"Delete Letter","erase"},{"Clear Name","clear"},{"More Letters","keys"},{"Done","done"}},
    defense={{"One Defender","one"},{"Individual","individual"},{"Back","back"}},
    duo={{"Player 1","seat1"},{"Player 2","seat2"},{"Back","back"}},
    trio={{"Player 1","seat1"},{"Player 2","seat2"},{"Player 3","seat3"},{"Back","back"}},
    p2={{"Connect","connect"},{"Players","players"},{"Paste Invite","paste"},{"Back","back"}},
    listen={{"Copy Invite","copy"},{"Check Pads","test"},{"Close Lobby","back"}},
    dial={{"Cancel","back"}},
    paired={{"Disconnect","back"}},
    campaignhost={{"Disconnect","back"}},
    campaignjoin={{"Disconnect","back"}}
}
for n=0,8 do
    local range="range"..math.floor(n/3)
    local key="set"..n
    local letters=("ABCDEFGHIJKLMNOPQRSTUVWXYZ "):sub(3*n+1,3*n+3)
    pages[range]=pages[range] or {[4]={"Back","back"}}
    pages[range][n%3+1]={n==8 and "Y Z Space" or letters,key}
    pages[key]={[4]={"Back","back"}}
    for k=0,2 do
        local letter=letters:sub(k+1,k+1)
        pages[key][k+1]={letter==" " and "Space" or letter,"key"..k}
    end
end
local active, view, hooked, pressed, lastPage, roleView
local function valid(o) return o and o:IsValid() end

function Menu.read(folder)
    local f=io.open(folder.."lobby.txt","rb")
    if f then
        local line=f:read(1536) or ""
        f:close()
        local time,id,ack,page,role,note=line:match("^(%d+) (%x+) (%d+) (%w+) (%l+) ([^\r\n]+)\n$")
        if time and #id==32 and pages[page] and (role=="host" or role=="join" or role=="idle")
            and (page~="paired" or role~="idle") and math.abs(os.time()-tonumber(time))<=2 then
            local seat,hosts,total,delay,text=note:match("^D([0-3])%.([12])%.([23])%.(%d+) (.+)$")
            local defense
            if seat and tonumber(seat)<=tonumber(total) and hosts<total and tonumber(delay)<=120 then
                local localSeat=(tonumber(seat)<=tonumber(hosts))==(role=="host")
                defense={seat=tonumber(seat),delay=localSeat and 0 or tonumber(delay),
                    hosts=tonumber(hosts),total=tonumber(total),host=role=="host",lead=tonumber(delay)}
                note=text
                if text:sub(1,2)=="F " then
                    if not ((page=="campaignhost" and role=="host") or (page=="campaignjoin" and role=="join"))
                        or text:sub(3,3)~="R" then return nil end
                    defense.freeze=true
                    text=text:sub(3)
                end
                if text:sub(1,1)=="S" then
                    local seed,tail=text:match("^S([0-9A-F]+) ([XOCPLETUIWRJKQNBYZ].+)$")
                    if not seed or #seed~=8 then return nil end
                    defense.seed=tonumber(seed,16)
                    text=tail
                    defense.campaign=page=="campaignhost" or page=="campaignjoin"
                    if text:sub(1,1)=="X" then
                        local id,stamp,op,rest=text:match("^X([1-9]%d*)%.([1-9]%d*)%.([cdvr]) ([OCETW].+)$")
                        if not defense.campaign or not id or #id>10 or #stamp>10 or
                            (page=="campaignhost")~=(role=="host") or role=="idle" or
                            op=="c" and role~="host" or op=="d" and role~="join" then return nil end
                        defense.command={serial=tonumber(id),tick=tonumber(stamp),op=op}
                        text=rest
                    end
                    if text:match("^[OCPLETUJKQNYZ]") then
                        local host=page=="campaignhost" and role=="host"
                        if not host and (page~="campaignjoin" or role~="join") then return nil end
                        if text:match("^[OCL]") then
                            local action,load,rev,rest=text:match("^([OCL])(%d+)%.(%d+) (W.+)$")
                            if not load or host~=(action=="L") or #load>10 or #rev>10 or
                                tonumber(load)==0 or tonumber(rev)==0 then return nil end
                            if host then defense.reload,defense.approved=tonumber(load),tonumber(rev)
                            else defense.toggle={open=action=="O",load=tonumber(load),revision=tonumber(rev)} end
                            text=rest
                        elseif text:sub(1,1)=="Z" then
                            local load,serial,stamp,rev,prior,index,rest=text:match(
                                "^Z([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([0-3]+)%.([1-7]) (W0%.0%.0 R.+)$")
                            if host or not load or #load>10 or #serial>10 or #stamp>10 or #rev>10 or
                                #prior~=7 or prior:find("3") and defense.total<3 then return nil end
                            defense.edit={load=tonumber(load),serial=tonumber(serial),tick=tonumber(stamp),
                                revision=tonumber(rev),prior=prior,index=tonumber(index)}
                            text=rest
                        elseif text:sub(1,1)=="N" then
                            local load,serial,stamp,op,rev,index,rest=text:match(
                                "^N([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([irbe])%.(%d+)%.(%d+) (W.+)$")
                            if host or not load or #load>10 or #serial>10 or #stamp>10 or #rev>10 or #index>4
                                or tonumber(index)>4096 or (op=="i" and (rev~="0" or index~="0"))
                                or (op~="i" and (rev:sub(1,1)=="0" or index:sub(1,1)=="0")) then return nil end
                            defense.inventory={load=tonumber(load),serial=tonumber(serial),tick=tonumber(stamp),
                                op=op,revision=tonumber(rev),index=tonumber(index)}
                            text=rest
                        elseif text:match("^[JK]") then
                            local kind,load,serial,stamp,rest=text:match("^([JK])([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*) (W.+)$")
                            if host or not load or #load>10 or #serial>10 or #stamp>10 then return nil end
                            defense[kind=="J" and "interact" or "pick"]={load=tonumber(load),serial=tonumber(serial),tick=tonumber(stamp)}
                            text=rest
                        elseif text:sub(1,1)=="Y" then
                            local load,serial,stamp,h,g,beat,heroes,rest=text:match(
                                "^Y([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([%d%-]+) (W0%.0%.0 R.+)$")
                            if not load or #load>10 or #serial>10 or #stamp>10 or #h>10 or #g>10 or
                                #heroes>8 or tonumber(beat)>64 or localSeat or defense.seat==0 then return nil end
                            local prior,count=0,0
                            for actor in (heroes.."-"):gmatch("(%d*)%-") do
                                local n=tonumber(actor)
                                if not n or tostring(n)~=actor or n<=prior or n>32 then return nil end
                                prior,count=n,count+1
                            end
                            if count<1 or count>3 then return nil end
                            defense.jump={load=tonumber(load),serial=tonumber(serial),tick=tonumber(stamp),
                                h=tonumber(h),g=tonumber(g),beat=tonumber(beat),heroes=heroes}
                            text=rest
                        elseif text:sub(1,1)=="Q" then
                            local load,serial,stamp,h,g,n,code,track,rest=text:match(
                                "^Q([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([1-9]%d*)%.([psfm])(%d+) (W.+)$")
                            if not load or #load>10 or #serial>10 or #stamp>10 or #h>10 or #g>10 or
                                tonumber(n)>128 or tonumber(track)>255 or tostring(tonumber(track))~=track then return nil end
                            defense.grade={load=tonumber(load),serial=tonumber(serial),tick=tonumber(stamp),
                                h=tonumber(h),g=tonumber(g),ordinal=tonumber(n),code=code,track=tonumber(track)}
                            text=rest
                        elseif text:sub(1,1)=="P" then
                            local load,rest=text:match("^P(%d+) (W.+)$")
                            if host or not load or #load>10 or tonumber(load)==0 then return nil end
                            defense.hold=tonumber(load)
                            text=rest
                        elseif text:sub(1,1)=="E" then
                            if host then return nil end
                            local load,battle,rev,key,rest=text:match("^E(%d+)%.(%d+)%.(%d+)%.([%w_.]+) (W.+)$")
                            if not load or #load>10 or #battle>10 or #rev>10 or #key>260 or
                                not key:match("^[01][01]%.[%w_]+%.[%w_]+%.[%w_]+%.[%w_]+$") or
                                tonumber(load)==0 or tonumber(battle)==0 or tonumber(rev)==0 then return nil end
                            defense.enemy={load=tonumber(load),battle=tonumber(battle),key=key,revision=tonumber(rev)}
                            text=rest
                        elseif text:sub(1,1)=="T" then
                            if host then return nil end
                            local load,battle,pick,count,rev,rest=text:match("^T(%d+)%.(%d+)%.(%d+)%.(%d+)%.(%d+) (W.+)$")
                            if not load or #load>10 or #battle>10 or #rev>10 or #pick>2 or #count>2 or
                                tonumber(count)>33 or tonumber(pick)>=tonumber(count) or
                                tonumber(battle)==0 or tonumber(load)==0 or tonumber(rev)==0 then return nil end
                            defense.trial={load=tonumber(load),battle=tonumber(battle),pick=tonumber(pick),
                                count=tonumber(count),revision=tonumber(rev)}
                            text=rest
                        else
                            local rev,rest=text:match("^U(%d+) (W.+)$")
                            if not rev or #rev>10 or tonumber(rev)==0 then return nil end
                            defense.approved=tonumber(rev)
                            text=rest
                        end
                    end
                    if text:sub(1,1)=="B" then
                        local start,peer,target,seat,beat,code,tail=text:match(
                            "^B([1-9]%d*)%.([1-9]%d*)%.([1-9][%d,]*)%.([123])%.([123])%.([phdaj]) (W0%.0%.0 R.+)$")
                        if not defense.campaign or not start or #start>10 or #peer>10 or
                            #target>8 or tonumber(seat)>defense.total then return nil end
                        local ids={}
                        for id in target:gmatch("%d+") do
                            if id:sub(1,1)=="0" or tonumber(id)>32 or ids[id] then return nil end
                            ids[id]=true
                            ids[#ids+1]=id
                        end
                        if #ids>3 or target~=table.concat(ids,",") or (#ids==1 and code=="j") or
                            (#ids>1 and (beat~="1" or code=="p" or code=="d")) then return nil end
                        defense.response={start=tonumber(start),peer=tonumber(peer),target=target,
                            seat=tonumber(seat),beat=tonumber(beat),code=code}
                        text=tail
                    elseif text:sub(1,1)=="I" then
                        local serial,start,peer,decision,rest=text:match("^I(%d+)%.(%d+)%.(%d+)%.([123]) ([HW].+)$")
                        if not serial or #serial>3 or #start>10 or #peer>10 then return nil end
                        defense.hit={serial=tonumber(serial),start=tonumber(start),peer=tonumber(peer),decision=tonumber(decision)}
                        if rest:sub(1,1)=="H" then
                            local target,pad,hp,tail=rest:match("^H([1-9]%d*)%.([123])%.(%d+%.%d%d%d%d%d%d) (W.+)$")
                            if not target or tonumber(target)>32 or #hp>17 or tonumber(hp)<=0 or
                                tonumber(hp)>2147483647 or string.format("%.6f",tonumber(hp))~=hp then return nil end
                            defense.hit.outcome=target.."."..pad.."."..hp
                            defense.hit.target,defense.hit.seat,defense.hit.hp=tonumber(target),tonumber(pad),tonumber(hp)
                            rest=tail
                        end
                        text=rest
                    end
                end
                if text:sub(1,1)=="W" then
                    local start,peer,decision,tail=text:match("^W(%d+)%.(%d+)%.([012]) (R.+)$")
                    if not start or #start>10 or #peer>10 then return nil end
                    defense.windup={start=tonumber(start),peer=tonumber(peer),decision=tonumber(decision)}
                    text=tail
                end
                if text:sub(1,1)=="R" and text:find("|",1,true) then
                    if text:sub(1,2)=="R=" then
                        if page~="campaignhost" and page~="campaignjoin" then return nil end
                        defense.fixedRoom=true
                        text="R"..text:sub(3)
                    end
                    if text:sub(1,2)=="R+" then
                        if defense.total~=3 or page~="campaignhost" and page~="campaignjoin" then return nil end
                        defense.partner=defense.hosts==2 and 1 or 3
                        text="R"..text:sub(3)
                    end
                    if text:sub(1,2)=="R!" then
                        if page~="campaignhost" and page~="campaignjoin" then return nil end
                        defense.availableOnly=true
                        text="R"..text:sub(3)
                    end
                    local initial,rev,index,tail=text:match("^(R[%d%.]+)@([1-9]%d*)%.([1-7])(/.+)$")
                    if initial then
                        if #rev>10 or tonumber(rev)>2147483646 or
                            (page~="campaignhost" and page~="campaignjoin") then return nil end
                        text=initial..tail
                        defense.roleRevision,defense.changed=tonumber(rev),tonumber(index)
                    end
                    local base,heroes,rest=text:match("^R([123][123][123])%.([0-3]+)(/.+)$")
                    if heroes then
                        if defense.availableOnly and not defense.roleRevision then return nil end
                        if #heroes~=6 or heroes=="000000" or heroes:find("3") and defense.total<3 then return nil end
                        defense.heroes=heroes
                        text="R"..base..rest
                    end
                    local slots,room,list,status=text:match("^R([123][123][123])/([%w _%-]+)/([%w _/%-]+)|(.+)$")
                    if not slots or #room>12 or slots:find("3") and defense.total<3 then return nil end
                    local names={}
                    for value in list:gmatch("[^/]+") do
                        if #value>12 then return nil end
                        names[#names+1]=value
                    end
                    if #names~=defense.total or table.concat(names,"/")~=list then return nil end
                    if defense.edit and (defense.edit.revision~=(defense.roleRevision or 0)+1 or
                        defense.edit.prior~=(defense.heroes or "000000")..defense.seat) then return nil end
                    if defense.partner then
                        local function player(i)
                            local tag="P"..i
                            return tag..(names[i]==tag and "" or " "..names[i])
                        end
                        defense.sharedName=player(2).." + "..player(defense.partner)
                    end
                    defense.slots,defense.names,defense.room=slots,names,room
                    note=status
                    if defense.fixedRoom then
                        local phase,owner,latency,players=status:match("^([^|]+)|([^|]*)|([^|]+)|([^|]+)$")
                        if phase then
                            defense.currentOwner=owner:match("^[%w]+ / (.+)$")
                            note=phase.."\n"..latency.."\n"..players:gsub(" / PC4 ","\nPC4 ")
                        end
                    end
                end
                if (defense.seed or defense.freeze) and not defense.slots then return nil end
            end
            active={time=tonumber(time),id=id,ack=tonumber(ack),page=page,role=role,note=note,folder=folder,defense=defense}
        end
    end
    if active and math.abs(os.time()-active.time)>2 then active=nil end
    return active
end

local function send(action)
    if not active or math.abs(os.time()-active.time)>2 then return end
    local f=io.open(active.folder.."choice.txt","wb")
    if f then
        f:write(os.time()," ",active.id," ",active.ack+1," ",active.page," ",action,"\n")
        f:close()
    end
end

function Menu.reset()
    view,pressed,lastPage,roleView=nil,nil,nil,nil
end

local function bind(template)
    if hooked then return end
    local path=template:GetClass():GetFullName():match("^%S+ (.+)")
    -- CommonUI delivers both mouse and gamepad through these Blueprint events.
    -- Match the exact instance. Never consume or replace the game's own events.
    RegisterHook(path..":BP_OnPressed",function(context)
        if not view or not active then return end
        local item=view.buttons[context:get():GetAddress()]
        pressed=item and {item=item,page=active.page,ack=active.ack} or nil
    end)
    RegisterHook(path..":BP_OnReleased",function(context)
        local down=pressed
        pressed=nil
        if not view or not active or not down or down.page~=active.page or down.ack~=active.ack then return end
        local button=context:get()
        local item=view.buttons[button:GetAddress()]
        if item and item==down.item and item.action and valid(item.button) and (button:IsHovered() or button:HasAnyUserFocus()) then
            send(item.action)
        end
    end)
    hooked=true
end

local function create(kind,tree)
    return StaticConstructObject(StaticFindObject("/Script/UMG."..kind),tree,0,0,0,nil,false,false,nil)
end

local function label(parent)
    local root=parent.WidgetTree.RootWidget
    local text=create("TextBlock",parent.WidgetTree)
    text:SetVisibility(3) -- HitTestInvisible
    text:SetShadowOffset({X=1.5,Y=1.5})
    text:SetShadowColorAndOpacity({R=0,G=0,B=0,A=1})
    if root:IsA(StaticFindObject("/Script/UMG.Overlay")) then
        local slot=root:AddChildToOverlay(text)
        slot:SetHorizontalAlignment(3)
        slot:SetVerticalAlignment(1)
        slot:SetPadding({Left=0,Top=32,Right=40,Bottom=0})
    elseif root:IsA(StaticFindObject("/Script/UMG.CanvasPanel")) then
        local slot=root:AddChildToCanvas(text)
        slot:SetAutoSize(true)
        slot:SetAnchors({Minimum={X=1,Y=0},Maximum={X=1,Y=0}})
        slot:SetAlignment({X=1,Y=0})
        slot:SetPosition({X=-40,Y=32})
        slot:SetZOrder(100)
    else return nil end
    return text
end

local function build(lib,world,pc,owner)
    local title=owner.TitleScreen
    local box=title.ButtonsBox
    local b,t=title.SettingsButton,title.SettingsText
    if not valid(box) or not valid(b) or not valid(t) or box:GetChildrenCount()~=4 then return end
    bind(b)
    local ui={owner=owner,buttons={},rows={},box=box}
    for i=1,4 do
        local btn=lib:Create(world,b:GetClass(),pc)
        local heading=lib:Create(world,t:GetClass(),pc)
        heading.FirstLetterStyle=t.FirstLetterStyle
        heading.HeadingStyle=t.HeadingStyle
        heading.IsUpper=t.IsUpper
        heading.ContentText=FText(pages.main[i][1])
        btn.HideBackgroundWhenNotFocused=true
        local panel=create("Overlay",btn.WidgetTree)
        local slot=panel:AddChildToOverlay(heading)
        slot:SetHorizontalAlignment(2)
        slot:SetVerticalAlignment(2)
        btn.ButtonContent:AddChild(panel)
        local item={button=btn,heading=heading}
        ui.buttons[btn:GetAddress()]=item
        ui.rows[i]=item
    end
    -- Preserve the original, already bound Settings and Quit instances.
    local settings,quit=title.SettingsButton,title.QuitButton
    if box:GetChildAt(2):GetAddress()~=settings:GetAddress() or box:GetChildAt(3):GetAddress()~=quit:GetAddress() then return end
    local function append(btn)
        local slot=box:AddChildToVerticalBox(btn)
        slot:SetPadding({Left=0,Top=10,Right=0,Bottom=0})
    end
    box:RemoveChild(quit)
    box:RemoveChild(settings)
    for _,item in ipairs(ui.rows) do append(item.button) end
    append(settings)
    append(quit)
    ui.stock={title.ContinueButton,title.NewGameButton,settings,quit}
    ui.visibility={}
    for i,button in ipairs(ui.stock) do ui.visibility[i]=button:GetVisibility() end
    ui.text=label(owner)
    print("[NativeCoop] title entries added to ButtonsBox\n")
    return ui
end

local function attach(world,pc,title)
    local lib=StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    if title then
        for _,o in ipairs(FindAllOf("WBP_MM_MainMenu_C") or {}) do
            if valid(o) and valid(o.TitleScreen) and o:GetWorld():GetAddress()==world:GetAddress() then
                return build(lib,world,pc,o)
            end
        end
    else
        local widgets={}
        lib:GetAllWidgetsOfClass(world,widgets,StaticFindObject("/Script/UMG.UserWidget"),true)
        for _,entry in ipairs(widgets) do
            local o=entry:get()
            if valid(o) and o:IsVisible() and valid(o.WidgetTree) and valid(o.WidgetTree.RootWidget) then
                local class=o:GetClass():GetFName():ToString():lower()
                if class:find("hud") or class:find("interface") or class:find("ingame") then
                    local text=label(o)
                    if text then return {owner=o,text=text,buttons={}} end
                end
            end
        end
    end
end

-- The native HUD can be hidden behind the game menu. Put the host's
-- editor and the guest's current assignment on the overview itself.
function Menu.roleLabel()
    return roleView and valid(roleView.text) and roleView.text or nil
end
local function showRoles(pc,hint)
    if not hint or not hint:match("^Roles %d+ ") then
        local text=Menu.roleLabel()
        if text and roleView.note then text:SetVisibility(1) roleView.note=nil end
        return
    end
    if not valid(pc) or not valid(pc.GameMenuSceneActor) then return end
    local ui=pc.GameMenuSceneActor.MainMenuUI
    if not valid(ui) then return end
    local container=ui.WBP_GM_MainMenuContainer
    if not valid(container) or not valid(container.CurrentActiveWidget) then return end
    local panel=container.CurrentActiveWidget
    if panel:GetClass():GetFName():ToString()~="WBP_GM_TeamOverview3D_Page_C" then return end
    if not roleView or roleView.panel~=panel:GetAddress() or not valid(roleView.owner) then
        roleView=nil
        for _,owner in ipairs({panel,container,ui}) do
            if valid(owner.WidgetTree) and valid(owner.WidgetTree.RootWidget) then
                local text=label(owner)
                if text then
                    roleView={panel=panel:GetAddress(),owner=owner,text=text}
                    break
                end
            end
        end
    end
    local text=Menu.roleLabel()
    if text and roleView.note~=hint then
        text:SetText(FText(hint))
        text:SetVisibility(3)
        roleView.note=hint
    end
end

function Menu.draw(world,pc,title,tick,group)
    if not title then
        showRoles(pc,group)
        if roleView and roleView.note and Menu.roleLabel() then group=nil end
    end
    if view and not valid(view.owner) then Menu.reset() end
    if not view and active and (title or active.page=="paired" or active.page=="campaignhost" or active.page=="campaignjoin") and tick%20==0 then
        view=attach(world,pc,title)
    end
    if not view then return end
    local page=active and active.page or "offline"
    -- The local two-window test supplies its selection directly in Lua.
    -- Repaint the same widgets as a page change, even on the same page.
    local selected=active and active.focusRow
    local confirmed=active and active.confirmed
    if view.rows and (lastPage~=page or selected~=view.selected or confirmed~=view.confirmed) then
        local items=pages[page] or {}
        for i,button in ipairs(view.stock) do
            local show=page=="offline" or (page=="single" and i<=2) or (page=="home" and i>=3)
                or (page=="paired" and i==1)
            button:SetVisibility(show and view.visibility[i] or 1)
        end
        for i,item in ipairs(view.rows) do
            local row=items[i]
            item.action=row and row[2]
            if row then
                local caption=row[1]
                if selected==i then
                    caption=confirmed and ("[ "..caption.." ]  OK") or (">  "..caption.."  <")
                end
                item.heading.ContentText=FText(caption)
                item.heading:UpdateText()
            end
            if selected or view.selected then
                item.button:SetRenderOpacity((not selected or selected==i) and 1 or 0.48)
            end
            item.button:SetVisibility(row and 0 or 1)
        end
        if page~="offline" then
            local first=page=="single" and view.stock[1] or view.rows[selected or 1].button
            if not first:IsVisible() or not first:GetIsEnabled() then first=view.stock[2] end
            if view.box:IsVisible() then first:SetUserFocus(pc) end
        end
        lastPage,view.selected,view.confirmed=page,selected,confirmed
    end
    local note=active and active.note or ""
    if note=="-" then note="" end
    local controls=active and active.defense
    if controls and controls.names and not controls.fixedRoom and (title or not group) then
        local labels={}
        for i,value in ipairs(controls.names) do
            labels[i]="P"..i..(value=="P"..i and "" or " "..value)
        end
        local owners="Slots  "..controls.slots:sub(1,1).." / "..controls.slots:sub(2,2).." / "..controls.slots:sub(3,3)
        if controls.partner then owners=owners.."    P2 with P"..controls.partner end
        local room=title and controls.room.."    "..owners.."\n" or ""
        note=room..table.concat(labels,"    ").."\n"..note
    end
    if group and active and not title then note=group.."\n"..note end
    if valid(view.text) and note~=view.note then
        view.text:SetText(FText(note))
        view.note=note
    end
    return view.rows~=nil
end
return Menu

using MoonSharp.Interpreter;
using NativeCoop;

internal static class InventoryTests
{
    const string Fixture="""
        function StaticFindObject(path) return object(1,path) end
        function FName(name) return name end
        function pc:IsInputKeyDown(key) return key.KeyName==pressed end
        local function button(i)
            local b=object(i,"button")
            b.enabled,b.interaction=true,true
            function b:GetIsEnabled() return self.enabled end
            function b:IsVisible() return true end
            function b:IsInteractionEnabled() return self.interaction end
            function b:SetIsInteractionEnabled(v) self.interaction=v end
            function b:HasAnyUserFocus() return focus==i end
            function b:SetUserFocus(controller) navigations=navigations+1 if not drop then focus=i end end
            return b
        end
        function wrap(v) return {get=function() return v end} end
        local function widget(i,name)
            local b=object(i,name)
            function b:GetClass() return object(i+100,name) end
            return b
        end
        local function item(i,name)
            local b=object(i,name)
            function b:GetItemDefinitionID() return self:GetFName() end
            return b
        end
        c=object(80,"container")
        overview=widget(81,"WBP_GM_TeamOverview3D_Page_C")
        overview.InventoryButton=button(57)
        panel=widget(82,"WBP_Items_Panel_C")
        panel.WBP_CommonBoundActionButton_Back=button(58)
        panel.WBP_CommonBoundActionButton_Edit=button(59)
        local tile=object(83,"view")
        panel.ItemsTileView=tile
        a,b=item(84,"One"),item(85,"Two")
        list={wrap(a),wrap(b)}
        first,second=widget(86,"one"),widget(87,"two")
        first.BaseButton,second.BaseButton=button(1),button(2)
        function tile:GetListItems() return list end
        function tile:ClearListItems() list={} end
        function tile:AddItem(v) table.insert(list,wrap(v)) end
        function tile:RegenerateAllEntries()
            hooks.OnListItemObjectSet(wrap(first),wrap(a))
            hooks.OnListItemObjectSet(wrap(second),wrap(b))
        end
        navigations,edits,backs=0,0,0
        function tile:BP_NavigateToItem(v) assert(v==b) navigations=navigations+1 end
        function panel:OnInventoryItemClicked(w) assert(w==second) edits=edits+1 end
        function c:SetActiveWidgetInSwitcher(i)
            if i==0 then self.CurrentActiveWidget=overview backs=backs+1 return end
            assert(i==1)
            self.CurrentActiveWidget=panel
            hooks.OnListItemObjectSet(wrap(first),wrap(a))
            hooks.OnListItemObjectSet(wrap(second),wrap(b))
        end
        c.CurrentActiveWidget=overview
        gate={}
        function gate.pending() return pending~=nil end
        function gate.exitOffered(offer,t) return offer and offer.tick==t-1 end
        function gate.request(kind,key,apply,finish)
            assert(not pending and kind=="menu")
            pending={key=key,apply=apply,finish=finish}
        end
        function commit()
            local q=pending
            q.apply()
            if q.finish then q.finish() end
            pending=nil
        end
        function poll(t,op,rev)
            local offer=op and {op=op,index=2,revision=rev or 1,tick=t-1}
            local f={screen="inventory.1"}
            inventory.step(r,pc,c,f,{inventory=offer},t)
            return f.screen
        end
        function setup(guest)
            r={guest=guest,tx=gate}
            poll(1)
            if guest then poll(2,"i") else c:SetActiveWidgetInSwitcher(1) poll(2) end
            assert(pending.key=="items")
            commit()
            focus=guest and 1 or 2
            assert(not first.BaseButton.interaction)
        end

        """;

    public static void Run(Func<Script> start,Action<bool,string> check)
    {
        var initial=new CampaignRoles("000000",1);
        var layout=PadLayout.Pair;
        const string detail="roles.1.0000001.5";
        State Frame(int tick,char phase='-',string key=detail,string map="Tower@1",string page="inventory.1",int serial=1)
            =>State.Parse($"{map} V {tick} {page} -"+(phase=='-' ? "" : $"|{serial}:{phase}:{tick}:menu.{map}.{key}"));
        var h=new Transitions(initial);
        var g=new Transitions(initial);
        var p=Frame(12,'p');
        check(g.Step(false,Frame(10),p,1,layout)=="Z1.1.10.1.0000001.5 " &&
            h.Step(true,p,Frame(11,'p'),1,layout)=="X1.12.c " &&
            g.Step(false,Frame(11,'p'),Frame(13,'c'),2,layout)=="X1.11.d " &&
            h.Step(true,Frame(13,'c'),Frame(14,'d'),3,layout)=="X1.13.v " &&
            g.Step(false,Frame(14,'d'),Frame(15,'v'),4,layout)=="X1.14.v " &&
            g.Roles==initial && h.Roles==initial,"role ownership stays unchanged through preparation and both receipts");
        var edited=new CampaignRoles("000010",1,1,5);
        check(h.Step(true,Frame(15,'v'),Frame(16,'v'),5,layout)=="X1.15.r " &&
            g.Step(false,Frame(16,'v'),Frame(15,'v'),5,layout)==null &&
            h.Step(true,Frame(15,'v'),Frame(16,'v'),6,layout)=="X1.15.r " &&
            g.Step(false,Frame(17,'v'),Frame(17),6,layout)=="X1.17.r " &&
            h.Roles==edited && g.Roles==edited && new Roster(layout,true).ForSession(edited).StartsWith("R121.000010@1.5/"),
            "a repeated verification updates both roster snapshots once, including the in-game HUD revision");
        var next=Frame(18,'p',"roles.2.0000101.7",serial:2);
        check(g.Step(false,Frame(18),next,7,layout)=="Z1.2.18.2.0000101.7 " &&
            edited.Edit(layout,next,Frame(18),next.Script!)==new CampaignRoles("000010",2,2,7) &&
            initial.Edit(layout,p,Frame(11,map:"Tower@2"),p.Script!)==null &&
            initial.Edit(layout,p,Frame(11,page:"inventory.2"),p.Script!)==null &&
            new Transitions(initial).Step(true,Frame(10),p,1,layout)==null,
            "Party edit retains hero grants and requires the host queue on the same overview and load");
        foreach (string key in new[]{detail,"roles.2.0000001.5","roles.2.0000101.8","roles.02.0000101.7","roles.2.0000101.5.2"})
        {
            var stale=new Transitions(edited);
            var bad=Frame(18,'p',key);
            check(stale.Step(false,Frame(17),bad,7,layout)==null &&
                stale.Step(true,bad,bad,8,layout)==null && stale.Failed && stale.Roles==edited,
                "reject stale or out-of-layout role edit "+key);
        }
        void Lua(string test,string title)
        {
            try { check(start().DoString(Fixture+test).Boolean,title); }
            catch(ScriptRuntimeException e) { throw new Exception(title+": "+e.DecoratedMessage,e); }
        }
        Lua("""
            local function limited(guest)
                local side=guest and "join" or "host"
                lobby="1000 "..string.rep("b",32).." 0 campaign"..side.." "..side..
                    " D1.1.2.0 S00000001 W0.0.0 R!121/Party/Alex/Alex|Browsing\n"
                local s=menu.read("").defense
                assert(s.availableOnly)
                r={guest=guest,tx=gate}
                return s
            end
            local s=limited(false)
            local function sample(t,key)
                pressed=key
                s.approved=t-1
                inventory.step(r,pc,c,{},s,t)
            end
            sample(1) sample(2,"RightBracket")
            assert(not pending and r.roleHint:find("Unavailable",1,true))
            local grid=object(105,"grid")
            local card=object(106,"card")
            local data=object(107,"data")
            data.HardcodedNameID=object(108,"Maelle"):GetFName()
            function card:GetClass() return object(109,"WBP_TeamCard_CharacterStatus_C") end
            card.CharacterData=data
            function grid:GetChildrenCount() return 1 end
            function grid:GetChildAt(i) assert(i==0) return card end
            overview.CharacterStatusGrid=grid
            sample(3) sample(4,"RightBracket")
            assert(not pending and r.roleHint:find("Gustave    Unavailable",1,true))
            sample(5) sample(6,"LeftBracket") sample(7) sample(8,"RightBracket")
            assert(pending and pending.key=="roles.1.0000001.2")
            pending.apply()
            card.CharacterData=nil
            assert(not pcall(pending.finish))
            pending=nil
            s=limited(true)
            s.edit={tick=8,revision=1,prior="0000001",index=2}
            sample(9)
            assert(not pending)
            card.CharacterData=data
            s.edit.tick=9
            sample(10)
            return pending and pending.key=="roles.1.0000001.2"
            ""","available-only edits require an actual character card on both games through release");
        Lua("""
            r={guest=false,tx=gate}
            local s={campaign=true,slots="111",seat=1,names={"Alex","Alex"}}
            local function tick(t,key)
                pressed=key
                s.approved=t-1
                inventory.step(r,pc,c,{},s,t)
            end
            tick(1,"RightBracket") tick(2)
            assert(not pending and r.roleHint:find("Gustave",1,true))
            tick(3,"Gamepad_LeftThumbstick") tick(4,"Gamepad_LeftThumbstick") tick(5)
            tick(6,"Gamepad_RightThumbstick") tick(7,"Gamepad_RightThumbstick")
            assert(pending.key=="roles.1.0000001.2" and r.roleHint:find("Waiting",1,true))
            commit()
            s.roleRevision,s.heroes=1,"010000"
            tick(8,"Gamepad_RightThumbstick")
            assert(not pending and r.roleHint:find("Roles 1    Maelle    P1 Alex",1,true))
            tick(9) tick(10,"RightBracket")
            assert(pending.key=="roles.2.0100001.2")
            pending.apply()
            c.CurrentActiveWidget=panel
            return not pcall(pending.finish)
            ""","host changes a single role via stick or keyboard, ignores held gestures and stops on premature menu exit");
        Lua("""
            r={guest=true,tx=gate}
            local function parse(ticket)
                lobby="1000 "..string.rep("b",32).." 0 campaignjoin join D1.1.2.0 S00000001 "..ticket..
                    "W0.0.0 R121.000020@2.5/Party/Alex/Alex|Browsing\n"
                return menu.read("")
            end
            local s=parse("").defense
            pressed="RightBracket"
            inventory.step(r,pc,c,{},s,5)
            assert(not pending and r.roleHint:find("Verso    P2 Alex",1,true))
            local ticket="Z1.4.5.3.0000201.7 "
            s=parse(ticket).defense
            inventory.step(r,pc,c,{},s,6)
            assert(pending.key=="roles.3.0000201.7")
            commit()
            assert(not parse("Z1.4.5.2.0000201.7 ") and not parse("Z1.4.5.3.0000301.7 "))
            parse(ticket)
            lobby=lobby:gsub("campaignjoin join","campaignhost host")
            return menu.read("")==nil
            ""","guest HUD identifies the current port despite duplicate names and accepts only an exact fresh host role ticket");
        Lua("""
            list[1],list[2]=list[2],list[1]
            setup(true)
            poll(3,"r")
            assert(list[1]:get()==a and list[2]:get()==b)
            poll(4,"r")
            local row=poll(5,"r")
            commit()
            list[1],list[2]=list[2],list[1]
            return row:match("%.Two$")~=nil and poll(6,"e")=="inventory.1.items" and not pending
            ""","initial native iteration order is normalized once and later list changes invalidate the selection");
        Lua("""
            setup(true)
            drop=true
            poll(3,"r") poll(4,"r")
            assert(navigations==1 and not pending)
            drop=false
            poll(6,"r")
            assert(navigations==2 and not pending and focus==2)
            local row=poll(7,"r")
            assert(row:match("%.1%.Two$") and pending.key==row:sub(13))
            commit()
            pressed="Enter"
            focus=1
            poll(8) poll(9,"r") poll(10,"e",2)
            assert(focus==2 and not pending and edits==0 and not inventory.press(r,"e"))
            poll(11,"e")
            assert(pending.key=="edit."..row:sub(13))
            pending.apply()
            assert(edits==0)
            pending.finish()
            return edits==1
            ""","lost focus retries by ordinal, ignores guest keys and admits a matching local click only at verification");
        Lua("""
            setup(false)
            poll(3) poll(4)
            commit()
            poll(5)
            r.items.granted=true
            pressed="Escape"
            poll(6)
            assert(pending.key:match("^back%.row%.") and backs==0)
            commit()
            poll(7)
            return backs==1 and second.BaseButton.interaction and c.CurrentActiveWidget==overview
            ""","keyboard back waits for the shared selection and restores only owned interaction locks");
        Lua("""
            setup(false)
            poll(3) poll(4)
            commit()
            poll(5)
            r.items.granted=true
            pressed="Gamepad_FaceButton_Bottom"
            poll(6)
            assert(pending.key:match("^edit%.row%."))
            pending.apply()
            list[1],list[2]=list[2],list[1]
            return not pcall(pending.finish) and edits==0
            ""","controller confirm rechecks list order before the nested screen transition");
        Lua("""
            setup(true)
            poll(3,"r") poll(4,"r")
            second.BaseButton.enabled=false
            assert(not pcall(pending.apply))
            second.BaseButton.enabled=true
            focus=1
            return not pcall(pending.apply) and edits==0
            ""","changed enabled state and stale cursor each block the prepared guest continuation");
    }
}

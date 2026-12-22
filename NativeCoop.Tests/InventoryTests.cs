using MoonSharp.Interpreter;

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
        void Lua(string test,string title)
        {
            try { check(start().DoString(Fixture+test).Boolean,title); }
            catch(ScriptRuntimeException e) { throw new Exception(title+": "+e.DecoratedMessage,e); }
        }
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

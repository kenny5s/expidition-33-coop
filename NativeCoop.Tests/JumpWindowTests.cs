using MoonSharp.Interpreter;
using NativeCoop;

// Exercise the reviewed native control flow against the room's actual
// opening and release. The actor and its clock are private Lua doubles.
internal sealed class JumpWindowTests
{
    readonly Script vm=new();
    public JumpWindowTests(RoomDecision opening,bool automatic)
    {
        vm.Globals["Jump"]=vm.DoFile(Path.Combine(AppContext.BaseDirectory,"Bridge","jump.lua"));
        vm.Globals["ticket"]=opening.ToString();
        vm.Globals["auto"]=automatic;
        vm.DoString("""
            local function obj(id)
                return {
                    IsValid=function() return true end,
                    GetWorld=function() return world end,
                    GetAddress=function() return id end
                }
            end
            world,hero,attacker,skill,other=obj(1),obj(2),obj(3),obj(4),obj(5)
            local function handle(id,row)
                return { DataTable=obj(id),RowName={ToString=function() return row end} }
            end
            hero.SD_JumpSuccess=handle(10,"success")
            attacker.CurrentBattleSkill=skill
            current=ticket
            window=Jump.bind(ticket,hero,attacker,skill,function(key) return key==current end)
            effects=0
            function hero:TryTriggerJumpCounterAttack()
                if self.CanDoJumpCounterAttack then
                    self.CanDoJumpCounterAttack=false
                    effects=effects+1
                    self.JumpAttacker=nil
                end
                window.attempt(self)
            end
            hero.CanDoJumpCounterAttack=true
            hero.JumpAttacker=attacker
            window.sound(handle(10,"success"),other)
            window.sound(handle(10,"counter"),hero)
            window.sound(handle(11,"success"),hero)
            assert(hero.CanDoJumpCounterAttack)
            window.sound(handle(10,"success"),hero)
            assert(not hero.CanDoJumpCounterAttack)
            if auto then hero:TryTriggerJumpCounterAttack() end
            assert(not window.ready() and effects==0)
            window.opened(hero,attacker)
            assert(window.ready()==auto)
            """);
    }

    bool Is(string code) => vm.DoString(code).Boolean;
    internal bool Waiting => Is("return effects==0 and not hero.CanDoJumpCounterAttack and window.ready()");
    internal void Manual() => vm.DoString("hero:TryTriggerJumpCounterAttack() hero:TryTriggerJumpCounterAttack()");

    internal bool Release(RoomDecision id)
    {
        vm.Globals["release"]=id.ToString();
        return Is("return window.release(release) and effects==1 and not window.release(release) and effects==1");
    }

    internal static void Negative(Action<bool,string> check,RoomDecision id)
    {
        Probe(check);
        foreach (var stale in new[]{"attacker.CurrentBattleSkill=other","world=other","hero.JumpAttacker=nil",
                                   "window.cancel()","current='reload'"})
        {
            var attempt=new JumpWindowTests(id,true);
            attempt.vm.DoString(stale);
            check(!attempt.Release(id) && attempt.Is("return effects==0 and not hero.CanDoJumpCounterAttack"),
                $"a stale jump cannot spend a counter after {stale}");
        }
        var silent=new JumpWindowTests(id,false);
        check(!silent.Release(id) && silent.Is("return effects==0"),"jumping does not imply a manual counter request");
        var bad=new JumpWindowTests(id,true);
        check(bad.Is("""
            function hero:TryTriggerJumpCounterAttack() error("declined") end
            local ok=pcall(window.release,ticket)
            return not ok and not hero.CanDoJumpCounterAttack and not window.release(ticket) and effects==0
            """),"a failed native counter cannot leak a flag or retry the action");
    }

    static void Probe(Action<bool,string> check)
    {
        foreach (var trial in new[] {"manual","nested","explicit","wrongSound","damage","late"})
        {
            var s = new Script();
            s.Globals["trial"]=trial;
            s.Globals["window"]=s.DoFile(Path.Combine(AppContext.BaseDirectory,"Bridge","jump.lua"));
            var driver=File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"JumpTrial.lua"));
            var trace=s.DoString(driver+"""

                local hooks,events={},{}
                function RegisterHook(path,callback)
                    hooks[path:match(":([%w_]+)$")]=callback
                    return 1,2
                end
                io={open=function(name,mode)
                    assert(name=="jump.txt" and mode=="a")
                    return {write=function(_,msg) table.insert(events,msg) end,close=function() end}
                end}
                local function wrap(v) return {get=function() return v end} end
                local function object(id)
                    return {IsValid=function() return true end,GetAddress=function() return id end}
                end
                local world,hero,enemy,mgr,dt=object(1),object(2),object(3),object(4),object(5)
                function hero:GetWorld() return world end
                enemy.GetWorld=hero.GetWorld
                enemy.BattleManagerReference=mgr
                mgr.CurrentCharacter=hero
                mgr.TurnCount=1
                local function sound(id) return {DataTable=dt,RowName={ToString=function() return id end}} end
                hero.SD_JumpSuccess=sound("ok")
                hero.SD_JumpCounter=sound("counter")
                hero.CanDoJumpCounterAttack=false
                local combat={encounter=1,damageCount=0}
                function hero:TryTriggerJumpCounterAttack()
                    if self.CanDoJumpCounterAttack then combat.damageCount=combat.damageCount+1 end
                    hooks.TryTriggerJumpCounterAttack(wrap(self))
                end
                function hero:BeginJumpCounterAttackWindow(foe)
                    self.JumpAttacker=foe
                    self.CanDoJumpCounterAttack=true
                    hooks.PlaySoundEventRowHandle_UI(nil,wrap(sound(trial=="wrongSound" and "other" or "ok")),wrap(self))
                    if trial=="nested" then self:TryTriggerJumpCounterAttack() end
                    hooks.BeginJumpCounterAttackWindow(wrap(self),wrap(foe))
                end
                local entry={step=function() return true,nil,false end}
                jumpTrial({folder="",role="join"},entry,window,trial=="explicit")
                local key="BP_Verso_Battle2_C.2.Verso"
                local frame={action="choose:"..key..":-:0",mode="B",map="Level_Side_CleasTower@1",round=1,
                    combat=combat,actors={[key]={object=hero},["BP_EnemyBattle_Luster_C.0.GO_Luster"]={object=enemy}}}
                local function no() return false end
                local function poll(tick)
                    entry.step({AC_jRPG_BattleManager=mgr},frame,{campaign=true,approved=1},false,tick,
                        {pending=no,turnHeld=no})
                end
                poll(2)
                if trial=="damage" then combat.damageCount=1 end
                if trial~="late" then hero.JumpAttacker=nil end
                poll(3)
                poll(182)
                return table.concat(events," ")
                """).String;
            bool success=trial is "manual" or "nested" or "explicit";
            check(success ? trace.EndsWith("PASS expired without counter\n") &&
                    trace.Contains("nested held")== (trial!="manual") && trace.Contains("request nested")== (trial=="explicit") && !trace.Contains("FAIL") :
                    trace.Contains("FAIL") && !trace.Contains("PASS"),"jump probe "+trial);
        }
    }
}

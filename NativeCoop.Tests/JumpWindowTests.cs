using MoonSharp.Interpreter;
using NativeCoop;

// Exercise the reviewed native control flow against the room's actual
// opening and release. The actor and its clock are private Lua doubles.
internal sealed class JumpWindowTests
{
    readonly Script vm=new();
    public JumpWindowTests(RoomDecision opening,bool automatic)
    {
        vm.Globals["Jump"]=vm.DoFile(Path.Combine(AppContext.BaseDirectory,"JumpWindow.lua"));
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
}

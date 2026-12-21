using MoonSharp.Interpreter;

internal static class TraceTests
{
    public static string Capture(string? sessionFile = null)
    {
        var vm = new Script();
        var dir = AppContext.BaseDirectory;
        vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
        vm.Globals["tracer"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "combat_trace.lua")));
        vm.Globals["traceRolls"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "rolls.lua")));
        string Run(string script)
        {
            try { return vm.DoString(script).String; }
            catch (ScriptRuntimeException e) { throw new InvalidOperationException(e.DecoratedMessage, e); }
        }
        var manual = Run("""
            Key.F6=6
            local files, hooks, paths={}, {}, {}
            local missing=true
            local scans=0
            local folder="private/"
            local manifest="D /Game/Gameplay/Lumina/Passives/BP_LU_Feint\n"..
              "R /Game/Gameplay/Lumina/Passives/BP_LU_DamageShare\n"..
              "D /Game/Gameplay/Lumina/Passives/BP_LU_Unloaded\n"
            function io.open(path,mode)
                assert(path:sub(1,#folder)==folder)
                if mode=="rb" then
                    local text=path==folder.."combat-hooks.txt" and manifest or files[path]
                    if not text then return end
                    return {read=function() return text end,close=function() end}
                end
                assert(mode=="wb" and (not files[path] or path==folder.."combat-status.txt"))
                files[path]=""
                return {write=function(_,s) files[path]=files[path]..s return true end,
                    flush=function() return true end,close=function() return true end}
            end
            function FindAllOf(cls)
                assert(cls=="BP_BattleBuffInstance_C")
                scans=scans+1
                local function passive(name)
                    return {IsValid=function() return true end, GetClass=function() return object(41,name.."_C") end}
                end
                return {passive("BP_LU_Feint"),passive("BP_LU_DamageShare")}
            end
            function RegisterHook(path,fn)
                local name=path:match(":(%w+)$")
                if missing and name=="CheckForDeath" then error("not loaded") end
                if path:find("BP_LU_") then name=path:match("/(BP_LU_%w+)%.") end
                assert(not hooks[name],name)
                hooks[name]=fn
                paths[name]=path
                return 1,2
            end
            local function param(v) return {get=function() return v end} end
            local function damage(id,source,target)
                local d=object(id,"Damage")
                d.SourceCharacter=source
                d.TargetCharacter=target
                d.DamageReason=1
                d.IsCriticalHit=false
                return d
            end
            local hero,enemy=object(100001,"hero"),object(100002,"enemy")
            local a,b=damage(100003,hero,enemy),damage(100004,hero,enemy)
            local function event(name,self,d)
                assert(hooks[name],name)
                assert(select("#",hooks[name](param(self),param(d)))==0)
            end
            local function closeHit(d,shield)
                event("ProcessReceivedRawDamages",stats,d)
                event("ApplyActiveModifiers",d)
                event("ApplyActiveModifiers",d) -- nested inside InitFinalDamages
                event("InitFinalDamages",d)
                event("ProcessFinalDamages",stats,d)
                if shield then event("SetAbsorbedByShield",d) end
                event("NotifyListeners",d)
                event("ApplyTargetClampAndRounding",d)
                event("ReduceHP",enemy)
                event("OnDamageReceivedPublic",actor,d)
                event("CheckForDeath",enemy,d)
                hooks.ReceiveDamageFromObject(param(enemy),nil,nil,nil,nil,nil,nil,param(d))
            end
            local function file(i) return files[folder.."combat-1000-"..i..".e33trace"] end
            tracer.install(folder)
            tracer.poll()
            assert(not next(files) and not next(hooks))
            keys[6]()
            assert(file(1) and not file(1):find("ready") and scans==0)
            missing=false
            for i=1,20 do tracer.poll() end
            assert(file(1):find("ready") and scans==1)
            local observed=0
            assert(tracer.watchDamage(function() observed=observed+1 end))
            assert(paths.ProcessDealtRawDamages:find("BP_BattleBuffComponent_C:"))
            event("ApplyActiveModifiers",a)
            event("AddDamageModifier",a)
            event("BP_LU_Feint",actor,a)
            event("ProcessDealtRawDamages",stats,a)
            event("ProcessDealtRawDamages",stats,b)
            closeHit(b,true)
            event("BP_LU_DamageShare",actor,a)
            tracer.poll()
            closeHit(a,false)
            local cancelled=damage(100005,hero,enemy)
            event("Cancel",cancelled,0)
            hooks.ReceiveDamageFromObject(param(enemy),nil,nil,nil,nil,nil,nil,param(cancelled))
            event("ResurrectInternal",enemy)
            event("Resurrect",enemy)
            event("Resurrect",hero) -- queued request, separate completion
            tracer.poll()
            event("ResurrectInternal",hero)
            for i=1,220 do tracer.poll() end
            assert(scans==1 and not hooks.BP_LU_Unloaded)
            keys[6]()
            local good=file(1)
            assert(observed==2)
            assert(good:find("end 35 ok") and not good:find("100003"),good)
            assert(good:find("30 21 cancel 6 2 3 0 0 0") and good:find("35 22 ResurrectInternal 0 0 2"),good)
            event("InitFinalDamages",a)
            FindAllOf=nil -- fall back to one manifest scan on the next capture
            keys[6]()
            assert(hooks.BP_LU_Unloaded)
            event("ProcessDealtRawDamages",stats,a)
            tracer.leave()
            assert(file(2):find("map%-change") and good==file(1))
            keys[6]()
            event("ProcessDealtRawDamages",stats,nil)
            tracer.poll()
            assert(file(3):find("unreadable%-dealt"))
            keys[6]()
            for i=1,2050 do event("InitFinalDamages",a) end
            tracer.poll()
            assert(file(4):find("overflow"))
            local function command(c,opts)
                files[folder.."combat-control.txt"]=string.rep(c,32).." "..opts.."\n"
                for i=1,20 do tracer.poll() end
            end
            actor.AC_jRPG_CharacterStats=hero
            local manager=pc.AC_jRPG_BattleManager
            command("a","auto effects\nstats.SetHP\ndamage.GetCriticalRollToBeat\ndamage.RollCriticalHit")
            assert(hooks.SetHP and not file(5))
            event("StartBattle",manager)
            event("StartBattleNEW",manager)
            pc.fight=true
            tracer.world(pc)
            event("OnTurnStart",actor)
            event("StartCharacterTurn",manager)
            tracer.poll()
            event("SetHP",hero)
            event("OnBattleSequenceStarts",actor)
            a.CriticalRoll=37.125
            event("GetCriticalRollToBeat",a,37.125)
            event("RollCriticalHit",a)
            event("ProcessDealtRawDamages",stats,a)
            closeHit(a,false)
            event("OnBattleSequenceFinished",actor)
            command("b","auto core\nmanager.RegisterPendingResurrect")
            assert(not hooks.RegisterPendingResurrect)
            event("OnTurnEnded",actor)
            event("OnTurnStart",actor) -- extra turn, same actor
            event("StartCharacterTurn",manager)
            tracer.poll()
            event("SetHP",hero) -- old registration is dormant
            event("RegisterPendingResurrect",manager)
            event("StopBattleSystems",manager)
            tracer.world(pc) -- stale true must not reopen the battle
            assert(file(5):find(" ok\n$") and not file(6),file(5))
            assert(file(5):find("GetCriticalRollToBeat 0 0 3 0 0 0 37125000 37125000 1"))
            assert(file(5):find("RollCriticalHit 0 0 3 0 0 0 0"))
            local _,count=file(5):gsub("probe.stats.SetHP","")
            assert(count==2 and file(5):find("probe.manager.RegisterPendingResurrect"),file(5))
            automatic=file(5)
            pc.fight=false
            tracer.world(pc)
            command("c","auto effects\nstats.Invalid/Path")
            assert(files[folder.."combat-status.txt"]:find("rejected"))
            event("StartBattle",manager)
            event("OnTurnStart",actor)
            event("ProcessDealtRawDamages",stats,b)
            closeHit(b,false)
            event("StopBattleSystems",manager)
            assert(file(6):find(" ok\n$") and automatic==file(5))
            command("d","off core")
            event("StartBattle",manager)
            assert(not file(7))
            command("e","auto effects")
            pc.fight=true
            tracer.world(pc)
            tracer.leave()
            assert(file(7):find("map%-change"))
            -- Reuse the existing registered probes. Gameplay metadata
            -- goes into the local recording and never returns to Unreal.
            assert(tracer.bindCritical(function() return 2147483648 end,function() return 2147483648 end))
            command("f","auto effects\ndamage.GetCriticalRollToBeat\ndamage.RollCriticalHit")
            event("StartBattle",manager)
            event("OnTurnStart",actor)
            event("StartCharacterTurn",manager)
            a.CriticalRoll=50
            event("GetCriticalRollToBeat",a,40)
            event("RollCriticalHit",a)
            event("ProcessDealtRawDamages",stats,a)
            closeHit(a,false)
            event("StopBattleSystems",manager)
            sharedTrace=file(8)
            assert(sharedTrace:find("50000000 40000000 0 shared 2147483648"),sharedTrace)
            assert(sharedTrace:find("RollCriticalHit 0 0 3 0 0 0 0 shared 2147483648"),sharedTrace)
            -- CombatDemo supplies the missing host facts for this synthetic hit.
            -- Use the shipping event serializer and draw, with mock Unreal callbacks.
            local stream=traceRolls.new(33)
            local key=traceRolls.event("Map.1",7,4,"Cast","Boss","A",1,"crit")
            local roll,word=traceRolls.next(stream,key)
            assert(tracer.bindCritical(function() return word end,function() return word end))
            event("StartBattle",manager)
            event("OnTurnStart",actor)
            event("StartCharacterTurn",manager)
            a.CriticalRoll=roll
            event("GetCriticalRollToBeat",a,65)
            a.IsCriticalHit=roll<=65
            event("RollCriticalHit",a)
            event("ProcessDealtRawDamages",stats,a)
            closeHit(a,false)
            event("StopBattleSystems",manager)
            hitTrace=file(9)
            assert(hitTrace:find("end 18 ok"),hitTrace)
            return good
            """);
        if (sessionFile != null)
        {
            File.WriteAllText(sessionFile, vm.Globals.Get("automatic").String);
            File.WriteAllText(Path.ChangeExtension(sessionFile,"shared.e33trace"),vm.Globals.Get("sharedTrace").String);
            File.WriteAllText(Path.ChangeExtension(sessionFile,"hit.e33trace"),vm.Globals.Get("hitTrace").String);
        }
        return manual;
    }
}

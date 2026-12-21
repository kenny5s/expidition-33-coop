using MoonSharp.Interpreter;

internal static class TraceTests
{
    public static string Capture()
    {
        var vm = new Script();
        var dir = AppContext.BaseDirectory;
        vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
        vm.Globals["tracer"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "combat_trace.lua")));
        return vm.DoString("""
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
                assert(mode=="wb" and not files[path])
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
            return good
            """).String;
    }
}

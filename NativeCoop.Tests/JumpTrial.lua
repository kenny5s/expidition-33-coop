-- Private first-turn fixture. Open the native window at an idle choice
-- with a real hero and enemy. This is a hook test, not a jump outcome.
local function jumpTrial(config,entry,Jump,nested)
    local step=entry.step
    local done,probe
    local function write(text)
        local f=assert(io.open(config.folder.."jump.txt","a"))
        f:write(text.."\n")
        f:close()
    end
    local function check(fn,...)
        if done then return end
        local ok,err=pcall(fn,...)
        if not ok then
            done=true
            write("FAIL "..tostring(err):gsub("[\r\n]"," "):sub(1,180))
        end
    end
    local function valid(o) return o and o:IsValid() end
    local function same(x,y) return valid(x) and valid(y) and x:GetAddress()==y:GetAddress() end
    local function blocked(v) return v==false or v==0 end
    local base="/Game/jRPGTemplate/Blueprints/Basics/"
    local function bind(owner,name,fn)
        local path=base..owner.."."..owner.."_C:"..name
        local a,b=RegisterHook(path,function(_,...) check(fn,_,...) end)
        assert(type(a)=="number" or type(b)=="number","no hook "..name)
    end
    local function run(pc,f,settings,tick,tx,waiting)
        if not f or f.mode~="B" or not f.combat or f.round<1 or
            not settings or not settings.campaign or tx.pending() or tx.turnHeld() then return end
        assert(f.map=="Level_Side_CleasTower@1" and f.combat.encounter==1 and f.round==1,"wrong turn")
        local key=f.action:match("^choose:(BP_Verso_Battle2_C%.[%w_.]+):%-:0$")
        local row=key and f.actors[key]
        local mgr=pc.AC_jRPG_BattleManager
        if probe then
            assert(row and same(row.object,probe.hero) and same(mgr.CurrentCharacter,probe.hero),"changed selection")
            assert(blocked(probe.hero.CanDoJumpCounterAttack) and f.combat.damageCount==0,"counter escaped")
            assert(tick-probe.start<180,"jump expiry missing")
            if valid(probe.hero.JumpAttacker) then return end
            assert(not probe.window.ready(),"expired window still ready")
            write("PASS expired without counter")
            done=true
            return
        end
        if not row or waiting or not settings.approved or tick<=settings.approved or tick-settings.approved>6 then return end
        local hero=row.object
        local foe
        for name,other in pairs(f.actors) do
            if name:match("^BP_EnemyBattle_Luster_C%.") then assert(not foe) foe=other.object end
        end
        assert(valid(foe) and same(mgr.CurrentCharacter,hero) and blocked(hero.CanDoJumpCounterAttack)
            and not valid(hero.JumpAttacker) and f.combat.damageCount==0,"expected an idle first turn")
        -- There is no attacking skill at selection. Scope this fixture to
        -- the same manager, active actor and turn throughout the callback.
        local window=Jump.bind(key,hero,foe,mgr,function(k)
            return k==key and not done and mgr.TurnCount==1 and same(mgr.CurrentCharacter,hero)
        end,function() return foe.BattleManagerReference end)
        probe={window=window,hero=hero,start=tick}
        local actor="BP_jRPG_Character_Battle_Base"
        local opened,captured=false,false
        bind("FL_jRPG_CustomFunctionLibrary","PlaySoundEventRowHandle_UI",function(_,handle,context)
            local who=context:get()
            if not same(who,hero) then return end
            local sound=handle:get()
            if window.sound(sound,who) then
                captured=true
                write("held at sound")
                -- Exercise actual native reentry without depending on a
                -- particular accessibility setting in the private game.
                if nested and config.role=="join" then
                    write("request nested")
                    hero:TryTriggerJumpCounterAttack()
                    assert(not opened and blocked(hero.CanDoJumpCounterAttack),"nested trigger escaped")
                end
            elseif sound.RowName:ToString()==hero.SD_JumpCounter.RowName:ToString() then
                error("counter sound escaped")
            end
        end)
        bind(actor,"TryTriggerJumpCounterAttack",function(who)
            if not same(who:get(),hero) then return end
            assert(window.attempt(hero),"missed jump attempt")
            write(opened and "manual held" or "nested held")
        end)
        bind(actor,"BeginJumpCounterAttackWindow",function(who,source)
            if not same(who:get(),hero) then return end
            window.opened(hero,source:get())
            opened=true
            write("confirmed opening")
        end)
        write("begin")
        hero:BeginJumpCounterAttackWindow(foe)
        assert(captured and opened and blocked(hero.CanDoJumpCounterAttack),"missing early callback")
        hero:TryTriggerJumpCounterAttack()
        assert(window.ready() and blocked(hero.CanDoJumpCounterAttack),"attempt was not held")
        write("awaiting expiry")
    end
    entry.step=function(pc,f,settings,guest,tick,tx)
        local ok,hint,waiting=step(pc,f,settings,guest,tick,tx)
        if ok then check(run,pc,f,settings,tick,tx,waiting) end
        return ok,hint,waiting
    end
end

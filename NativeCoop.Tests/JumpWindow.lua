-- Private fixture for the reviewed jump-counter prefix. No shipping
-- hooks are registered. All objects are resolved by the local adapter.
local Jump={}
local function valid(o) return o and o:IsValid() end
local function same(a,b) return valid(a) and valid(b) and a:GetAddress()==b:GetAddress() end
local function enabled(v) return v==true or v==1 end
local function blocked(v) return v==false or v==0 end

function Jump.bind(opening,hero,attacker,skill,current,identity)
    assert(opening and valid(hero) and valid(attacker) and valid(skill))
    identity=identity or function() return attacker.CurrentBattleSkill end
    local world=hero:GetWorld()
    local window={}
    local captured,requested,confirmed,spent,expired=false,false,false,false,false
    local function live()
        return not expired and not spent and current(opening) and valid(hero) and valid(attacker)
            and same(hero:GetWorld(),world) and same(attacker:GetWorld(),world)
            and same(identity(),skill) and same(hero.JumpAttacker,attacker)
    end
    -- 58057. The caller supplies the local row handle and context. A
    -- counter sound or a callback for another hero must never disarm it.
    function window.sound(handle,who)
        if not same(who,hero) or spent or expired then return end
        local own=hero.SD_JumpSuccess
        if not own or not handle or not same(own.DataTable,handle.DataTable)
            or own.RowName:ToString()~=handle.RowName:ToString() then return end
        if not live() or not enabled(hero.CanDoJumpCounterAttack) then return end
        hero.CanDoJumpCounterAttack=false
        assert(blocked(hero.CanDoJumpCounterAttack),"jump veto rejected")
        if captured then expired=true error("second jump in one beat") end
        captured=true
        return true
    end
    -- Nested automatic or later manual attempt after the native flag test.
    -- A refused attempt has no native effects. Collapse repeated input.
    function window.attempt(who)
        if same(who,hero) and captured and live() and blocked(hero.CanDoJumpCounterAttack) then
            requested=true
            return true
        end
    end
    function window.opened(who,source)
        if not same(who,hero) then return end
        if confirmed or not captured or not live() or not same(source,attacker)
            or not blocked(hero.CanDoJumpCounterAttack) then
            expired=true
            error("native jump window missed")
        end
        confirmed=true
    end
    function window.cancel() expired=true end
    function window.ready()
        if captured and not live() then expired=true end
        return confirmed and requested and live() and blocked(hero.CanDoJumpCounterAttack)
    end
    -- Call only for a verified room release, never directly from a sound
    -- or network callback. The engine alone plays and spends the counter.
    function window.release(ticket)
        if ticket~=opening or not window.ready() then return false end
        spent=true
        hero.CanDoJumpCounterAttack=true
        local ok=pcall(function() hero:TryTriggerJumpCounterAttack() end)
        if valid(hero) and enabled(hero.CanDoJumpCounterAttack) and same(hero.JumpAttacker,attacker) then
            hero.CanDoJumpCounterAttack=false
            error("native counter did not consume its flag")
        end
        assert(ok,"counter invocation failed")
        return true
    end
    return window
end

return Jump

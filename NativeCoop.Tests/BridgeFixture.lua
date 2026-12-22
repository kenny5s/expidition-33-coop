-- UE4SS surface observed at the menu, with simulated gameplay values.
Key = {F8=8,F9=9}
keys = {}
function RegisterKeyBind(k, cb) keys[k]=cb end
function RegisterHook() return 1,2 end
function RegisterLoadMapPreHook(cb) beforeLoad=cb end
function RegisterLoadMapPostHook(cb) afterLoad=cb end
function ExecuteInGameThread(cb) cb() end
function LoopAsync(ms, cb) assert(ms==50) poll=cb end
function print(s) message=s end
function tick()
    poll()
    assert(not message:find("paused"),message)
end

function fname(s)
    return {ToString=function() return s end}
end
function object(id, name)
    return {IsValid=function() return true end, GetAddress=function() return id end,
        GetFName=function() return fname(name) end, GetWorld=function() return world end}
end

world = object(1, "Lumiere")
local gi = object(2, "GI")
gi.CurrentCharacterWorld = fname("Verso")
pawn = object(3, "Pawn")
function pawn:GetClass() return object(4,"Verso_C") end
function pawn:K2_GetActorLocation() return {X=0,Y=0,Z=0} end
function pawn:K2_GetActorRotation() return {Pitch=0,Yaw=0,Roll=0} end
function pawn:K2_SetActorLocationAndRotation(position,rotation) self.location=position end

pc=object(5,"PC")
pc.Pawn=pawn
pc.class="BP_jRPG_Controller_MainMenu_C"
pc.AC_jRPG_BattleManager=object(6,"BM")
pc.AC_jRPG_BattleManager.TurnCount=4
pc.AC_jRPG_BattleManager.CurrentTurn_CanChooseAction=true
function pc:GetClass() return object(7,self.class) end
function pc:IsInBattle() return self.fight==true end
function pc:GetControlRotation() return {Pitch=0,Yaw=0,Roll=0} end
function pc:SetControlRotation(aim) self.aim=aim end

actor=object(8,"Lune")
actor.BattleSpotIndex=1
actor.CurrentActionEffectNumber=0
pc.AC_jRPG_BattleManager.CurrentTurnCharacter=actor
actor.IsTurnActive=true
actor["Enemy?"],actor["Dead?"]=false,false
actor.AcquiredHeroTargets={}
actor.BattleManagerReference=pc.AC_jRPG_BattleManager
function actor:GetClass() return object(9,"Lune_C") end
stats=object(10,"stats")
actor.AC_jRPG_CharacterStats=stats
stats.CurrentHP,stats.CurrentAP,stats.CurrentInitiative=71.25,3.75,40
stats.bIsDeathQueuedForTurnEnd=false
stats.HasReceivedHitDuringCurrentSkill,stats.HasParriedAllHitsDuringCurrentSkill=false,false
stats.TargetedCharacters={}
function stats:SetHP(value) self.CurrentHP=value end
stats.CharacterHardcodedName=fname("Lune")
function FindAllOf(class) assert(class=="BP_jRPG_Character_Battle_Base_C") return {actor} end

function require(k)
    if k=="inventory" then return inventory end
    if k=="transitions" then return transitions end
    if k=="rolls" then return rolls end
    if k=="combat_trace" then return combat_trace end
    if k=="jump" then return jump end
    if k=="battle" then return battle end
    if k=="campaign" then return campaign end
    if k=="menu" then return menu end
    if k=="sync" then return sync end
    if k=="probe" then return function() end end
    if k=="bridge_config" then return {role=role,folder=""} end
    assert(k=="UEHelpers")
    return {GetGameInstance=function() return gi end,
        GetGameplayStatics=function() return {GetPlayerController=getControllerOverride or function() return pc end,
            SetGamePaused=function(_,level,value) assert(level==world) paused=value end,
            IsGamePaused=function(_,level) assert(level==world) return paused==true end} end}
end
-- In-memory bridge. No file or OS access from the script under test.
os={time=function() return 1000 end}
io={open=function(path,mode)
    if path=="combat-control.txt" then return end
    if mode=="wb" then
        if path=="choice.txt" then return {write=function(_,...) choice=table.concat({...}) end,close=function() end} end
        assert(path=="state.txt")
        return {write=function(_,...) line=table.concat({...}) end,close=function() end}
    end
    if path=="lobby.txt" then
        if lobby then return {read=function() return lobby end,close=function() end} end
        return
    end
    assert(path=="target.txt" and role=="join")
    if target then return {read=function() return target end,close=function() end} end
end}

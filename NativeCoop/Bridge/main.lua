local Helpers = require("UEHelpers")
local Sync = require("sync")
local Battle = require("battle")
local Config = require("bridge_config")
local Menu = require("menu")
local Campaign = require("campaign")
local Tx = require("transitions")
local Entry
local installedRole, launcher, menuError = Config.role, nil, false
local probe = require("probe")
local folder, guest = Config.folder, Config.role == "join"
local Trace = require("combat_trace")
Trace.install(folder)
local armed, pending, tick, lastApplied = false, false, 0, 0
local previous, controller, manager, roster, rosterTick = "", nil, nil, nil, 0
local loads, loading, worldId, mapName = 0, false, nil, "Unknown"

local function invalidate()
    Tx.leave()
    if Entry then Entry.reset() end
    Battle.reset()
    controller, manager, roster, worldId = nil, nil, nil, nil
    Menu.reset()
    menuError = false
    lastApplied = tick
end

local function mapKey()
    if loads == 0 then return mapName end
    return mapName .. "@" .. tostring(loads)
end

local function valid(object)
    return object and object:IsValid()
end

local function name(object)
    return object:GetFName():ToString()
end

-- Keep identifiers stable even when an Unreal name includes whitespace or punctuation.
local function token(s)
    return (s:gsub("[^%w_.%-]", function(c) return string.format("_x%02X", c:byte()) end))
end

local function flag(value)
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
end

-- Some enemies advance their hit counter without exposing CurrentBattleSkill.
-- Only an actively playing sequence with a named asset is usable as a cue.
local function enemySequence(active)
    local combo=active.CurrentComboSequence
    if not valid(combo) or not valid(combo.LevelSequenceActor) then return end
    local level=combo.LevelSequenceActor
    local player=level:GetSequencePlayer()
    if not valid(player) or not player:IsPlaying() then return end
    local asset=level:GetSequence()
    if not valid(asset) then return end
    local id=token(name(asset))
    if id~="" and id~="None" and #id<=156 then return "Seq."..id,level end
end

-- Compare stable class/asset names, never transient UObject addresses across PCs.
local function actionKey(active, owner)
    if not active then return "wait:-:-:0" end
    local skill = active.CurrentBattleSkill
    local label = "-"
    -- CanChooseAction can stay true while an ally's attack is resolving.
    -- An actual skill on the actor is stronger evidence than the manager flag.
    if valid(skill) then
        label = token((name(skill):gsub("_C_%d+$", "_C")))
    elseif flag(active["Enemy?"]) then
        local ok,key,level=pcall(enemySequence,active)
        if ok and key then label,skill=key,level end
    end
    if label=="-" and flag(manager.CurrentTurn_CanChooseAction) then
        return "choose:" .. owner .. ":-:0"
    end
    return "act:" .. owner .. ":" .. label .. ":" .. active.CurrentActionEffectNumber,skill
end

-- Damage can start and end between polls. Read the turn and effect at
-- the actual threshold call, using only this battle's known actor IDs.
local function rollAction(ids)
    if not valid(manager) then return end
    local current=manager.CurrentTurnCharacter
    if not valid(current) then current=manager.CurrentCharacter end
    if not valid(current) then return end
    local owner=ids[current:GetAddress()]
    if not owner then return end
    local turn=manager.TurnCount
    if type(turn)~="number" or turn%1~=0 or turn<0 then return end
    local key=actionKey(current,owner)
    return turn,key
end

local function battle(world, map)
    if not roster or tick - rosterTick >= 12 then
        roster = FindAllOf("BP_jRPG_Character_Battle_Base_C") or {}
        rosterTick = tick
    end
    local actors, active, owner = {}, nil, nil
    local current = manager.CurrentTurnCharacter
    if not valid(current) then current = manager.CurrentCharacter end
    for _, actor in ipairs(roster) do
        if valid(actor) and actor:GetWorld():GetAddress() == world:GetAddress()
            and valid(actor.BattleManagerReference)
            and actor.BattleManagerReference:GetAddress() == manager:GetAddress() then
            local class = token(name(actor:GetClass()))
            local index = actor.BattleSpotIndex
            local turn = flag(actor.IsTurnActive)
            local stats = actor.AC_jRPG_CharacterStats
            if not valid(stats) then
                return nil, class .. " missing AC_jRPG_CharacterStats"
            end
            -- The dummy actor has slot -1. Use it only as part of a unique identity.
            if type(index) ~= "number" or index % 1 ~= 0 or index < -2147483648 or index > 2147483647 then
                return nil, class .. " invalid BattleSpotIndex (" .. type(index) .. ")"
            end
            if turn == nil then
                return nil, class .. " invalid IsTurnActive (" .. type(actor.IsTurnActive) .. ")"
            end
            local id = class .. "." .. string.format("%d",index) .. "." .. token(stats.CharacterHardcodedName:ToString())
            if actors[id] then return nil, "ambiguous battle slot " .. id end
            if valid(current) and current:GetAddress() == actor:GetAddress() then
                active, owner = actor, id
            elseif not valid(current) and turn then
                if active then return nil, "ambiguous turn owner" end
                active, owner = actor, id
            end
            actors[id] = {object=actor, index=index, stats=stats, hp=stats.CurrentHP, ap=stats.CurrentAP,
                initiative=stats.CurrentInitiative, turn=turn and 1 or 0}
        end
    end
    if not next(actors) or (valid(current) and not active) then
        roster = nil
        return nil, "waiting for battle actors"
    end
    local action,skill=actionKey(active,owner)
    local frame={mode="B", map=map, world=world, actors=actors, round=manager.TurnCount, action=action,skill=skill,rollAction=rollAction}
    return Battle.capture(frame, owner, tick, guest)
end

local function capture()
    if armed and loading then return {mode="M", map=mapKey(), reason="loading"} end
    local gi = Helpers.GetGameInstance()
    if not valid(gi) then return nil, "waiting for game" end
    local world = gi:GetWorld()
    if not valid(world) then return nil, "waiting for map" end
    local address = world:GetAddress()
    if worldId and worldId ~= address then
        -- Fallback for world replacements that didn't go through LoadMap.
        Trace.leave()
        if armed then loads = loads + 1 end
        invalidate()
    end
    worldId, mapName = address, token(name(world))
    local map = mapKey()
    if not valid(controller) or controller:GetWorld():GetAddress() ~= world:GetAddress() then
        controller = Helpers.GetGameplayStatics():GetPlayerController(world, 0)
        manager, roster = nil, nil
    end
    if not valid(controller) then return nil, "loading " .. map end
    if not menuError and tick%2==0 then
        local ok, err=pcall(Menu.draw,world,controller,mapName=="Level_MainMenu",tick,Battle.hint)
        if not ok then
            print("[NativeCoop] menu unavailable "..tostring(err).."\n")
            menuError=true
        end
    end
    local label = map .. " " .. name(controller:GetClass())
    if not loading and name(controller:GetClass())=="BP_jRPG_Controller_World_C" then
        pcall(Trace.world,controller)
    end
    if not armed then
        if Campaign.solo() and not loading and name(controller:GetClass())=="BP_jRPG_Controller_World_C" and
            valid(controller.Pawn) and controller:IsInBattle()==false then
            Campaign.observe({mode="W"})
        end
        return nil, "standby " .. label
    end
    if flag(Helpers.GetGameplayStatics():IsGamePaused(world)) and not Tx.holding() and not Tx.turnHeld()
        and not Tx.gradeHeld() and not Tx.forcedHeld() and not Battle.worldHeld(world) then
        return {mode="M", map=map, reason="pause"}
    end
    if name(controller:GetClass()) ~= "BP_jRPG_Controller_World_C" then
        return nil, "waiting for world " .. label
    end
    local inBattle = controller:IsInBattle()
    if inBattle == true then
        Battle.enter()
        manager = controller.AC_jRPG_BattleManager
        if not valid(manager) then return nil, "waiting for battle manager" end
        if Campaign.active() then
            local result=Battle.results(manager,Tx.reportingVictory())
            if result then result.map=map return result end
        end
        return battle(world, map)
    end
    if inBattle ~= false then return nil, "unknown battle phase" end
    Battle.leave()
    roster = nil
    local pawn = controller.Pawn
    if not valid(pawn) then return nil, "waiting for pawn" end
    local leader = token(name(pawn:GetClass())) .. "." .. token(gi.CurrentCharacterWorld:ToString())
    return {mode="W", map=map, actor=pawn, pawn=leader, pc=controller,outcome=Battle.outcome,
        pos=pawn:K2_GetActorLocation(), rot=pawn:K2_GetActorRotation(), aim=controller:GetControlRotation()}
end

local function report(text)
    if previous ~= text then
        print("[NativeCoop] " .. text .. "\n")
        previous = text
    end
end

local function publish(data)
    local file = io.open(folder .. "state.txt", "wb")
    if not file then return end
    file:write(tick, " ", data, " ", tick, "\n")
    file:close()
end

local function update()
    tick = tick + 1
    if tick==1 or tick%2==0 or Battle.waiting() or Tx.pending() or Tx.gradeHeld() then
        local current=Menu.read(folder)
        if current or launcher then
            local connected=current and (current.page=="paired" or current.page=="campaignhost" or current.page=="campaignjoin") or false
            if armed~=connected or (current and launcher and current.id~=launcher.id) then
                Tx.reset()
                if Entry then Entry.reset() end
                Battle.reset()
                armed, loads, lastApplied = connected, 0, tick
                publish("idle")
            end
            Config.role = connected and current.role or installedRole
            guest = Config.role=="join"
            launcher=current
            if not loading and not Campaign.waitingForWorld() then
                local ok,err=pcall(Campaign.poll,current,Helpers.GetGameInstance())
                if not ok then
                    Campaign.failed()
                    print("[NativeCoop] campaign unavailable "..tostring(err).."\n")
                end
            end
        end
    end
    if Campaign.waitingForWorld() then
        lastApplied=tick
        publish("idle waiting for campaign")
        return
    end
    local frame, message = capture()
    if armed and Battle.failed() then frame={mode="M",map=mapKey(),reason="conflict"} end
    if not Campaign.solo() then Campaign.observe(frame) end
    if Campaign.active() and not Campaign.ready() then
        Battle.release()
        lastApplied=tick
        publish("idle waiting for campaign")
        return
    end
    local settings=armed and launcher and launcher.defense
    local entryHint,entryWaiting
    if Campaign.active() then
        Entry=Entry or require("encounter")
        local accepted
        Tx.begin(controller,frame,guest,tick)
        if settings and settings.freeze or Tx.failed() or Battle.failed() then
            Battle.release()
            Entry.freeze(controller)
            Tx.freeze()
            Battle.hint="Campaign stopped. Restart from the host checkpoint."
            lastApplied=tick
            publish(mapKey().." M conflict")
            return
        end
        accepted,entryHint,entryWaiting=Entry.step(controller,frame,settings,guest,tick,Tx)
        if not accepted then
            Battle.release()
            lastApplied=tick
            publish(mapKey().." M conflict")
            return
        end
    end
    if not Battle.armRolls(frame,settings and settings.seed) then
        Battle.release()
        lastApplied=tick
        publish(mapKey().." M conflict")
        return
    end
    local defense=Battle.controls(frame,settings,function()
        return Helpers.GetGameplayStatics():GetPlayerController(controller:GetWorld(),1)
    end,tick,Helpers.GetGameInstance)
    if entryHint then Battle.hint=entryHint end
    if Battle.failed() then
        Battle.release()
        lastApplied=tick
        publish(mapKey().." M conflict")
        return
    end
    if defense==false then
        lastApplied=tick
        publish("idle waiting for valid combat observations")
        return
    end
    if not frame then
        lastApplied=tick
        if armed then
            publish("idle " .. message)
        elseif tick == 1 or tick % 20 == 0 then
            publish("idle")
        end
        return report(message)
    end
    if not Battle.receipt(frame,settings,tick) then
        lastApplied=tick
        publish(Battle.failed() and mapKey().." M conflict" or "idle waiting for hit callbacks")
        return
    end
    if frame.trial then frame.combat.header=frame.combat.header..frame.trial end
    local packet=Sync.packet(frame)
    if Campaign.active() and not loading then
        Tx.turn(frame,entryWaiting,tick)
        Tx.step(settings,tick)
        if Tx.gradeHeld() then Battle.hint="Synchronizing attack QTE" end
        if Tx.forcedHeld() then Battle.hint="Synchronizing forced action" end
        packet=packet..Tx.wire(tick)
    end
    if #packet>4096 then
        Battle.release()
        publish(mapKey().." M conflict")
        return
    end
    publish(packet)
    if frame.mode == "M" or frame.mode == "V" or Tx.pending() then
        lastApplied = tick
        return report(Config.role .. " " .. frame.map .. " " .. (frame.reason or frame.screen or "script"))
    end
    if guest then
        local file = io.open(folder .. "target.txt", "rb")
        if file then
            local line = file:read(4200) or ""
            file:close()
            local stamp, ack, data = line:match("^(%d+) (%d+) ([^\r\n]+)\n$")
            ack = tonumber(ack)
            -- Accept only a correction for a recent, previously unacknowledged local frame.
            local maxAge = frame.mode == "W" and 2 or 6
            if ack and ack > lastApplied and ack <= tick and tick-ack <= maxAge
                and math.abs(os.time()-tonumber(stamp)) <= 1 then
                lastApplied = ack
                local ok,why=Sync.correct(frame, data)
                if not ok then return report(why or "correction rejected") end
                if why then return report(why) end
            end
        end
    end
    local phase = frame.action and (" " .. frame.round .. " " .. frame.action) or ""
    report(Config.role .. " " .. frame.map .. " " .. frame.mode .. phase)
end

-- The hooks run on the game thread. Never read objects from the outgoing world.
-- Keep the new number on every subsequent frame, even if the load was too fast
-- for the companion to see the transient loading message.
if RegisterLoadMapPreHook and RegisterLoadMapPostHook then
    RegisterLoadMapPreHook(function()
        Trace.leave()
        Campaign.before()
        invalidate()
        loading = true
        if armed then
            loads = loads + 1
            tick = tick + 1
            publish(mapKey() .. " M loading")
            report(Config.role .. " " .. mapKey() .. " loading")
        end
    end)
    RegisterLoadMapPostHook(function()
        Campaign.after()
        invalidate()
        loading = false
    end)
end

if Key.F7 then RegisterKeyBind(Key.F7, function()
    ExecuteInGameThread(function()
        if armed and launcher and launcher.page=="campaignhost" and not loading and valid(controller)
            and name(controller:GetClass())=="BP_jRPG_Controller_World_C" then
            if not Tx.pending() and launcher.defense and launcher.defense.reload==loads and launcher.defense.approved and
                launcher.defense.approved<=tick and tick-launcher.defense.approved<=6 and
                not controller:IsAnyMenuVisible() and not controller.BP_DialogueSystemComponent:HasActiveDialogue() and
                controller:IsInBattle()==false and not controller:IsInBattleBeginTransition() then
                Campaign.reload()
            else
                print("[NativeCoop] F7 needs both players in synchronized exploration.\n")
            end
        end
    end)
end) end

RegisterKeyBind(Key.F8, function()
    ExecuteInGameThread(function()
        if launcher then return end
        armed = not armed
        Battle.reset()
        loads = 0
        lastApplied = tick
        if not armed then
            tick = tick + 1
            publish("idle")
        end
        report(armed and "armed" or "standby")
    end)
end)

RegisterKeyBind(Key.F9, function()
    if not armed then ExecuteInGameThread(probe) end
end)

print("[NativeCoop] ready, lobby syncs automatically, manual CLI uses F8\n")
LoopAsync(50, function()
    if pending then return false end
    pending = true
    ExecuteInGameThread(function()
        if not loading and not Campaign.waitingForWorld() then Trace.poll() end
        local ok, err = pcall(update)
        if not ok then
            pcall(Battle.release)
            publish("idle bridge error. Check UE4SS.log")
            report("paused " .. tostring(err))
        end
        pending = false
    end)
    return false
end)

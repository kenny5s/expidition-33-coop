-- The bridge never evaluates network data or accepts object paths or property names.
local Sync = {}

local function finite(n, limit)
    return n and n == n and math.abs(n) <= limit
end

local function fields(s)
    local out = {}
    for v in s:gmatch("%S+") do out[#out + 1] = v end
    return out
end

-- Correct from the actual position when the game consumes the sample. A
-- controller can keep moving the pawn between capture and this 50 ms tick.
local function turn(current, target)
    local delta = (target - current + 180) % 360 - 180
    if math.abs(delta) <= 0.5 then return current end
    local step = math.max(-12, math.min(12, delta * 0.35))
    return (current + step + 180) % 360 - 180
end

local function follow(frame, f)
    local pos, rot, aim = frame.pos, frame.rot, frame.aim
    local dx, dy, dz = f[4]-pos.X, f[5]-pos.Y, f[6]-pos.Z
    local distance = math.sqrt(dx*dx + dy*dy + dz*dz)
    if distance > 2500 then return false end

    -- Leave small differences to local movement. During recovery close a
    -- quarter of the gap, with a single limit on the whole 3D displacement.
    local gain = distance > 12 and math.min(0.25, 30 / distance) or 0
    if gain > 0 or math.abs((f[8]-rot.Yaw+180)%360-180) > 5 then
        frame.actor:K2_SetActorLocationAndRotation(
            {X=pos.X+dx*gain, Y=pos.Y+dy*gain, Z=pos.Z+dz*gain},
            {Pitch=turn(rot.Pitch,f[7]), Yaw=turn(rot.Yaw,f[8]), Roll=turn(rot.Roll,f[9])}, false, {}, true)
    end
    local pitch, heading = turn(aim.Pitch, f[10]), turn(aim.Yaw, f[11])
    if pitch ~= aim.Pitch or heading ~= aim.Yaw then
        frame.pc:SetControlRotation({Pitch=pitch, Yaw=heading, Roll=0})
    end
    return true
end

function Sync.packet(frame)
    local head = frame.map .. " " .. frame.mode
    if frame.mode == "M" then return head .. " " .. frame.reason end
    if frame.mode == "V" then
        return head.." "..frame.sample.." "..frame.screen.." "..(frame.outcome or "-")
    end
    if frame.mode == "W" then
        local pos, rot, aim = frame.pos, frame.rot, frame.aim
        return string.format("%s %s %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f",
            head, frame.pawn, pos.X, pos.Y, pos.Z, rot.Pitch, rot.Yaw, rot.Roll, aim.Pitch, aim.Yaw)
            .. (frame.outcome and " "..frame.outcome or "")
            .. (frame.sample and " +"..frame.sample or "")
    end
    if frame.mode == "B" then
        local entries = {}
        local ids = frame.combat and frame.combat.ids or {}
        if not frame.combat then
            for id in pairs(frame.actors) do ids[#ids+1]=id end
            table.sort(ids)
        end
        for i,key in ipairs(ids) do
            local actor = frame.actors[key]
            entries[i] = string.format("%s:%.6f:%.6f:%d:%.6f", key, actor.hp,
                actor.ap, actor.turn, actor.initiative)
        end
        local marker = frame.combat and (" " .. frame.combat.header) or ""
        return head .. " " .. frame.round .. " " .. frame.action .. marker .. " " .. table.concat(entries, " ")
    end
    return head
end

-- Construct and validate the entire correction before mutating the local game.
function Sync.correct(frame, data)
    if #data > 4096 then return false end
    local f = fields(data)
    if f[1] ~= frame.map or f[2] ~= frame.mode then return false end
    if frame.mode == "W" then
        if frame.sample and f[#f]:match("^%+%d+$") then table.remove(f) end
        if #f ~= (frame.outcome and 12 or 11) or f[3] ~= frame.pawn or f[12] ~= frame.outcome then return false end
        for i = 4, 11 do
            f[i] = tonumber(f[i])
            if not finite(f[i], i < 7 and 100000000 or 3600) then return false end
        end
        return follow(frame, f)
    end
    local first = frame.combat and 6 or 5
    if frame.mode ~= "B" or #f < first or #f > first+31 or tonumber(f[3]) ~= frame.round
        or f[4] ~= frame.action or frame.action == "wait:-:-:0" then return false end
    local changes = {}
    for i = first, #f do
        local id, hp, ap, turn, initiative =
            f[i]:match("^([%w_.%-]+):([%d.]+):([%d.]+):([01]):([%d.%-]+)$")
        local actor = frame.actors[id]
        hp, ap, initiative = tonumber(hp), tonumber(ap), tonumber(initiative)
        if not actor or changes[id] or not finite(hp, 2147483647) or not finite(ap, 999)
            or not finite(initiative, 10000000)
            or (not frame.combat and (hp == 0) ~= (actor.hp == 0)) or tonumber(turn) ~= actor.turn
            or (frame.combat and frame.combat.ids[i-first+1] ~= id) then return false end
        changes[id] = {hp=hp, ap=ap, initiative=initiative}
    end
    for id in pairs(frame.actors) do if not changes[id] then return false end end
    if frame.combat then return require("battle").install(frame, f[5], changes) end
    for id, change in pairs(changes) do
        local actor = frame.actors[id]
        -- A zero-HP row can be a dummy or an actor waiting for the game to handle a KO.
        if actor.hp > 0 then
            if math.abs(actor.hp-change.hp) > 0.00001 then actor.stats.CurrentHP = change.hp end
            if math.abs(actor.ap-change.ap) > 0.00001 then actor.stats.CurrentAP = change.ap end
            if math.abs(actor.initiative-change.initiative) > 0.001 then
                actor.stats.CurrentInitiative = change.initiative
            end
        end
    end
    return true
end

return Sync

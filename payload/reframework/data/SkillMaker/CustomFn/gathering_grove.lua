-- Grove — SkillMaker CustomFn
-- Places six harvestable plants through Nick's gimmick spawner.
-- The earlier prefab copy spawned the logic object without its mesh.
-- Casting again removes the previous ring once those plants have appeared.

if not Owner then
    print("[GatheringGrove] no owner")
    pcall(function() log.info("[GatheringGrove] no owner") end)
    return
end
if Node._grove_cast then return end
Node._grove_cast = true

local COUNT = 6
local RADIUS = 2.7
local PLANTS = {
    "gm82_009_01 - Greenwarish",
    "gm82_009_02 - Grandpetal",
    "gm82_009_03 - Pitywort",
    "gm82_009_04 - Morningtide",
    "gm82_009_05 - Syrupwort leaf",
    "gm82_009_06 - Goldthistle",
}

local function say(msg)
    print("[GatheringGrove] " .. msg)
    pcall(function() log.info("[GatheringGrove] " .. msg) end)
end

-- The previous grove frame hook only keeps working while hook_ver matches.
_G.GatheringGrove = { hook_ver = -1 }

local spawner = NickCore and NickCore.gimmickSpawner
if not spawner or not spawner.spawn_gimmick then
    say("Nick's gimmick spawner is not loaded")
    return
end

local function scene()
    local ok, current = pcall(function()
        return sdk.call_native_func(
            sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"),
            "get_CurrentScene")
    end)
    return ok and current or nil
end

local function universal(pos)
    local current = scene()
    if current == nil then return nil end
    local ok, upos = pcall(function() return current:toUniversalPosition(pos) end)
    return ok and upos or nil
end

local function ground_at(x, y, z)
    local ok, func = pcall(require, "_SharedCore/Functions")
    if not ok or not func or not func.cast_ray then
        return Vector3f.new(x, y, z)
    end
    -- Start just above the feet and only keep hits at or below them.
    -- The old ray began 3m up and planted on the first collision it met.
    local owner_go = nil
    pcall(function() owner_go = Owner:get_GameObject() end)
    local owner_addr = nil
    pcall(function() owner_addr = owner_go and owner_go:get_address() end)
    local from = Vector3f.new(x, y + 0.35, z)
    local to = Vector3f.new(x, y - 20.0, z)
    local best = nil
    for layer = 0, 15 do
        local cast_ok, hits = pcall(func.cast_ray, from, to, layer, 0)
        if cast_ok and hits then
            for _, hit in ipairs(hits) do
                local go, pos = hit[1], hit[2]
                local addr = nil
                pcall(function() addr = go and go:get_address() end)
                if pos and pos.y and pos.y <= y + 0.2 and pos.y > y - 15.0 and addr ~= owner_addr then
                    if best == nil or pos.y > best then
                        best = pos.y
                    end
                end
            end
        end
    end
    if best then
        return Vector3f.new(x, best + 0.02, z)
    end
    return Vector3f.new(x, y, z)
end

local function destroy_go(go)
    if go == nil then return end
    pcall(function()
        if go.get_Valid == nil or go:get_Valid() then
            go:destroy(go)
        end
    end)
end

local previous = _G.VerdantGrovePlants
if type(previous) == "table" then
    for _, handle in ipairs(previous) do
        destroy_go(handle and handle.go)
    end
end

local xform = Owner:get_Transform()
local origin = xform:get_Position()
local yaw0 = 0
local rotation = nil
pcall(function()
    rotation = xform:get_Rotation()
    local fwd = xform:get_WorldMatrix()[2]
    yaw0 = math.atan(fwd.x, fwd.z)
end)

local handles = {}
for i = 1, COUNT do
    local name = PLANTS[((i - 1) % #PLANTS) + 1]
    local ang = yaw0 + (i - 1) * (math.pi * 2 / COUNT)
    local pos = ground_at(
        origin.x + math.sin(ang) * RADIUS,
        origin.y,
        origin.z + math.cos(ang) * RADIUS)
    if i == 1 then
        say(string.format("ground is %.2f below your feet", origin.y - pos.y))
    end
    local uni = universal(pos)
    if uni == nil then
        say(name .. " has no universal position")
    else
        local handle = spawner.spawn_gimmick(name, uni, rotation)
        if handle then
            handles[#handles + 1] = handle
            say("asked " .. name)
        else
            say("spawner refused " .. name)
        end
    end
end

_G.VerdantGrovePlants = handles
say("asked for " .. tostring(#handles) .. " plants")

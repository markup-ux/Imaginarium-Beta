-- Resolve numbered ice geometry, terrain splats and audio from the original timed records.
local M = {}
local feet = 0.3048
local decal_ids = {["iceslick.tga"] = 0x41465843, ["splat_electricring.tga"] = 0x42465843}
local sound_ids = {ice7 = 1, ice1_loop = 2, chillingtouch3 = 3, coldblast2 = 4,
    cold_loop = 5, frost = 6, chillhands = 7, blizzard = 8, ice9 = 9, freezeray2 = 10, ice8 = 11, bittericethrow3 = 12}
local serial = 0
local armor_ids = {HIPS = 0x5c465843, ULEGR = 0x5d465843, ULEGL = 0x5e465843, LLEGL = 0x5f465843, LLEGR = 0x60465843, CHEST = 0x61465843, UARML = 0x62465843, UARMR = 0x63465843, HEAD = 0x64465843, LARMR = 0x65465843, LARML = 0x66465843}

local function model_id(name)
    if name == "FX_TmpCtrlWisp01" then return 0x67465843 end
    if name == "FX_IceBlast" then return 0x69465843 end
    if name == "FX_IceBolt" then return 0x6a465843 end
    local armor = name:match("^FX_IceArmor_(%a+)$")
    if armor then return armor_ids[armor] end
    local wall = tonumber(name:match("^FX_IceWall_(%d%d)$"))
    if wall and wall >= 1 and wall <= 12 then return ((0x42 + wall) << 24) | 0x465843 end
    local chunk = tonumber(name:match("^IceChunk_(%d%d)$"))
    if chunk and chunk >= 1 and chunk <= 13 then return ((0x4e + chunk) << 24) | 0x465843 end
end

function M.compile(fx, effects, behaviors, name, phase)
    local resources = {}
    for _, event in ipairs(fx.effect_events(effects, name, phase)) do
        local geometry = fx.event_assets(event)
        local decals, sounds, life = fx.event_media(event)
        local attachment = event.attachment
        for _, mesh in ipairs(geometry) do
            local id = model_id(mesh)
            if id then
                resources[#resources + 1] = {at = event.at, anchor = attachment, id = id, life = life,
                    stops_at_impact = phase == "projectile",
                    behavior = fx.behavior(behaviors, event.behavior)}
            end
        end
        for _, texture in ipairs(decals) do
            local id = decal_ids[texture:lower()]
            if id and event.behavior:sub(1, 1) == ":" then
                local behavior = fx.behavior(behaviors, "powers/coldcontrol/" .. event.behavior:sub(2))
                resources[#resources + 1] = {at = event.at, anchor = attachment, id = id, life = life,
                    behavior = behavior, flat = true}
            end
        end
        for _, sound in ipairs(sounds) do
            local id = sound_ids[sound.name]
            if id then
                resources[#resources + 1] = {at = event.at, anchor = attachment, sound = id,
                    loop = sound.name:sub(-5) == "_loop", sound_data = sound, life = life}
            end
        end
    end
    return resources
end

local function scale_at(behavior, axis, clock)
    local start, finish, rate = behavior.scale[axis], behavior.end_scale[axis], behavior.scale_rate[axis]
    if rate <= 0 or finish == 0 then return start end
    local age = clock
    if behavior.scale_time[axis] > 0 then age = math.min(age, behavior.scale_time[axis]) end
    local cap = math.max(start, finish)
    local value = math.min(cap, start * rate ^ math.min(age, 200))
    return math.max(math.min(start, finish), value)
end

function M.player(resources, duration)
    local voices = {}
    for index, entry in ipairs(resources) do
        if entry.sound then
            serial = serial % 16000000 + 1
            voices[index] = serial
        end
    end
    return function(tick, anchors, listener, draw, play, arrived)
        for index, entry in ipairs(resources) do
            local age = tick - entry.at
            local anchor = anchors[entry.anchor]
            if age >= 0 and anchor then
                if entry.sound then
                    local life = entry.loop and math.min(duration - entry.at, entry.life or math.huge) or 10
                    if age <= life then
                        local s = entry.sound_data
                        local dist = math.sqrt((anchor.x - listener.x)^2 + (anchor.y - listener.y)^2 +
                            (anchor.z - listener.z)^2) / feet
                        local gain = dist <= s.radius and 1 or math.max(0, 1 - (dist - s.radius) / math.max(s.fade, 1))
                        play(entry.sound, voices[index], s.volume * gain, entry.loop)
                    end
                else
                    local b = entry.behavior
                    local life = entry.life or (b.lifespan > 0 and b.lifespan or duration - entry.at)
                    if age < life + b.fade_out and not (entry.stops_at_impact and arrived) then
                        local fade_in = b.fade_in > 0 and math.min(age / b.fade_in, 1) or 1
                        local fade_out = b.fade_out > 0 and math.min(1, (life + b.fade_out - age) / b.fade_out) or 1
                        local opacity = fade_in * fade_out * (b.alpha > 0 and b.alpha / 255 or 1)
                        if opacity > 0 then
                            local point = {x = anchor.x + b.offset[1] * feet,
                                y = anchor.y + b.offset[2] * feet, z = anchor.z + b.offset[3] * feet, rotation = anchor.rotation}
                            local size = {scale_at(b, 1, age) * feet, scale_at(b, 2, age) * feet,
                                scale_at(b, 3, age) * feet}
                            draw(entry, point, size, opacity)
                        end
                    end
                end
            end
        end
    end
end

return M

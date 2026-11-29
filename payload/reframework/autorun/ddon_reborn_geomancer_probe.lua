local wind_effect_pattern = "vfx/effects/ddon_reborn/geomancer_fullbody_wind_%03d.efx"
local butterfly_effect = "vfx/effects/gimmic/gm80/129/13_gm80_129_000_00.efx"
local bird_effect = "vfx/effects/gimmic/gm80/134/13_gm80_134_000_00.efx"
local bolt_effect = "vfx/effects/character/ch03/ns/13_ch03_ns_001_01.efx"
local chant_lengths = {60, 75, 90, 105, 120, 135, 150, 165, 180, 195, 210, 225, 240, 255, 270, 285, 300, 315, 330, 345, 360}
local hold_frames = 120
local default_chant = 7
local plant_meshes = {
{points={{0.00281,-0.01404,-0.07882},{0.01227,-0.01682,-0.06137},{0.00931,-0.01296,-0.07998},{0.00374,-0.01698,-0.06066},{-0.00480,-0.01714,-0.05995},{-0.00369,-0.01512,-0.07766},{0.00247,-0.01887,-0.04231},{0.01287,-0.01970,-0.04247},{-0.00793,-0.01804,-0.04215},{0.00258,-0.01865,-0.02059},{-0.01329,-0.01706,-0.02243},{0.01845,-0.02229,-0.01874},{0.00243,-0.01955,0.00162},{-0.01844,-0.01574,-0.00343},{0.02330,-0.02337,0.00667},{0.00095,-0.01761,0.02744},{-0.02216,-0.01192,0.02220},{0.02406,-0.02330,0.03268},{0.00000,-0.01022,0.04792},{-0.02524,-0.00226,0.04216},{-0.00075,0.00139,0.06144},{0.02254,-0.00779,0.07003},{0.02524,-0.01818,0.05367},{-0.02404,0.01057,0.05285},{-0.02106,0.02337,0.05840},{0.00045,0.01377,0.06919},{0.02196,0.00418,0.07998},{0.00281,-0.01404,-0.07882},{0.00931,-0.01296,-0.07998},{0.01227,-0.01682,-0.06137},{0.00374,-0.01698,-0.06066},{-0.00480,-0.01714,-0.05995},{-0.00369,-0.01512,-0.07766},{0.01287,-0.01970,-0.04247},{0.00247,-0.01887,-0.04231},{-0.00793,-0.01804,-0.04215},{0.00258,-0.01865,-0.02059},{-0.01329,-0.01706,-0.02243},{0.01845,-0.02229,-0.01874},{0.00243,-0.01955,0.00162},{-0.01844,-0.01574,-0.00343},{0.02330,-0.02337,0.00667},{0.00095,-0.01761,0.02744},{-0.02216,-0.01192,0.02220},{0.02406,-0.02330,0.03268},{0.00000,-0.01022,0.04792},{-0.02524,-0.00226,0.04216},{0.02524,-0.01818,0.05367},{0.02254,-0.00779,0.07003},{-0.00075,0.00139,0.06144},{-0.02404,0.01057,0.05285},{0.02196,0.00418,0.07998},{0.00045,0.01377,0.06919},{-0.02106,0.02337,0.05840}},faces={{1,2,3,2779468,255},{1,4,2,2713419,255},{5,4,1,3571040,255},{5,1,6,2647882,255},{2,4,7,3571040,255},{2,7,8,3175254,255},{9,7,4,4098668,255},{9,4,5,3504990,255},{8,7,10,3637090,255},{11,10,7,3966825,255},{11,7,9,3438940,255},{8,10,12,3373147,255},{13,10,11,4164718,254},{12,10,13,3702883,255},{13,11,14,3504990,255},{15,13,16,3768933,255},{17,16,13,3966825,255},{17,13,14,3438940,255},{12,13,15,3439197,255},{15,16,18,3702883,255},{19,16,17,4164461,255},{18,16,19,4164461,255},{19,17,20,3966825,255},{19,21,22,4164718,255},{19,22,23,4559990,255},{24,21,19,3966826,255},{24,19,20,4560247,255},{18,19,23,3966825,255},{22,21,26,4296304,255},{28,29,30,2779468,255},{28,30,31,2713419,255},{32,33,28,2647882,255},{32,28,31,3571040,255},{30,34,35,3175254,255},{30,35,31,3571040,255},{36,32,31,3504990,255},{36,31,35,4098668,255},{34,37,35,3637090,255},{38,36,35,3438940,255},{38,35,37,3966825,255},{34,39,37,3373147,255},{40,38,37,4164718,254},{39,40,37,3702883,255},{40,41,38,3504990,255},{42,43,40,3768933,255},{44,41,40,3438940,255},{44,40,43,3966825,255},{39,42,40,3439197,255},{42,45,43,3702883,255},{46,44,43,4164461,255},{45,46,43,4164461,255},{46,47,44,3966825,255},{46,48,49,4559990,255},{46,49,50,4164718,255},{51,47,46,4560247,255},{51,46,50,3966826,255},{45,48,46,3966825,255},{49,53,50,4296304,255}}},
{points={{-0.00952,0.01004,0.04481},{0.00317,0.00042,0.02874},{-0.01433,0.01308,0.03219},{0.00184,0.00811,0.01612},{-0.01659,0.01693,0.01541},{0.00381,-0.00616,0.03721},{-0.00198,0.00515,0.05425},{0.02342,0.00536,0.02132},{0.02241,0.01397,0.01375},{0.00089,0.01396,0.00224},{0.02078,0.01872,0.00152},{-0.01793,0.02039,0.00049},{0.01943,0.02231,-0.01141},{-0.00015,0.01803,-0.01173},{-0.02041,0.02138,-0.01362},{-0.00100,0.01893,-0.02781},{0.01843,0.02405,-0.02715},{-0.02149,0.02034,-0.02968},{0.01720,0.02564,-0.04295},{-0.00198,0.01999,-0.04383},{-0.02243,0.01970,-0.04581},{-0.00310,0.02207,-0.05969},{0.01609,0.02750,-0.05878},{-0.02342,0.02085,-0.06177},{0.02071,-0.00582,0.02365},{0.00516,-0.01400,0.04520},{0.00320,-0.00165,0.06177},{0.00763,-0.02167,0.05287},{0.01682,-0.02750,0.03423},{0.01685,-0.01818,0.02753},{-0.00952,0.01004,0.04481},{-0.01433,0.01308,0.03219},{0.00317,0.00042,0.02874},{0.00184,0.00811,0.01612},{-0.01659,0.01693,0.01541},{0.00381,-0.00616,0.03721},{-0.00198,0.00515,0.05425},{0.02342,0.00536,0.02132},{0.02241,0.01397,0.01375},{0.00089,0.01396,0.00224},{0.02078,0.01872,0.00152},{-0.01793,0.02039,0.00049},{0.01943,0.02231,-0.01141},{-0.00015,0.01803,-0.01173},{-0.02041,0.02138,-0.01362},{-0.00100,0.01893,-0.02781},{0.01843,0.02405,-0.02715},{-0.02149,0.02034,-0.02968},{0.01720,0.02564,-0.04295},{-0.00198,0.01999,-0.04383},{-0.02243,0.01970,-0.04581},{-0.00310,0.02207,-0.05969},{0.01609,0.02750,-0.05878},{-0.02342,0.02085,-0.06177},{0.02071,-0.00582,0.02365},{0.00516,-0.01400,0.04520},{0.00320,-0.00165,0.06177},{0.00763,-0.02167,0.05287},{0.01682,-0.02750,0.03423},{0.01685,-0.01818,0.02753}},faces={{1,2,3,3307097,255},{4,5,3,3505247,255},{4,3,2,2779469,255},{1,6,2,2779469,255},{6,8,2,3703140,255},{9,4,2,3571040,255},{9,2,8,3966568,254},{10,5,4,2911568,255},{11,10,4,3505247,255},{11,4,9,4164461,255},{10,12,5,3703140,255},{13,14,10,3834726,254},{13,10,11,4164461,255},{14,12,10,3439197,255},{14,15,12,3966825,255},{15,14,16,3900519,255},{17,16,14,3834982,255},{17,14,13,3768676,255},{15,16,18,4098412,255},{19,20,16,3307097,122},{18,16,20,3571040,255},{6,25,8,4560504,255},{7,26,6,3043411,251},{26,25,6,4560247,254},{26,30,25,4559990,254},{31,32,33,3307097,255},{34,33,32,2779469,255},{34,32,35,3505247,255},{31,33,36,2779469,255},{36,33,38,3703140,255},{39,38,33,3966568,254},{39,33,34,3571040,255},{40,34,35,2911568,255},{41,39,34,4164461,255},{41,34,40,3505247,255},{40,35,42,3703140,255},{43,41,40,4164461,255},{43,40,44,3834726,254},{44,40,42,3439197,255},{44,42,45,3966825,255},{45,46,44,3900519,255},{47,43,44,3768676,255},{47,44,46,3834982,255},{45,48,46,4098412,255},{49,46,50,3307097,122},{48,50,46,3571040,255},{36,38,55,4560504,255},{37,36,56,3043411,251},{56,36,55,4560247,254},{56,55,60,4559990,254}}},
{points={{0.00231,0.00483,0.07212},{0.01731,-0.02670,0.12035},{0.01830,-0.01697,0.12035},{0.00769,0.01285,0.07212},{-0.00790,0.01140,0.02390},{0.00068,0.01910,0.02390},{-0.00764,-0.00012,-0.02412},{0.00630,0.00138,-0.02412},{-0.01161,0.00984,-0.07224},{-0.00110,0.00410,-0.07224},{-0.01268,0.01869,-0.12035},{-0.01830,0.02670,-0.12035},{0.00231,0.00483,0.07212},{0.01830,-0.01697,0.12035},{0.01731,-0.02670,0.12035},{0.00769,0.01285,0.07212},{-0.00790,0.01140,0.02390},{0.00068,0.01910,0.02390},{-0.00764,-0.00012,-0.02412},{0.00630,0.00138,-0.02412},{-0.01161,0.00984,-0.07224},{-0.00110,0.00410,-0.07224},{-0.01268,0.01869,-0.12035},{-0.01830,0.02670,-0.12035}},faces={{1,3,4,4890240,141},{5,4,6,5615505,95},{7,6,8,4560504,145},{9,8,10,4692347,63},{13,16,14,4890240,141},{17,18,16,5615505,95},{19,20,18,4560504,145},{21,22,20,4692347,63}}}
}
-- Geomancer cast cues. The shared playback probe passes observed MOT frames.
local active
local casting_time_index = default_chant
local hold_chant = false
local settings_file = "ddon_reborn_geomancer_settings.json"
local settings_message

local function select_geomancer_probe(probe)
    local selected = {}
    for key, value in pairs(probe) do selected[key] = value end
    local chant = chant_lengths[casting_time_index]
    selected.release = chant
    selected.last = chant + probe.recovery
    selected.motion_id = casting_time_index
    selected.hold = hold_chant
    return selected
end
local tau = math.pi * 2
local profiles = {
    {label = "Grass and plants", foliage = true, count = 7, limit = 16, speed = 1, height = .56,
        radius = .84, rate = 2.1},
    {label = "Magick Bolts", settings_key = "Magick Bolt glitter", glitter = true, resource = bolt_effect,
        count = 3, limit = 10, speed = 1, height = .87, radius = .80, rate = 2.65,
        scale = .34, depth = .134, refresh = 1.5},
    {label = "Butterflies", resource = butterfly_effect, count = 4, limit = 10, speed = 1, height = 1.08,
        radius = .89, rate = 1.18, scale = 1, refresh = 2.1},
    {label = "Birds", resource = bird_effect, count = 3, limit = 8, speed = 1, height = 1.63,
        radius = 1.12, rate = 1.05, scale = .48, refresh = 2.3},
}

local function bounded(value, minimum, maximum, fallback)
    return type(value) == "number" and value >= minimum and value <= maximum and value or fallback
end

for _, profile in ipairs(profiles) do
    profile.rise, profile.turns, profile.clockwise = .24, 1, false
end

local loaded, saved = pcall(function()
    if #fs.glob("ddon_reborn_geomancer_settings[.]json") > 0 then return json.load_file(settings_file) end
end)
if loaded and type(saved) == "table" and saved.version == 1 then
    for i, frames in ipairs(chant_lengths) do
        if frames == saved.chant then casting_time_index = i end
    end
    hold_chant = saved.hold == true
    if type(saved.effects) == "table" then
        for _, profile in ipairs(profiles) do
            local effect = saved.effects[profile.settings_key or profile.label]
            if type(effect) == "table" then
                profile.count = math.floor(bounded(effect.count, 0, profile.limit, profile.count))
                profile.speed = bounded(effect.speed, 0, 3, profile.speed)
                profile.height = bounded(effect.height, 0, 3, profile.height)
                profile.radius = bounded(effect.radius, .2, 3, profile.radius)
                profile.rise = bounded(effect.rise, 0, 2, profile.rise)
                profile.turns = bounded(effect.turns, .25, 4, profile.turns)
                profile.clockwise = effect.clockwise == true
            end
        end
    end
end

local function save_geomancer_settings()
    local effects = {}
    for _, profile in ipairs(profiles) do
        effects[profile.settings_key or profile.label] = {count = profile.count, speed = profile.speed, height = profile.height,
            radius = profile.radius, rise = profile.rise, turns = profile.turns, clockwise = profile.clockwise}
    end
    local ok, wrote = pcall(json.dump_file, settings_file,
        {version = 1, chant = chant_lengths[casting_time_index], hold = hold_chant, effects = effects})
    settings_message = ok and wrote and "Settings saved." or "Could not save settings."
end

local first_hold_id = #chant_lengths + 1

local function request_motion(test, layer, change_motion, id, frame, blend)
    test.motion_id = id
    test.motion_frame = frame
    test.motion_pending = true
    layer:call(change_motion, test.probe.bank, id, frame, blend, 1, 1)
end

local function drive_geomancer_motion(test, layer, change_motion)
    if test.ticks == 1 then
        request_motion(test, layer, change_motion, test.probe.motion_id, 0, 12)
    elseif not test.motion_pending then
        local release = test.probe.release
        if test.phase == "hold" and not test.hold then
            test.phase = "cast"
            test.frame = release - 2
            request_motion(test, layer, change_motion, test.probe.motion_id, test.frame, 6)
            log.info("[Geomancer] Resuming full-body release.")
        elseif test.phase == "cast" and test.hold and test.frame >= release - 6 then
            test.phase = "hold"
            request_motion(test, layer, change_motion, first_hold_id, 0, 6)
            log.info("[Geomancer] Looping the full-body chant until Release now.")
        elseif test.phase == "hold" and test.motion_frame >= hold_frames - 4 then
            local next_id = test.motion_id == first_hold_id and first_hold_id + 1 or first_hold_id
            request_motion(test, layer, change_motion, next_id, 0, 4)
        elseif layer:get_MotionBankID() ~= test.probe.bank or layer:get_MotionID() ~= test.motion_id then
            request_motion(test, layer, change_motion, test.motion_id, test.motion_frame, 6)
        end
    end
end

local function read_geomancer_frame(test, frame)
    local step = math.max(0, frame - test.motion_frame)
    if test.motion_pending or step > 0 then test.last_progress_tick = test.ticks end
    test.motion_pending = false
    test.motion_frame = frame
    test.fx_frame = test.fx_frame + step
    if test.phase == "cast" then test.frame = math.max(test.frame, frame) end
end

local function smooth(value)
    local x = math.max(0, math.min(1, value))
    return x * x * (3 - 2 * x)
end

local function stop_emitter(cast, emitter)
    if emitter and emitter.handle then
        cast.effects.stop(emitter.handle)
        emitter.handle = nil
    end
end

local function stop_geomancer()
    local cast = active
    active = nil
    if not cast then return end
    stop_emitter(cast, cast.wind)
    for _, group in ipairs(cast.groups) do
        for _, object in ipairs(group.objects) do stop_emitter(cast, object) end
    end
end

local function start_geomancer(test, player)
    stop_geomancer()
    test.hold = test.probe.hold
    test.phase = "cast"
    test.fx_frame = 0
    test.motion_frame = 0
    test.last_progress_tick = 0
    local groups = {}
    for index, profile in ipairs(profiles) do
        groups[index] = {clock = 0, height = profile.height, objects = {}}
    end
    active = {test = test, player = player, transform = player:get_GameObject():get_Transform(),
        effects = require("DragonCore.game.effectplayer"), groups = groups, wind = {}, time = 0,
        w_first = math.abs(Quaternion.new(1, 0, 0, 0).w) > .5}
end

local function play_effect(cast, emitter, resource, position, rotation, scale)
    local ok, handle, reason = pcall(cast.effects.play, resource,
        {position = position, rotation = rotation, scale = scale})
    if ok and handle then
        emitter.handle = handle
    else
        emitter.failed = true
        log.error("[Geomancer] " .. resource .. " could not start: " .. tostring(ok and reason or handle))
    end
end

local function update_wind(cast, origin, time, finish)
    local wind = cast.wind
    if wind.failed then return end
    local position = origin + Vector3f.new(0, .03, 0)
    local weight = smooth(time / .25) * (1 - smooth((time - (finish - .9)) / .9))
    local size = .7 * math.max(.015, weight)
    if not wind.handle then
        wind.long = cast.test.hold
        local chant = wind.long and 0 or cast.test.probe.release
        play_effect(cast, wind, wind_effect_pattern:format(chant), position, nil, .7)
    elseif cast.test.hold and not wind.long then
        stop_emitter(cast, wind)
        wind.long = true
        play_effect(cast, wind, wind_effect_pattern:format(0), position, nil, .7)
    end
    if wind.handle then
        wind.handle.tr:set_Position(position)
        wind.handle.tr:set_LocalScale(Vector3f.new(size, size, size))
    end
end

local function update_group(cast, group, profile, origin, time, delta, release)
    local drift = smooth((time - release) / .72)
    local strength = 1 - smooth((time - release) / .9)
    local count = (strength > 0 or profile.glitter and time < release + 1.6) and profile.count or 0
    local objects = group.objects
    for i = #objects, count + 1, -1 do
        stop_emitter(cast, objects[i])
        objects[i] = nil
    end
    for i = #objects + 1, count do
        objects[i] = {birth = time + (i - 1) % 5 * .055, trail = {}, next_spark = 0}
    end
    group.clock = group.clock + delta * profile.speed * (profile.clockwise and -1 or 1)
    group.height = group.height + (profile.height - group.height) * (1 - math.exp(-12 * delta))
    for i, object in ipairs(objects) do
        local age = time - object.birth
        if age >= 0 and not object.failed then
            local phase = i * 2.39996
            local orbit = group.clock * profile.rate
            local angle = phase + orbit + .16 * math.sin(orbit * 1.7 + phase)
            local climb = .5 - .5 * math.cos(orbit / profile.turns + phase)
            local radius = profile.radius + .09 * math.sin(orbit * 1.3 + phase) + drift * .30
            local altitude = (group.height + .10 * math.sin(phase) + profile.rise * (climb - .5))
                * smooth(age / .48) - drift * .13
            local position = origin + Vector3f.new(radius * math.cos(angle), math.max(.03, altitude),
                radius * math.sin(angle))
            if profile.foliage then
                object.position, object.azimuth, object.age = position, angle, age
                object.opacity = strength * smooth(age / .32)
            end
            if profile.glitter then
                local trail = object.trail
                while #trail > 0 and time - trail[1].time >= .72 do table.remove(trail, 1) end
                if time >= object.next_spark and strength > .05 then
                    object.next_spark = time + .032
                    local seed = time * 91 + i * 2.83
                    trail[#trail + 1] = {time = time, seed = seed, position = position +
                        Vector3f.new(.034 * math.sin(seed * 2.3), .047 * math.cos(seed * 1.3), .035 * math.sin(seed))}
                end
            end
            if profile.resource and strength > .015 then
                local yaw = profile.glitter and (-angle + (profile.clockwise and math.pi or 0)) * .5
                    or -angle * .5
                local rotation = cast.w_first and Quaternion.new(math.cos(yaw), 0, math.sin(yaw), 0)
                    or Quaternion.new(0, math.sin(yaw), 0, math.cos(yaw))
                local weight = math.max(.025, strength * smooth(age / .30))
                if not object.handle or time >= object.refresh then
                    stop_emitter(cast, object)
                    play_effect(cast, object, profile.resource, position, rotation, profile.scale * weight)
                    object.refresh = time + profile.refresh
                end
                if object.handle then
                    local tr = object.handle.tr
                    tr:set_Position(position)
                    tr:set_Rotation(rotation)
                    local size = profile.scale * weight
                    tr:set_LocalScale(Vector3f.new(size, size, (profile.depth or profile.scale) * weight))
                end
            end
        end
    end
end

local function observe_geomancer(test)
    local cast = active
    if not cast or cast.test ~= test then return end
    if not cast.player:get_Valid() then stop_geomancer() return end
    local time = test.fx_frame / 60
    local holding = test.hold or test.phase == "hold"
    local release = holding and math.huge or time + (test.probe.release - test.frame) / 60
    local finish = holding and math.huge or time + (test.probe.last - test.frame) / 60
    if time >= finish then stop_geomancer() return end
    local delta = math.max(0, time - cast.time)
    cast.time = time
    local origin = cast.transform:get_Position()
    update_wind(cast, origin, time, finish)
    for i, profile in ipairs(profiles) do
        update_group(cast, cast.groups[i], profile, origin, time, delta, release)
    end
end

local glitter_colors = {0xC6FDF5, 0x81D7FF, 0xFFB4DF, 0x82F0C5, 0xFFFFFF}

local function occlusion(origin, position, screen, center, scale, eye)
    if eye and scale > 1 then
        local rear = (position.x - origin.x) * (eye.x - origin.x) +
            (position.z - origin.z) * (eye.z - origin.z) < 0
        if rear and math.abs(screen.y - center.y) < scale * 1.45 then
            return smooth((math.abs(screen.x - center.x) / scale - .28) / .38)
        end
    end
    return 1
end

local function draw_plant(object, index, origin, center, scale, eye)
    if not object.position or object.opacity <= .01 then return end
    local center_screen = draw.world_to_screen(object.position)
    if not center_screen then return end
    local opacity = object.opacity * occlusion(origin, object.position, center_screen, center, scale, eye)
    if opacity <= .01 then return end
    local mesh = plant_meshes[1 + (index - 1) % #plant_meshes]
    local yaw = object.azimuth + object.age * 2.3 + index
    local roll = object.age * (index % 2 == 0 and -3.7 or 3.1) + index * .41
    local pitch = .54 + .52 * math.sin(object.age * 2.7 + index)
    local cy, sy, cr, sr, cp, sp = math.cos(yaw), math.sin(yaw), math.cos(roll), math.sin(roll),
        math.cos(pitch), math.sin(pitch)
    local points, face_order = {}, {}
    local p = object.position
    for i, v in ipairs(mesh.points) do
        local x, y, z = v[1] * cr - v[2] * sr, v[1] * sr + v[2] * cr, v[3]
        y, z = y * cp - z * sp, y * sp + z * cp
        x, z = x * cy - z * sy, x * sy + z * cy
        local world = Vector3f.new(p.x + x, p.y + y, p.z + z)
        local screen = draw.world_to_screen(world)
        if screen then
            points[i] = {x = screen.x, y = screen.y,
                depth = eye and ((world.x - eye.x)^2 + (world.y - eye.y)^2 + (world.z - eye.z)^2) or z}
        end
    end
    for _, face in ipairs(mesh.faces) do
        local a, b, c = points[face[1]], points[face[2]], points[face[3]]
        if a and b and c then
            face_order[#face_order + 1] = {a, b, c, a.depth + b.depth + c.depth, face[4], face[5]}
        end
    end
    table.sort(face_order, function(a, b) return a[4] > b[4] end)
    for _, face in ipairs(face_order) do
        local a, b, c = face[1], face[2], face[3]
        local area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        if math.abs(area) > .002 then
            if area < 0 then b, c = c, b end
            draw.filled_quad(a.x, a.y, b.x, b.y, c.x, c.y, (a.x + c.x) * .5, (a.y + c.y) * .5,
                (math.floor(opacity * face[6]) << 24) | face[5])
        end
    end
end

re.on_frame(function()
    local cast = active
    if not cast then return end
    local origin = cast.transform:get_Position()
    local center = draw.world_to_screen(origin + Vector3f.new(0, 1.1, 0))
    local top = draw.world_to_screen(origin + Vector3f.new(0, 1.6, 0))
    if not center or not top then return end
    local scale = math.abs(top.y - center.y)
    local camera = sdk.get_primary_camera()
    local matrix = camera and camera:get_WorldMatrix()
    local eye = matrix and matrix[3]
    for index, profile in ipairs(profiles) do
        if profile.foliage then
            for i, object in ipairs(cast.groups[index].objects) do
                draw_plant(object, i, origin, center, scale, eye)
            end
        elseif profile.glitter then
            for _, object in ipairs(cast.groups[index].objects) do
                for _, spark in ipairs(object.trail) do
                    local age = cast.time - spark.time
                    local fade = (1 - smooth(age / .72)) * (.64 + .32 * math.sin(age * 51 + spark.seed))
                    local point = draw.world_to_screen(spark.position + Vector3f.new(0, -.13 * age, 0))
                    if point and fade > .02 then
                        fade = fade * occlusion(origin, spark.position, point, center, scale, eye)
                        local color = glitter_colors[1 + math.floor(spark.seed) % #glitter_colors]
                        local radius = math.max(.7, math.min(2.3, scale * (.011 + .008 * math.abs(math.sin(spark.seed)))))
                        local alpha = math.floor(fade * 240)
                        draw.filled_circle(point.x, point.y, radius * 2.1, (math.floor(alpha * .18) << 24) | color, 7)
                        draw.filled_circle(point.x, point.y, radius, (alpha << 24) | color, 7)
                    end
                end
            end
        end
    end
end)

local function draw_geomancer_settings()
    local changed_hold, hold = imgui.checkbox("Hold chant for live tuning", hold_chant)
    if changed_hold then
        hold_chant = hold
        if active and active.test.frame < active.test.probe.release then active.test.hold = hold end
    end
    if active and active.test.hold and imgui.button("Release now") then active.test.hold = false end
    local time = chant_lengths[casting_time_index] / 60
    local changed, index = imgui.slider_int("Casting time", casting_time_index, 1, #chant_lengths,
        ("%.2f s"):format(time))
    if changed then casting_time_index = index end
    if imgui.button("Save settings") then save_geomancer_settings() end
    if settings_message then imgui.same_line(); imgui.text(settings_message) end
    if not imgui.tree_node("Casting FX settings") then return end
    for _, profile in ipairs(profiles) do
        if imgui.tree_node(profile.label) then
            local count_changed, count = imgui.slider_int("Amount", profile.count, 0, profile.limit)
            if count_changed then profile.count = count end
            local speed_changed, speed = imgui.slider_float("Orbit speed", profile.speed, 0, 3, "%.2fx")
            if speed_changed then profile.speed = speed end
            local height_changed, height = imgui.slider_float("Height", profile.height, 0, 3, "%.2f m")
            if height_changed then profile.height = height end
            local radius_changed, radius = imgui.slider_float("Spiral radius", profile.radius, .2, 3, "%.2f m")
            if radius_changed then profile.radius = radius end
            local rise_changed, rise = imgui.slider_float("Spiral rise", profile.rise, 0, 2, "%.2f m")
            if rise_changed then profile.rise = rise end
            local turns_changed, turns = imgui.slider_float("Turns per rise", profile.turns, .25, 4, "%.2f")
            if turns_changed then profile.turns = turns end
            local direction_changed, clockwise = imgui.checkbox("Clockwise", profile.clockwise)
            if direction_changed then profile.clockwise = clockwise end
            imgui.tree_pop()
        end
    end
    imgui.tree_pop()
end

local probes = {
    {label = "Geomancer Cast (male rig)", bank = 21512, recovery = 160,
      resource = "animation\\ddon_reborn\\geomancer_held_chant_male.motlist", on_start = start_geomancer,
      frame_observed = observe_geomancer, on_stop = stop_geomancer},
    {label = "Geomancer Cast (female rig)", bank = 21513, recovery = 160,
      resource = "animation\\ddon_reborn\\geomancer_held_chant_female.motlist", on_start = start_geomancer,
      frame_observed = observe_geomancer, on_stop = stop_geomancer},
}

local status = "Load a save and stand idle before starting."
local queued = nil
local playing = nil
local change_motion = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"

local function stop_playing()
    local test = playing
    playing = nil
    if test and test.probe.on_stop then
        test.probe.on_stop(test)
    end
end

local function finish(message, failed)
    stop_playing()
    status = message
    if failed then
        log.error("[DDON Reborn probe] " .. message)
    else
        log.info("[DDON Reborn probe] " .. message)
    end
end

local function find_bank(component, bank_id)
    for index = 0, component:getDynamicMotionBankCount() - 1 do
        local bank = component:getDynamicMotionBank(index)
        if bank and bank:get_BankID() == bank_id then
            return bank
        end
    end
end

local function is_probe_bank(bank, resource)
    local motion_list = bank and bank:get_MotionList()
    if not motion_list then
        return false
    end
    local name = motion_list:ToString():lower():gsub("/", "\\")
    return name:find(resource, 1, true) ~= nil
end

local function play(probe)
    probe = select_geomancer_probe(probe)
    if probe.prepare then
        probe.prepare()
    end
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    local player = manager and manager:get_ManualPlayer()
    assert(player and player:get_Valid(), "No active Arisen. Load a save first.")
    local component = player:get_Motion()
    local layer = component and component:getLayer(0)
    assert(layer, "The active Arisen has no motion layer 0.")

    local motion = require("_NickCore/Utils/Motion")
    local bank = find_bank(component, probe.bank)
    if bank then
        assert(is_probe_bank(bank, probe.resource), "Another mod uses DDON Reborn's probe bank ID.")
    else
        motion.add_dynamic_motionbank(component, probe.resource, probe.bank)
        assert(is_probe_bank(find_bank(component, probe.bank), probe.resource),
            "The probe MOTLIST did not load. Check the DD2 resource loader log.")
    end

    playing = {probe = probe, layer = layer, ticks = 0, shown = 0, frame = 0}
    if probe.on_start then
        probe.on_start(playing, player)
    end
    status = "Waiting for the DD2 motion update."
    log.info(("[DDON Reborn probe] %s bound to dynamic bank %d."):format(probe.label, probe.bank))
end

re.on_frame(function()
    if queued and os.time() >= queued.deadline then
        local probe = queued.probe
        queued = nil
        local ok, err = pcall(play, probe)
        if not ok then
            finish(tostring(err), true)
        end
    end
end)

re.on_script_reset(stop_playing)

re.on_pre_application_entry("UpdateMotion", function()
    local test = playing
    if not test then
        return
    end
    local ok, err = pcall(function()
        test.ticks = test.ticks + 1
        local layer = test.layer
        local bank = test.probe.bank
        drive_geomancer_motion(test, layer, change_motion)
    end)
    if not ok then
        finish(tostring(err), true)
    end
end)

re.on_application_entry("UpdateMotion", function()
    local test = playing
    if not test or test.ticks == 0 then
        return
    end
    local ok, err = pcall(function()
        local layer = test.layer
        local node = layer:get_HighestWeightMotionNode()
        local bank = node and node:get_MotionBankID()
        local id = node and node:get_MotionID()
        if bank == test.probe.bank and id == test.motion_id then
            test.shown = test.shown + 1
            read_geomancer_frame(test, layer:get_Frame())
            if test.probe.frame_observed then test.probe.frame_observed(test) end
            if test.shown == 1 then log.info("[DDON Reborn probe] DD2 evaluated the probe motion.") end
        end
        if test.phase == "cast" and not test.hold and test.frame >= test.probe.last then
            finish(("%s evaluated through frame %.1f."):format(test.probe.label, test.frame), false)
        elseif test.ticks - test.last_progress_tick >= 120 then
            finish(("Geomancer motion stalled in %s. Last active bank %s, motion %s."):format(
                test.phase, tostring(bank), tostring(id)), true)
        end
    end)
    if not ok then
        finish(tostring(err), true)
    end
end)

re.on_draw_ui(function()
    if imgui.collapsing_header("DDON Reborn - Geomancer Cast") then
        imgui.text(status)
        draw_geomancer_settings()
        if not playing and not queued then
            for _, probe in ipairs(probes) do
                if probe.draw_settings then probe.draw_settings() end
            end
            for _, probe in ipairs(probes) do
                if imgui.button(probe.label .. " in 3 seconds") then
                    queued = {probe = probe, deadline = os.time() + 3}
                    status = "Close the overlay and watch the Arisen."
                    break
                end
            end
        end
        if queued then
            if imgui.button("Cancel") then
                queued = nil
                status = "Playback cancelled."
            end
        end
    end
end)

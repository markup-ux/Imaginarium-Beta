local native = {}
local effectplayer = require("DragonCore.game.effectplayer")
local definitions = json.load_file("holiday_photo_tree_pinpoints.json") or {}
local rear = json.load_file("holiday_photo_tree_rear.json")
if rear and definitions.full and definitions.geometry and definitions.geometry.full then
    local first = #definitions.full + 1
    table.move(rear.bulbs, 1, #rear.bulbs, first, definitions.full)
    table.move(rear.geometry, 1, #rear.geometry, first, definitions.geometry.full)
    definitions.sites = definitions.sites or {}
    definitions.sites[#definitions.sites + 1] = rear.site
end

-- The first four shades match the existing warm bulbs. The rear tree uses the remaining five.
local bulb_colors = {
    {1, 225 / 255, 77 / 255},
    {1, 1 - (26 / 255) * .85, 1 - (153 / 255) * .85},
    {1, 1 - (26 / 255) * .52, 1 - (153 / 255) * .52},
    {1, 1 - (26 / 255) * .25, 1 - (153 / 255) * .25},
    {1, .035, .035},
    {.035, 1, .14},
    {.08, .24, 1},
    {1, .55, .045},
    {1, .94, .79},
}
local shell_effect = "vfx/effects/holiday_photo/arbor_glass_shell.efx"
local appearance
local emission_level = 100
local rear_pattern = 2
local next_poll, selected, pulse_enabled = 0, nil, false
local modes = {}
for _, key in ipairs({"probe", "full"}) do
    local groups = definitions.geometry and definitions.geometry[key]
    if groups and groups[1] and groups[1].effect then
        modes["pinpoint_" .. key] = {
            groups = groups, bulbs = definitions[key], count = #definitions[key],
            sites = key == "full" and definitions.sites or nil,
        }
    end
end

local function shifted_hue(rgb, degrees)
    local r, g, b = table.unpack(rgb)
    local high = math.max(r, g, b)
    local chroma = high - math.min(r, g, b)
    if chroma == 0 then return r, g, b end
    local hue
    if high == r then
        hue = (g - b) / chroma
    elseif high == g then
        hue = (b - r) / chroma + 2
    else
        hue = (r - g) / chroma + 4
    end
    hue = hue + degrees / 60
    local function channel(offset)
        local k = (offset + hue) % 6
        return high - chroma * math.max(0, math.min(k, 4 - k, 1))
    end
    return channel(5), channel(3), channel(1)
end

function native.set_appearance(transparency, brightness, hue, spill, size)
    appearance = {
        opacity = 1 - transparency / 100,
        gain = brightness / 100,
        spill_gain = spill / 100,
        size = size / 100,
        bulbs = {},
        spill = {},
    }
    for i, rgb in ipairs(bulb_colors) do
        local r, g, b = shifted_hue(rgb, hue)
        r, g, b = r / rgb[1], g / rgb[2], b / rgb[3]
        local peak = math.max(1, r, g, b)
        appearance.bulbs[i] = {r / peak, g / peak, b / peak}
        appearance.spill[i] = {shifted_hue(rgb, hue)}
    end
end

native.set_appearance(0, 100, 0, 35, 100)

function native.set_emissiveness(value)
    emission_level = value
end

function native.set_rear_pattern(value)
    rear_pattern = value
end

function native.mode(now)
    if now >= next_poll then
        next_poll = now + 1
        local config = json.load_file("holiday_photo_tree_native.json") or {}
        pulse_enabled = config.pulse == true
        selected = modes[config.mode]
    end
    return selected
end

local function position(scene, values)
    local point = ValueType.new(sdk.find_type_definition("via.Position"))
    point.x, point.y, point.z = table.unpack(values)
    local at = scene:fromUniversalPosition(point)
    return Vector3f.new(at.x, at.y, at.z)
end

local function position_spill(record, scene, bulb)
    local anchor, axis = bulb.spec.position, bulb.spec.axis
    local offset = .029 * appearance.size
    record.transform:set_Position(position(scene, {
        anchor[1] + axis[1] * offset,
        anchor[2] + axis[2] * offset,
        anchor[3] + axis[3] * offset,
    }))
    record.size = appearance.size
end

local function add_spill(state, scene, spec, index)
    local factory = sdk.find_type_definition("via.GameObject"):get_method("create(System.String, via.Folder)")
    local object = assert(factory:call(nil, "Sacred Arbor Christmas light spill", 0)):add_ref()
    local record = {object = object, spec = spec, bulb_index = index}
    state.spill[#state.spill + 1] = record
    object:call(".ctor")
    record.transform = object:get_Transform()
    position_spill(record, scene, state.groups[index])
    object:call("set_DrawSelf", true)
    object:call("set_UpdateSelf", true)
    local light = assert(object:call("createComponent(System.Type)", sdk.typeof("via.render.PointLight")))
    light:call("set_Enabled", true)
    light:call("set_ShadowEnable", false)
    light:call("set_BlackBodyRadiation", false)
    light:call("set_VolumetricScatteringIntensity", 0)
    light:call("set_ReferenceEffectiveRange", spec.range * .65)
    light:call("set_Color", Vector3f.new(table.unpack(appearance.spill[spec.shade + 1])))
    light:call("set_Intensity", spec.strength * appearance.gain * appearance.spill_gain)
    record.light = light
end

local function pulse_gain(now, item)
    local tau = 2 * math.pi
    local sequence = item.sequence
    if not sequence then
        return pulse_enabled and (.91 + .09 * math.cos(now * tau / 4.8 - item.phase)) or 1
    end
    if rear_pattern == 2 then
        -- Offset the timing without generating a new random value on each frame.
        local rate = .18 + ((sequence * 37) % 13) / 110
        local wave = .5 + .5 * math.cos(now * tau * rate + item.phase)
        return .72 + .28 * wave ^ 5
    elseif rear_pattern == 3 then
        local wave = .5 + .5 * math.cos(tau * (now / 3.8 - sequence / 15))
        return .38 + .62 * wave ^ 3
    elseif rear_pattern == 4 then
        return .70 + .30 * math.cos(now * tau / 7 - sequence * .16)
    elseif rear_pattern == 5 then
        return .66 + .34 * math.cos(now * tau / 3 + (sequence % 2) * math.pi)
    end
    return 1
end

local function apply_bulb(group, now)
    if group.size ~= appearance.size then
        local size = appearance.size
        group.handle.tr:set_LocalScale(Vector3f.new(size, size, size))
        group.size = size
    end
    local visible = appearance.gain > 0
    if group.visible ~= visible then
        group.visible = visible
        if group.handle.go then group.handle.go:set_DrawSelf(visible) end
    end
    if not group.tint then return end
    local r, g, b = table.unpack(appearance.bulbs[group.shade + 1])
    -- Modulate the visible mesh as well as swapping its emission material. This keeps the
    -- filament readable when the game's tonemapping compresses the material's HDR range.
    local surface = .25 + .75 * math.min(1, group.level / 200) ^ .7
    local gain = 255 * appearance.gain * pulse_gain(now, group.spec) * surface
    group.color.rgba = math.floor(r * gain + .5) | (math.floor(g * gain + .5) << 8) |
        (math.floor(b * gain + .5) << 16) | (255 << 24)
    group.tint:call(group.handle.ep, group.color)
end

function native.start(mode)
    return {mode = mode, groups = {}, shells = {}, shell_cursor = 0, colored = {},
        spill = {}, spill_cursor = 0, pulse_cursor = 0, next_pulse = 0}
end

local function play_part(path, scene, spec)
    return effectplayer.play(path, {
        position = position(scene, spec.position),
        rotation = Quaternion.new(table.unpack(spec.rotation)),
        scale = appearance.size,
    })
end

local function open_bulb(scene, spec, shade, level, now)
    local path = spec.effect:gsub("arbor_canopy_light_", "arbor_warm_core_")
    if level ~= 100 then path = path:gsub("%.efx$", ("_emit_%d.efx"):format(level)) end
    local handle, reason = play_part(path, scene, spec)
    if not handle then return nil, reason end
    local group = {
        handle = handle, spec = spec, shade = shade, level = level, opened = now, size = appearance.size,
        color = ValueType.new(sdk.find_type_definition("via.Color")),
        tint = handle.ep:get_type_definition():get_method("set_Color(via.Color)"),
    }
    apply_bulb(group, now)
    return group
end

local function apply_shell(shell)
    if shell.look == appearance then return end
    local size = appearance.size
    if shell.size ~= size then
        shell.handle.tr:set_LocalScale(Vector3f.new(size, size, size))
        shell.size = size
    end
    local alpha = math.floor(appearance.opacity * 255 + .5)
    shell.color.rgba = 0xffffff | (alpha << 24)
    if shell.tint then shell.tint:call(shell.handle.ep, shell.color) end
    shell.look = appearance
end

local function update_shells(state, scene, location, changed)
    if appearance.opacity == 0 then
        for _, shell in pairs(state.shells) do effectplayer.stop(shell.handle) end
        state.shells = {}
        return
    end
    if changed then
        for _, shell in pairs(state.shells) do apply_shell(shell) end
    end
    if not location then return end
    -- The filament remains visible at distance. Load the thin close-up glass in
    -- small batches with hysteresis so moving near the threshold won't churn effects.
    local opened = 0
    for _ = 1, math.min(32, #state.groups) do
        state.shell_cursor = state.shell_cursor % #state.groups + 1
        local i = state.shell_cursor
        local spec, shell = state.groups[i].spec, state.shells[i]
        local x, y, z = table.unpack(spec.position)
        local dx, dy, dz = location.x - x, location.y - y, location.z - z
        local distance = dx * dx + dy * dy + dz * dz
        if shell and distance > 24 * 24 then
            effectplayer.stop(shell.handle)
            state.shells[i] = nil
        elseif not shell and distance < 19 * 19 and opened < 4 and not state.shell_error then
            local handle, reason = play_part(shell_effect, scene, spec)
            if handle then
                opened = opened + 1
                shell = {handle = handle, size = appearance.size,
                    color = ValueType.new(sdk.find_type_definition("via.Color")),
                    tint = handle.ep:get_type_definition():get_method("set_Color(via.Color)")}
                state.shells[i] = shell
                apply_shell(shell)
            else
                state.shell_error = true
                log.warn("[Holiday Tree Lights] Glass shells could not load: " .. tostring(reason))
            end
        end
    end
end

local function load_groups(state, scene, now)
    local mode = state.mode
    local last = math.min(#mode.groups, #state.groups + 5)
    for i = #state.groups + 1, last do
        local spec = mode.groups[i]
        local shade = mode.bulbs[i].shade
        local bulb, reason = open_bulb(scene, spec, shade, 100, now)
        state.groups[i] = assert(bulb, reason)
        if spec.sequence then state.colored[#state.colored + 1] = i end
    end
    local last_bulb = math.min(#mode.bulbs, state.spill_cursor + 5)
    for i = state.spill_cursor + 1, last_bulb do
        local bulb = mode.bulbs[i]
        if bulb.spill then
            local ok, reason = pcall(add_spill, state, scene, bulb, i)
            if not ok then log.warn("[Holiday Tree Lights] Point light: " .. tostring(reason)) end
        end
    end
    state.spill_cursor = last_bulb
    if last == #mode.groups and last_bulb == #mode.bulbs then
        state.load_finished_at = now
    end
end

local function update_emissiveness(state, scene, now)
    local active, started = 0, 0
    local finished = true
    local applied = 0
    for i, bulb in ipairs(state.groups) do
        local replacement = bulb.replacement
        if replacement then
            if replacement.level ~= emission_level then
                effectplayer.stop(replacement.handle)
                bulb.replacement = nil
            elseif replacement.handle.ep:call("get_Running") then
                effectplayer.stop(bulb.handle)
                state.groups[i] = replacement
                bulb = replacement
            elseif now - replacement.opened > 3 then
                effectplayer.stop(replacement.handle)
                bulb.replacement = nil
                bulb.failed_level = emission_level
                if not state.emission_error then
                    state.emission_error = true
                    log.warn("[Holiday Tree Lights] An emission variant did not start. Keeping its previous bulb.")
                end
            else
                active = active + 1
            end
        end
        if bulb.level == emission_level then
            applied = applied + 1
        elseif bulb.failed_level ~= emission_level then
            finished = false
            if not bulb.replacement and started < 5 and active < 10 then
                local next_bulb, reason = open_bulb(scene, bulb.spec, bulb.shade, emission_level, now)
                bulb.replacement = next_bulb
                if next_bulb then
                    started, active = started + 1, active + 1
                else
                    bulb.failed_level = emission_level
                    if not state.emission_error then
                        state.emission_error = true
                        log.warn("[Holiday Tree Lights] Emission variant could not load: " .. tostring(reason))
                    end
                end
            end
        end
    end
    if finished then
        state.applied_emission = emission_level
        log.info(("[Holiday Tree Lights] Emissiveness %d%% active on %d/%d bulb meshes."):format(
            emission_level, applied, #state.groups))
    end
end

function native.update(state, scene, now, location)
    if not state.load_finished_at then load_groups(state, scene, now) end
    if state.load_finished_at and not state.ready and now > state.load_finished_at + 3 then
        local running, bulbs = 0, 0
        for _, group in ipairs(state.groups) do
            if group.handle.ep:call("get_Running") then
                running = running + 1
                bulbs = bulbs + group.spec.count
            end
        end
        if running == #state.mode.groups then
            state.ready = true
            log.info(("[Holiday Tree Lights] %d bulbs in %d mesh-only effects; %d point lights."):format(
                bulbs, running, #state.spill))
        elseif not state.reported_delay and now > state.load_finished_at + 15 then
            state.reported_delay = true
            log.warn(("[Holiday Tree Lights] Only %d/%d mesh-only effects are running."):format(running, #state.mode.groups))
        end
    end
    if state.load_finished_at and state.applied_emission ~= emission_level then update_emissiveness(state, scene, now) end
    local changed = state.appearance ~= appearance
    if not changed and now < state.next_pulse then return end
    update_shells(state, scene, location, changed)
    state.next_pulse = now + 1 / 24
    state.appearance = appearance
    local updates = changed and #state.groups or math.min(48, #state.groups)
    for _ = 1, updates do
        state.pulse_cursor = state.pulse_cursor % #state.groups + 1
        local bulb = state.groups[state.pulse_cursor]
        if changed or not bulb.spec.sequence then apply_bulb(bulb, now) end
    end
    if not changed then
        for _, i in ipairs(state.colored) do apply_bulb(state.groups[i], now) end
    end
    for _, record in ipairs(state.spill) do
        if record.light then
            if changed then
                record.light:call("set_Color", Vector3f.new(table.unpack(appearance.spill[record.spec.shade + 1])))
            end
            local bulb = state.groups[record.bulb_index]
            if record.size ~= appearance.size then position_spill(record, scene, bulb) end
            record.light:call("set_Intensity",
                record.spec.strength * appearance.gain * appearance.spill_gain * pulse_gain(now, bulb.spec))
        end
    end
end

function native.clear(state)
    if not state then return end
    for _, group in ipairs(state.groups) do
        effectplayer.stop(group.handle)
        if group.replacement then effectplayer.stop(group.replacement.handle) end
    end
    for _, shell in pairs(state.shells) do effectplayer.stop(shell.handle) end
    for _, record in ipairs(state.spill) do
        pcall(function()
            if record.object:get_Valid() then record.object:destroy(record.object) end
        end)
    end
end

function native.rebase(state, scene)
    for i, bulb in ipairs(state.groups) do
        local anchor = position(scene, bulb.spec.position)
        bulb.handle.tr:set_Position(anchor)
        if bulb.replacement then bulb.replacement.handle.tr:set_Position(anchor) end
        if state.shells[i] then state.shells[i].handle.tr:set_Position(anchor) end
    end
    for _, record in ipairs(state.spill) do
        if record.transform then position_spill(record, scene, state.groups[record.bulb_index]) end
    end
end

return native

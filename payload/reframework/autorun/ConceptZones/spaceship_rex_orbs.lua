local orbs = {}
local effectplayer = require("DragonCore.game.effectplayer")

-- Full hue cycle with softened primaries and similar brightness at each key.
local palette = {{0.97, 0.36, 0.32}, {0.88, 0.65, 0.30}, {0.35, 0.73, 0.39},
    {0.30, 0.71, 0.76}, {0.34, 0.50, 0.97}, {0.77, 0.41, 0.81}}
local tau = 2 * math.pi

local function ease(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function random(state)
    state.seed = (state.seed * 48271) % 2147483647
    return state.seed / 2147483647
end

local function next_turn(state, now)
    local azimuth, height = tau * random(state), 2 * random(state) - 1
    local radius = math.sqrt(1 - height * height)
    local half_angle = (0.56 + 0.62 * random(state)) / 2
    local s = math.sin(half_angle)
    local x, y, z, w = s * radius * math.cos(azimuth), s * height, s * radius * math.sin(azimuth), math.cos(half_angle)
    local a, b, c, d = table.unpack(state.rotation)
    state.from = state.rotation
    state.to = {d*x + a*w + b*z - c*y, d*y + b*w + c*x - a*z,
        d*z + c*w + a*y - b*x, d*w - a*x - b*y - c*z}
    state.turn_start, state.turn_duration = now, 8.5 + 5 * random(state)
end

function orbs.new(spec, now, seed)
    local state = {phase = spec.phase, started = now, rotation = {0, 0, 0, 1},
        seed = (seed + spec.seed) % 2147483646 + 1, spec = spec}
    next_turn(state, now - 4 * random(state))
    return state
end

function orbs.sample(state, now, darkness)
    if now >= state.turn_start + state.turn_duration then
        state.rotation = state.to
        next_turn(state, now)
    end
    local a, b = state.from, state.to
    local step = ease((now - state.turn_start) / state.turn_duration)
    local x, y, z, w = a[1] + (b[1] - a[1]) * step, a[2] + (b[2] - a[2]) * step,
        a[3] + (b[3] - a[3]) * step, a[4] + (b[4] - a[4]) * step
    local length = math.sqrt(x*x + y*y + z*z + w*w)

    local elapsed = now - state.started
    local beat = (elapsed + state.phase) / 8.5 + 1
    local i = math.floor(beat) % #palette + 1
    local low, high = palette[i], palette[i % #palette + 1]
    local blend = ease((beat % 1 - 0.14) / 0.86)
    local r, g, blue = low[1] + (high[1] - low[1]) * blend,
        low[2] + (high[2] - low[2]) * blend, low[3] + (high[3] - low[3]) * blend
    local breathe = 0.95 + 0.05 * math.sin(tau * (elapsed + state.phase) / 6)
    local hover = 0.10 * math.sin(tau * (elapsed + state.phase) / 6.8)
    return x/length, y/length, z/length, w/length, r, g, blue, hover,
        0.83 + 0.13 * darkness, breathe * (0.37 + 0.63 * darkness),
        state.spec.scale * (1 + 0.045 * math.sin(tau * (elapsed + state.phase) / 4.8))
end

function orbs.stop(state)
    if state.handle then effectplayer.stop(state.handle) end
    state.handle = nil
end

local function start(state, position, rotation, scale, now)
    local spec = state.spec
    local path = state.use_fallback and spec.fallback or spec.effect
    local handle, reason = effectplayer.play(path, {position = position, rotation = rotation, scale = scale})
    if not handle and not state.use_fallback then
        state.use_fallback = true
        path = spec.fallback
        handle, reason = effectplayer.play(path, {position = position, rotation = rotation, scale = scale})
    end
    state.handle, state.effect_path, state.error = handle, path, reason
    state.opened, state.next_check, state.running = now, now + 1.25, nil
    if not handle then return end
    local ep = handle.ep
    local td = ep:get_type_definition()
    local pace = td:get_method("set_PlaySpeed(System.Single)")
    if pace then pcall(pace.call, pace, ep, spec.speed) end
    state.get_running = td:get_method("get_Running")
    state.tint = td:get_method("set_Color(via.Color)") or td:get_method("set_Color")
    state.color_type = sdk.find_type_definition("via.Color")
end

function orbs.pose(state, now, position, rotation, scale, r, g, b, alpha)
    if not state.handle and now >= (state.next_check or 0) then
        start(state, position, rotation, scale, now)
    end
    local handle = state.handle
    if not handle then return end
    if state.get_running and now >= state.next_check then
        state.next_check = now + 0.75
        local ok, running = pcall(state.get_running.call, state.get_running, handle.ep)
        if ok and type(running) == "boolean" then
            if running then
                state.running = true
            elseif state.running or now - state.opened >= 5 then
                if not state.running then state.use_fallback = true end
                orbs.stop(state)
                state.next_check = now
                return
            end
        end
    end
    handle.tr:set_Position(position)
    handle.tr:set_Rotation(rotation)
    handle.tr:set_LocalScale(Vector3f.new(scale, scale, scale))
    if state.tint and state.color_type then
        local ok = pcall(function()
            local color = ValueType.new(state.color_type)
            color:call(".ctor(via.vec4)", Vector4f.new(r, g, b, alpha))
            state.tint:call(handle.ep, color)
        end)
        if not ok then
            state.tint = nil
            log.error("[Concept Zones] The placed Rex orb color parameter is unavailable for " .. state.spec.name)
        end
    end
end

return orbs

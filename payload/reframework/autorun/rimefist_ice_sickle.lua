-- Ice Sickle uses confirmed motion frames and a bounded world-space flight.
local aim = require("DragonCore.game.aim")
local actor_fx = require("DragonCore.game.actor_fx")
local effectplayer = require("DragonCore.game.effectplayer")
local mathx = require("DragonCore.game.mathx")

local MOTION = "animation/ddon_reborn/rimefist_ice_sickle_v3.motlist"
local RELEASE_FRAME, END_FRAME = 108, 141
local CHANGE_MOTION = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"
local RANGE, SPEED, SPACING = 7.7, 12, 1.1
local RISE, PULSE_FRAMES = 0.12, 9
local CRESCENT = "vfx/effects/rimefist/ice_sickle.efx"
local snow = {
    shell = "AppSystem/Shell/UserData/HumanShellParamData_JobMagic.user",
    shell_id = 42, cast = { mode = "previous" },
    ground = "ground", cosmetic = true, mute = true, scale = 0.42, lifetime = 2.0,
}
local impact = {
    shell = snow.shell, shell_id = snow.shell_id, cast = snow.cast,
    element = "Ice", mute = true, ground = "ground", scale = 0.55, lifetime = 0.85,
    attack_rate = 0.75, apply_status = { status = "Freeze", mode = "buildup", buildup = 35 },
}

local active
local function report(message)
    log.info("[Rimefist Ice Sickle] " .. message)
end

local function stop_effects(flight)
    for _, handle in ipairs(flight.effects) do effectplayer.stop(handle) end
    flight.effects = {}
end

local function pulse(flight)
    local ok, handle, why = pcall(effectplayer.play, CRESCENT, {
        position = flight.pos, rotation = flight.rot, scale = 1.3, lifetime = 0.23,
    })
    if ok and handle then
        flight.effects[#flight.effects + 1] = handle
    elseif not flight.effect_error then
        flight.effect_error = true
        report("crescent effect failed: " .. tostring(ok and why or handle))
    end
end

local function start_flight(actor, frame)
    local transform = actor.game_object:get_Transform()
    local palm = transform:getJointByName("L_Hand_Palm")
    local rot = transform:get_Rotation()
    local forward = mathx.rotate(Vector3f.new(0, 0, 1), rot)
    forward = Vector3f.new(forward.x, 0, forward.z):normalized()
    local origin = (palm and palm:get_Position() or transform:get_Position() + Vector3f.new(0, 0.95, 0))
        + forward * 0.15
    local flight = {
        origin = origin, pos = origin, rot = rot, forward = forward, distance = 0,
        next_patch = 0.35, next_pulse = frame + PULSE_FRAMES, effects = {}, patches = 0, started = frame,
    }
    pulse(flight)
    return flight
end

local function flight_pos(flight, distance)
    local t = distance / RANGE
    return flight.origin + flight.forward * distance + Vector3f.new(0, 4 * RISE * t * (1 - t), 0)
end

local function update_flight(actor, flight, frame)
    if flight.done then return end
    local distance = math.min(RANGE, math.max(flight.distance, (frame - flight.started) * SPEED / 60))
    if distance <= flight.distance then return end
    local candidate = flight_pos(flight, distance)
    local wall = aim.terrain_hit(flight.pos, candidate)
    if wall then
        distance = math.min(distance, flight.distance + (wall - flight.pos):length())
        candidate = wall
    end
    -- Check inside the swept interval so fast frames still pass through the same hit corridor.
    local enemy
    if not wall then
        local probe = flight.distance
        repeat
            probe = math.min(probe + 0.3, distance)
            if aim.nearest_enemy(flight_pos(flight, probe), 0.62) then
                distance, candidate, enemy = probe, flight_pos(flight, probe), true
            end
        until enemy or probe >= distance
    end
    flight.pos, flight.distance = candidate, distance
    while flight.next_patch <= distance + 1e-6 do
        local point = flight_pos(flight, flight.next_patch)
        actor:spawn_shell(snow, { from = { pos = point, rot = flight.rot } })
        flight.next_patch = flight.next_patch + SPACING
        flight.patches = flight.patches + 1
    end
    for i = #flight.effects, 1, -1 do
        local handle = flight.effects[i]
        if effectplayer.playing(handle) then handle.tr:set_Position(candidate)
        else table.remove(flight.effects, i) end
    end
    if wall or enemy or distance >= RANGE then
        flight.done = true
        if enemy then actor:spawn_shell(impact, { from = { pos = candidate, rot = flight.rot } }) end
        report(("flight %.2f m, %d snow patches (%s)"):format(distance, flight.patches,
            enemy and "enemy" or wall and "terrain" or "range"))
    elseif frame >= flight.next_pulse then
        flight.next_pulse = frame + PULSE_FRAMES
        pulse(flight)
    end
end

-- A replacement by the locomotion tree is handled just before DD2 evaluates the layer.
-- Resume from the last evaluated frame, as the DDON Reborn playback probe does.
re.on_pre_application_entry("UpdateMotion", function()
    local state = active
    if not state or state.recovered or not state.actor:valid() then return end
    local actor = state.actor
    if actor:is_staggered() then return end
    local component = actor.character:get_Motion()
    local layer = component and component:getLayer(0)
    if not layer then return end
    local bank = actor.banks[MOTION]
    local since_progress = state.frame - state.last_progress
    local delay = state.shown and 11 or 14
    local max_retries = state.shown and 1 or 3
    local retry = state.requested and state.retries < max_retries
        and since_progress >= delay and state.frame - state.last_request >= delay
    if state.requested and not retry then return end
    state.requested, state.last_request = true, state.frame
    if retry then
        state.retries = state.retries + 1
    end
    if retry and bank then
        local ok, err = pcall(layer.call, layer, CHANGE_MOTION, bank, 1, state.motion_frame, 6.0, 1, 1)
        if not ok then state.request_error = tostring(err) end
    elseif not actor:play_motion({
        motlist = MOTION, motion = 1, layer = 0, start_frame = state.motion_frame, interp = 9,
    }) then
        state.request_error = actor.errors.play_motion
    end
end)

re.on_application_entry("UpdateMotion", function()
    local state = active
    if not state or state.recovered or not state.requested or not state.actor:valid() then return end
    local actor = state.actor
    local animation = actor:anim_info(0)
    local bank = actor.banks[MOTION]
    if not animation or not bank or animation.bank ~= bank or animation.id ~= 1 then return end
    if animation.frame > state.motion_frame then
        if not state.shown then
            report(("DD2 evaluated the cast motion after %d startup retries"):format(state.retries))
            state.shown, state.retries = true, 0
        end
        state.motion_frame = animation.frame
        state.last_progress = state.frame
    end
end)

local function register(api)
    if not api.has("register_step") then return end
    local ok, why = api.register_step("rimefist.ice_sickle", {
        label = "Ice Sickle motion, flight and snow (Rimefist)",
        start = function(ctx)
            actor_fx.shell_count(snow.shell)
            active = { actor = ctx.actor, frame = ctx.frame(), motion_frame = 0, last_progress = ctx.frame(), retries = 0 }
            return active
        end,
        update = function(ctx, _, state)
            local actor, frame = state.actor, ctx.frame()
            state.frame = frame
            if not actor:valid() then return end
            if not state.recovered and actor:is_staggered() then return ctx.finish() end
            local timeout = state.shown and 36 or 75
            if not state.recovered and frame - state.last_progress >= timeout then
                local animation = actor:anim_info(0) or {}
                report(("cast motion stalled at %.1f. Active bank %s, motion %s%s"):format(state.motion_frame,
                    tostring(animation.bank), tostring(animation.id),
                    state.request_error and (". " .. state.request_error) or ""))
                if not state.flight then return ctx.finish() end
                state.recovered = true
                actor:request_action("NormalLocomotion", 0)
            end
            if state.motion_frame >= RELEASE_FRAME and not state.flight then
                state.flight = start_flight(actor, frame)
                report(("released at animation frame %.1f"):format(state.motion_frame))
            end
            if state.motion_frame >= END_FRAME and not state.recovered then
                state.recovered = true
                actor:request_action("NormalLocomotion", 0)
            end
            if state.flight then update_flight(actor, state.flight, frame) end
            if state.recovered and state.flight and state.flight.done then ctx.finish() end
        end,
        stop = function(_, _, state)
            if active == state then active = nil end
            if state.flight then stop_effects(state.flight) end
        end,
    })
    if not ok then report("VSB step registration failed: " .. tostring(why)) end
end

_G.VSB_API_QUEUE = _G.VSB_API_QUEUE or {}
table.insert(_G.VSB_API_QUEUE, register)

-- Local Mystic Flight test using the male FLYREADY clip (MALE/FLOAT2).
local hover = {bank = 21451, resource = "animation\\ddon_reborn\\coh_mystic_flight_ready_neck.motlist",
    first = 0, last = 98, label = "Idle hover (MALE/FLOAT2)"}
local ascend = {bank = 21452, resource = "animation\\ddon_reborn\\coh_mystic_flight_ascend_neck.motlist",
    first = 0, last = 114, label = "Ascend (MALE/FLYUP)"}
local enter_forward = {bank = 21453, resource = "animation\\ddon_reborn\\coh_mystic_flight_enter_forward.motlist",
    first = 0, last = 48, label = "Enter forward flight (FLYPRE)"}
local forward = {bank = 21454, resource = "animation\\ddon_reborn\\coh_mystic_flight_forward.motlist",
    first = 0, last = 112, label = "Fly forward (FLY)"}
local return_idle = {bank = 21455, resource = "animation\\ddon_reborn\\coh_mystic_flight_return_idle.motlist",
    first = 0, last = 102, label = "Return to flight idle (FLYPOST)"}
local enter_back = {bank = 21456, resource = "animation\\ddon_reborn\\coh_mystic_flight_enter_back.motlist",
    first = 0, last = 20, label = "Enter backward flight (BACKFLYPRE)"}
local backward = {bank = 21457, resource = "animation\\ddon_reborn\\coh_mystic_flight_back.motlist",
    first = 0, last = 98, label = "Fly backward (BACKFLYCYCLE)"}
local end_back = {bank = 21458, resource = "animation\\ddon_reborn\\coh_mystic_flight_end_back.motlist",
    first = 0, last = 96, label = "Return from backward flight (BACKFLYPOST)"}
local motion_id = 1
local change_motion = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"
local flight, queued
local key_was_down = false
local settings_path = "ddon_reborn_flight_controls.json"
local saved = json and json.load_file(settings_path)
local speed = math.max(1, math.min(5, tonumber(saved and saved.speed) or 2.5))
local timed_test = saved and saved.timed_test == true or false
local status = "Load a save. Press Alt+G on the ground, during a jump, or while levitating."
local has_hotkeys, hotkeys = pcall(require, "Hotkeys/Hotkeys")
local application, application_type

local function player()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    return manager and manager:get_ManualPlayer()
end

local function bind_bank(component, clip)
    local function find()
        for i = 0, component:getDynamicMotionBankCount() - 1 do
            local bank = component:getDynamicMotionBank(i)
            if bank and bank:get_BankID() == clip.bank then return bank end
        end
    end
    local bank = find()
    if not bank then
        require("_NickCore/Utils/Motion").add_dynamic_motionbank(component, clip.resource, clip.bank)
        bank = find()
    end
    local list = bank and bank:get_MotionList()
    local source = list and list:ToString():lower():gsub("/", "\\")
    assert(source and source:find(clip.resource, 1, true), "Homecoming flight motion bank failed to load.")
end

local function stop_flight()
    flight, queued = nil, nil
end

local function start_flight(preview_clip)
    local character = player()
    assert(character and character:get_Valid() and not character:get_IsDead(), "Load a living Arisen first.")
    assert(not character:get_IsClimbOnCharacter(), "Release your grip before entering flight.")
    local component = character:get_Motion()
    local layer = component and component:getLayer(0)
    assert(layer, "The Arisen's motion layer is unavailable.")
    local now = os.clock()
    if preview_clip then
        bind_bank(component, preview_clip)
        flight = {character = character, layer = layer, ready = true, preview_until = now + 3.8,
            wanted = preview_clip}
        status = "Previewing " .. preview_clip.label .. "."
        return
    end
    for _, clip in ipairs({hover, ascend, enter_forward, forward, return_idle, enter_back, backward, end_back}) do
        bind_bank(component, clip)
    end
    local object = character:get_GameObject()
    local transform = object and object:get_Transform()
    assert(transform, "The Arisen's transform is unavailable.")
    local aim = require("DragonCore.game.aim")
    assert(aim.scriptcore_available(), "Flight terrain checks require ScriptCore.")
    local grounded = character:get_IsGround()
    local position = transform:get_Position()
    flight = {character = character, transform = transform, layer = layer, ready = true,
        terrain_hit = aim.terrain_hit, started = now, last_update = now,
        position = position, start_height = position.y, yaw = transform:get_EulerAngle().y,
        takeoff = grounded,
        timed_test = timed_test,
        x = 0, y = 0, z = 0}
    status = grounded and "Taking off." or "Entered flight in midair."
    log.info("[DDON Reborn flight] " .. status)
end

local function start_verification()
    start_flight(hover)
    bind_bank(flight.character:get_Motion(), ascend)
    flight.preview_until = os.clock() + 12
    flight.verifying = true
    status = "Checking Idle hover, then Ascend."
end

local function stop_with_status(message)
    stop_flight()
    status = message
    log.info("[DDON Reborn flight] " .. message)
end

local function request_toggle()
    if flight and flight.preview_until then
        stop_with_status("Preview ended.")
    elseif flight then
        flight.landing = true
        status = "Landing."
    else
        queued = os.clock() + 1
        status = "Flight starts in one second."
    end
end

local catalog_ok, power_actions = pcall(require, "coh_power_actions")
if catalog_ok then
    power_actions.register("Pool.Sorcery.Mystic_Flight", function()
        if queued then return false, "Mystic Flight is already queued." end
        request_toggle()
        return true, status
    end)
end

local function key(code, name)
    local held = has_hotkeys and hotkeys.check_kb_key(name, true)
    if not has_hotkeys or held == nil then held = reframework:is_key_down(code) end
    return held and 1 or 0
end

local function alt_down()
    return key(0xa4, "LAlt") == 1 or key(0xa5, "RAlt") == 1 or key(0x12, "Alt") == 1
end

local function flight_input()
    local x, z = key(0x44, "D") - key(0x41, "A"), key(0x57, "W") - key(0x53, "S")
    local ctrl = math.max(key(0xa2, "LControl"), key(0xa3, "RControl"), key(0x11, "Control"))
    local y = key(0x20, "Space") - ctrl
    local camera = sdk.get_primary_camera()
    local m = camera and camera:get_WorldMatrix()
    if not m or (x == 0 and z == 0) then return 0, y, 0, 0 end
    local dx, dz = m[0].x * x - m[2].x * z, m[0].z * x - m[2].z * z
    local length = math.sqrt(dx * dx + dz * dz)
    if length < 1e-5 then return 0, y, 0, 0 end
    return dx / length, y, dz / length, z
end

local function step_time(elapsed)
    if not application_type then application_type = sdk.find_type_definition("via.Application") end
    if not application then application = sdk.get_native_singleton("via.Application") end
    local dt = application and application_type and sdk.call_native_func(application, application_type, "get_DeltaTime")
    if type(dt) ~= "number" or dt <= 0 or dt > .2 then dt = elapsed end
    return math.min(.033, math.max(0, dt))
end

local function refresh_fall_info(state)
    local fall = state.character:get_field("<FallInfo>k__BackingField")
    local position = state.transform:get_UniversalPosition()
    if not fall or not position then return false end
    fall:resetBaseHeight(position)
    fall:set_HighestPositionOnAir(position)
    fall:resetFallHeight()
    return true
end

local function update_fall_info(state, now)
    if state.fall_disabled or now < (state.next_fall_update or 0) then return end
    state.next_fall_update = now + .2
    local ok, refreshed = pcall(refresh_fall_info, state)
    if not ok then
        state.fall_disabled = true
        log.info("[DDON Reborn flight] Airborne tracking unavailable: " .. tostring(refreshed))
    elseif refreshed and not state.fall_logged then
        state.fall_logged = true
        log.info("[DDON Reborn flight] Refreshed native fall height during flight.")
    end
end

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function follow_flight(camera)
    local state = flight
    if camera._Role ~= 0 then return end
    local joint, pos, rotation = camera._CameraJoint, camera._Position, camera._Rotation
    if not joint or not pos or not rotation then return end
    local rotate = require("DragonCore.game.mathx").rotate
    local base = Vector3f.new(pos.x, pos.y, pos.z)
    local right = rotate(Vector3f.new(1, 0, 0), rotation)
    local up = rotate(Vector3f.new(0, 1, 0), rotation)
    local focus = state.position + Vector3f.new(0, 1.05, 0) - base
    local side, height = dot(focus, right), dot(focus, up)
    local framing = state.framing
    if not framing then
        framing = {side = math.max(-.5, math.min(.5, side)),
                   height = math.max(-.75, math.min(.75, height)), x = 0, y = 0}
        state.framing = framing
    end
    local x, y = side - framing.side, height - framing.height
    local length = math.sqrt(x*x + y*y)
    local limit = length > 4 and 4 / length or 1
    local ease = math.min(1, (state.dt or 1/60) * 14)
    framing.x = framing.x + (x * limit - framing.x) * ease
    framing.y = framing.y + (y * limit - framing.y) * ease
    if math.abs(framing.x) + math.abs(framing.y) < .01 then return end
    local offset = Vector3f.new(right.x * framing.x + up.x * framing.y,
                                right.y * framing.x + up.y * framing.y,
                                right.z * framing.x + up.z * framing.y)
    local adjusted = base + offset
    if state.terrain_hit(base, adjusted) then return end
    joint:set_Position(adjusted)
    if not state.camera_logged then
        state.camera_logged = true
        log.info("[DDON Reborn flight] Applied camera following during flight.")
    end
end

local function install_camera_hook()
    local definition = sdk.find_type_definition("app.MainCameraController")
    local method = definition and definition:get_method("lateUpdate")
    if not method then
        log.info("[DDON Reborn flight] Main camera update unavailable.")
        return
    end
    sdk.hook(method, function(args)
        if flight and not flight.preview_until and not flight.camera_disabled then
            thread.get_hook_storage().flight_camera = args[2]
        end
    end, function(retval)
        local address = thread.get_hook_storage().flight_camera
        local state = flight
        if address and state and not state.preview_until and not state.camera_disabled then
            local ok, reason = pcall(function() follow_flight(sdk.to_managed_object(address)) end)
            if not ok then
                state.camera_disabled = true
                log.info("[DDON Reborn flight] Camera following unavailable: " .. tostring(reason))
            end
        end
        return retval
    end)
end

local function fly_step(state, position, x, y, z)
    local terrain_hit = state.terrain_hit
    local vertical = Vector3f.new(position.x, position.y + y, position.z)
    if y < -1e-5 then
        local bottom = Vector3f.new(position.x, vertical.y - .16, position.z)
        if terrain_hit(position + Vector3f.new(0, .18, 0), bottom) then
            stop_with_status("Landing.")
            return
        end
    elseif y > 1e-5 then
        local head = position + Vector3f.new(0, 1.65, 0)
        if terrain_hit(head, head + Vector3f.new(0, y + .18, 0)) then vertical = position end
    end
    local length = math.sqrt(x*x + z*z)
    if length > 1e-5 then
        local from = vertical + Vector3f.new(0, .85, 0)
        local clearance = (length + .3) / length
        if not terrain_hit(from, from + Vector3f.new(x * clearance, 0, z * clearance)) then
            local next_position = vertical + Vector3f.new(x, 0, z)
            local floor = terrain_hit(next_position + Vector3f.new(0, .65, 0),
                                      next_position - Vector3f.new(0, .28, 0))
            local lift = floor and math.max(0, floor.y + .35 - next_position.y) or 0
            if lift <= .12 and not (lift > 0 and state.landing) then
                vertical = next_position + Vector3f.new(0, lift, 0)
            end
        end
    end
    state.position = vertical
    state.transform:set_Position(vertical)
end

local function move()
    local state = flight
    if not state then return end
    local character = state.character
    if character ~= player() or not character:get_Valid() or character:get_IsDead()
        or character:get_IsClimbOnCharacter() then
        stop_with_status("Flight stopped when the Arisen changed state.")
        return
    end
    local now = os.clock()
    if state.preview_until then
        if now >= state.preview_until then
            stop_with_status(state.verifying and "Motion verification timed out." or "Idle preview finished.")
        end
        return
    end
    local actual = state.transform:get_Position()
    local position = state.position
    local dx, dy, dz = actual.x - position.x, actual.y - position.y, actual.z - position.z
    local horizontal2 = dx*dx + dz*dz
    if horizontal2 > 16 or math.abs(dy) > 4 then
        stop_with_status(("Flight stopped at %.2f s after a position change of %.2f m sideways and %.2f m vertically."):format(
            now - state.started, math.sqrt(horizontal2), dy))
        return
    end
    if horizontal2 > .35^2 then
        position = Vector3f.new(actual.x, position.y, actual.z)
        state.position = position
    end
    if state.timed_test and now - state.started >= 8.5 then
        stop_with_status("Timed flight test ended.")
        return
    end
    if state.timed_test and not state.landing and now - state.started >= 5.5 then
        state.landing = true
        status = "Landing at the end of the test."
        log.info("[DDON Reborn flight] " .. status)
    end

    local x, y, z = 0, 0, 0
    local rising, direction = false, 0
    if state.landing then
        y = -2
    else
        x, y, z, direction = flight_input()
        rising = y > 0
        x, y, z = x * speed, y * 1.5, z * speed
    end
    local height = position.y - state.start_height
    if not state.landing and state.takeoff then
        if height >= .55 then
            state.takeoff = false
            status = "Flying."
        elseif now - state.started > 2 then
            stop_with_status("Takeoff blocked.")
            return
        else
            y = math.max(y, 1.5)
        end
    end
    local requested = rising and ascend or direction > 0 and forward or direction < 0 and backward or hover
    if requested ~= state.requested then
        state.requested, state.requested_since = requested, now
    elseif now - state.requested_since >= .10 then
        state.travel = requested
    end
    local dt = step_time(now - state.last_update)
    state.dt = dt
    if not state.takeoff and x*x + z*z > .01 then
        local sign = direction < 0 and -1 or 1
        local target = math.atan(x * sign, z * sign)
        local turn = (target - state.yaw + math.pi) % (2 * math.pi) - math.pi
        state.yaw = state.yaw + turn * math.min(1, dt * 12)
        state.steering = true
    end
    if state.steering then
        local yaw = math.deg(state.yaw) % 360
        character:setVariableTurnAngleDeg(yaw)
        character:set_TargetFrontAngleDeg(yaw)
        character:set_TargetMoveAngleDeg(yaw)
        state.transform:set_EulerAngle(Vector3f.new(0, state.yaw, 0))
    end
    local amount = math.min(1, dt * 12)
    state.last_update = now
    state.x = state.x + (x - state.x) * amount
    state.y = state.y + (y - state.y) * amount
    state.z = state.z + (z - state.z) * amount
    if dt > 0 then
        fly_step(state, position, state.x * dt, state.y * dt, state.z * dt)
        if flight == state then update_fall_info(state, now) end
    end
end

local function play_clip(state, clip, blend)
    state.layer:call(change_motion, clip.bank, motion_id, clip.first, blend, 1, 1)
    state.clip, state.blend_until, state.frame = clip, os.clock() + blend / 50, clip.first
    state.missed = 0
    state.observed_first, state.observed_last, state.observed_logged = nil, nil, false
    log.info("[DDON Reborn flight] Motion: " .. clip.label)
end

local function travel_clip(state)
    if state.preview_until then return state.wanted or hover end
    local clip = state.clip
    if state.travel == ascend then return ascend end
    if state.travel == forward then
        if clip == forward or clip == enter_forward then return clip end
        return enter_forward
    end
    if state.travel == backward then
        if clip == backward or clip == enter_back then return clip end
        return enter_back
    end
    if clip == forward or clip == enter_forward or clip == return_idle then return return_idle end
    if clip == backward or clip == enter_back or clip == end_back then return end_back end
    return hover
end

local function animate()
    local state = flight
    if not state or not state.ready then return end
    local layer = state.layer
    local clip = travel_clip(state)
    local node = layer:get_HighestWeightMotionNode()
    local current = node and node:get_MotionBankID() == clip.bank and node:get_MotionID() == motion_id
    if state.clip ~= clip then
        play_clip(state, clip, 8.0)
    elseif not current then
        if os.clock() < state.blend_until then return end
        layer:call(change_motion, clip.bank, motion_id, state.frame, 0.0, 1, 1)
        state.missed = (state.missed or 0) + 1
        assert(state.missed <= 45, "DD2 rejected " .. clip.label .. ".")
    else
        state.missed = 0
        state.frame = layer:get_Frame()
        if state.frame >= clip.last - 1 then
            if clip == enter_forward then
                play_clip(state, forward, 4.0)
            elseif clip == enter_back then
                play_clip(state, backward, 4.0)
            elseif clip == return_idle or clip == end_back then
                play_clip(state, hover, 6.0)
            else
                local blend = (clip == forward or clip == backward) and 0.0 or 6.0
                layer:call(change_motion, clip.bank, motion_id, clip.first, blend, 1, 1)
                state.blend_until, state.frame = os.clock() + blend / 50, clip.first
            end
        end
    end
end

local function observe_motion()
    local state = flight
    local clip = state and state.clip
    if not clip or (state.observed_logged and not state.verifying) then return end
    local node = state.layer:get_HighestWeightMotionNode()
    if not node or node:get_MotionBankID() ~= clip.bank or node:get_MotionID() ~= motion_id then return end
    local frame = state.layer:get_Frame()
    state.observed_first = state.observed_first or frame
    state.observed_last = math.max(state.observed_last or frame, frame)
    if not state.observed_logged and state.observed_last - state.observed_first >= 5 then
        state.observed_logged = true
        log.info(("[DDON Reborn flight] DD2 evaluated %s on bank %d, frames %.1f to %.1f."):format(
            clip.label, clip.bank, state.observed_first, state.observed_last))
    end
    if state.verifying and state.observed_first <= 12 and state.observed_last >= clip.last - 3 then
        log.info(("[DDON Reborn flight] Verified %s bank %d through frame %.1f of %d."):format(
            clip.label, clip.bank, state.observed_last, clip.last))
        if clip == hover then
            state.wanted = ascend
        else
            stop_with_status("Idle hover and Ascend evaluated in DD2.")
        end
    end
end

local function guard(fn)
    local ok, reason = pcall(fn)
    if not ok then
        stop_flight()
        status = "Flight stopped. " .. tostring(reason)
        log.error("[DDON Reborn flight] " .. status)
    end
end

re.on_frame(function()
    guard(function()
        local down = alt_down() and key(0x47, "G") == 1
        local pressed = down and not key_was_down
        key_was_down = down
        if pressed then
            log.info("[DDON Reborn flight] Alt+G detected.")
            if flight then request_toggle() elseif not queued then start_flight() end
        end
        if queued and os.clock() >= queued then
            queued = nil
            start_flight()
        end
    end)
end)
local camera_hook_ok, camera_hook_error = pcall(install_camera_hook)
if not camera_hook_ok then
    log.info("[DDON Reborn flight] Could not register camera following: " .. tostring(camera_hook_error))
end
log.info("[DDON Reborn flight] Controls loaded with airborne tracking and camera following.")
re.on_pre_application_entry("UpdateMotion", function() guard(animate) end)
re.on_application_entry("UpdateMotion", function() guard(observe_motion) end)
re.on_application_entry("LateUpdateBehavior", function() guard(move) end)
re.on_script_reset(stop_flight)

re.on_draw_ui(function()
    if not imgui.collapsing_header("DDON Reborn - Mystic Flight") then return end
    imgui.text(status)
    imgui.text("Alt+G toggles flight. WASD steers, Space rises, Ctrl descends.")
    local changed, value = imgui.slider_float("Flight speed (m/s)", speed, 1, 5)
    local timer_changed, timer = imgui.checkbox("Timed test (5.5 s, next flight)", timed_test)
    if changed then speed = value end
    if timer_changed then timed_test = timer end
    if json and (changed or timer_changed) then
        json.dump_file(settings_path, {speed = speed, timed_test = timed_test})
    end
    if queued then
        if imgui.button("Cancel takeoff") then
            queued = nil
            status = "Takeoff cancelled."
        end
    else
        if imgui.button(flight and (flight.preview_until and "Stop preview" or "Land") or "Start flight") then
            request_toggle()
        end
        if not flight and not queued then
            if imgui.button("Verify Idle and Ascend") then
                guard(start_verification)
            elseif imgui.button("Preview Ascend") then
                guard(function() start_flight(ascend) end)
            elseif imgui.button("Preview idle pose") then
                guard(function() start_flight(hover) end)
            end
        end
    end
end)

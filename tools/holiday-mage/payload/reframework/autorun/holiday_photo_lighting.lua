local mathx = require("DragonCore.game.mathx")
local tree_lights = require("_TransmogifyUtils/holiday_tree_lights")
local clock = require("_TransmogifyUtils/holiday_showcase_clock")
local showcase_npc = require("_TransmogifyUtils/showcase_npc")
local request_file = "holiday_photo_lighting.json"
local camera_file = "holiday_showcase_camera.json"
local request = json.load_file(request_file) or {}
local saved = json.load_file(camera_file) or {}
local function camera_value(key, default, low, high)
    local value = saved[key]
    if type(value) ~= "number" or value ~= value then return default end
    return math.max(low, math.min(high, value))
end
if request.resume_until and os.time() > request.resume_until then
    request.stage_requested, request.orbit_requested, request.resume_until = false, false, nil
end
local command = request and request.stage_requested and "stage"
local lights, anchor, owner, owner_scene = {}, nil, nil, nil
local strength, next_update = 1, 0
local status = "Ready"
local last_npc_error
local showcase_enabled = false
local orbit
local speed, zoom = camera_value("speed", 0, 0, 60), camera_value("zoom", 1, .70, 1.85)
local horizontal_angle = camera_value("horizontal_angle", 24, -180, 180)
local vertical_angle = camera_value("vertical_angle", -8, -55, 45)
local move_x = camera_value("move_x", 0, -3, 3)
local move_y = camera_value("move_y", 0, -2, 3)
local move_z = camera_value("move_z", 0, -4, 2)
local camera_status
local camera_shift
local default_camera_requested = false

local rig = {
    {name = "Warm key", offset = {1.25, 2.35, 2.05}, color = {1, .89, .74}, range = 6, intensity = 3.4},
    {name = "Soft fill", offset = {-1.6, 1.20, 1.65}, color = {.80, .89, 1}, range = 5, intensity = 1.45},
    {name = "Gold rim", offset = {-1.15, 2.2, -1.55}, color = {1, .74, .49}, range = 5, intensity = 2.4},
}

local function context()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    local player = manager and manager:get_ManualPlayer()
    if not player or not player:get_Valid() then return end
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    local object = player:get_GameObject()
    if object and scene then return player, scene, object:get_Transform() end
end

local function clear()
    for _, record in ipairs(lights) do
        pcall(function()
            if record.light then record.light:call("set_Intensity", 0) end
        end)
        pcall(function()
            if record.object:get_Valid() then record.object:destroy(record.object) end
        end)
    end
    lights, anchor, owner, owner_scene = {}, nil, nil, nil
end

local function stage(transform)
    local create = assert(sdk.find_type_definition("via.GameObject"):get_method(
        "create(System.String, via.Folder)"), "Game object factory unavailable")
    local point_light = assert(sdk.typeof("via.render.PointLight"), "Point lights unavailable")
    local position, rotation = transform:get_Position(), transform:get_Rotation()
    anchor = {x = position.x, y = position.y, z = position.z}
    local forward = mathx.rotate(Vector3f.new(0, 0, 1), rotation)
    local length = math.sqrt(forward.x^2 + forward.z^2)
    local fx, fz = 0, 1
    if length > .001 then fx, fz = forward.x / length, forward.z / length end
    for _, spec in ipairs(rig) do
        local object = assert(create:call(nil, "Holiday Photo " .. spec.name, 0)):add_ref()
        local record = {object = object, intensity = spec.intensity}
        lights[#lights + 1] = record
        object:call(".ctor")
        local side, height, front = table.unpack(spec.offset)
        object:get_Transform():set_Position(Vector3f.new(position.x + fz * side + fx * front,
            position.y + height, position.z - fx * side + fz * front))
        local light = assert(object:call("createComponent(System.Type)", point_light))
        record.light = light
        light:call("set_ShadowEnable", false)
        light:call("set_BlackBodyRadiation", false)
        light:call("set_VolumetricScatteringIntensity", 0)
        light:call("set_ReferenceEffectiveRange", spec.range)
        light:call("set_Color", Vector3f.new(table.unpack(spec.color)))
        light:call("set_Intensity", strength * spec.intensity)
    end
    status = "Photo lights staged"
    log.info(("[Holiday Photo Lighting] Staged key, fill and rim at %.2f, %.2f, %.2f."):format(anchor.x, anchor.y, anchor.z))
end

local rotate_camera = sdk.find_type_definition("app.RotateCameraControllerBase")
local get_angle = rotate_camera and rotate_camera:get_method("get_Angle")
local set_yaw = rotate_camera and rotate_camera:get_method("setYaw")
local set_pitch = rotate_camera and rotate_camera:get_method("setPitch")
local reset_type = sdk.find_type_definition("app.camera.module.CameraReset")

local function main_camera_controller()
    local manager = sdk.get_managed_singleton("app.CameraManager")
    return manager and manager._MainCameraControllers[0]
end

local function clear_camera_shift()
    local previous = camera_shift
    camera_shift = nil
    if not previous then return end
    pcall(function()
        if sdk.get_primary_camera() == previous.camera then
            local current = previous.transform:get_position()
            local written = previous.written
            if (current.x - written.x)^2 + (current.y - written.y)^2 + (current.z - written.z)^2 < .000001 then
                previous.transform:set_position(previous.base, true)
            end
        end
    end)
end

local function stop_orbit()
    clear_camera_shift()
    local restored, reason = showcase_npc.stop()
    if not restored and reason ~= last_npc_error then
        log.warn("[Holiday Photo Lighting] Character restoration: " .. tostring(reason))
        last_npc_error = reason
    end
    local previous = orbit
    orbit, showcase_enabled = nil, false
    if previous then
        pcall(function() previous.settings[previous.distance_field] = previous.original_distance end)
        pcall(function()
            local main = main_camera_controller()
            if main and main._CurrentCameraController == previous.controller then
                set_yaw:call(previous.controller, previous.original_yaw)
                set_pitch:call(previous.controller, previous.original_pitch)
            end
        end)
        log.info("[Holiday Photo Lighting] Model showcase camera turned off.")
    end
end

local function native_camera_reset(controller)
    local ok, reset = pcall(function()
        local modules = controller:get_field("_Modulars")
        if not modules or not reset_type then return end
        local iterator = modules:GetEnumerator()
        while iterator:call("MoveNext") do
            local selector = iterator:call("get_Current")
            local module = selector and selector:get_field("_Process")
            if module and module:get_type_definition():is_a(reset_type) then return module end
        end
    end)
    if not ok or not reset then return false end
    for _, method in ipairs(reset_type:get_methods()) do
        if method:get_name() == "request" and not method:is_static() then
            local params = method:get_param_types()
            if #params == 0 then
                local called, accepted = pcall(method.call, method, reset)
                if called and accepted ~= false then return true end
            elseif #params == 1 and controller:get_type_definition():is_a(params[1]) then
                local called, accepted = pcall(method.call, method, reset, controller)
                if called and accepted ~= false then return true end
            end
        end
    end
    return false
end

local function return_to_default_camera()
    default_camera_requested = false
    stop_orbit()
    local main = main_camera_controller()
    local _, _, transform = context()
    local controller = main and main._CurrentCameraController
    if not transform or not controller or not set_yaw or not set_pitch
        or not controller:get_type_definition():is_a(rotate_camera) then
        camera_status = "Showcase off. Load into gameplay to recenter the camera."
        return
    end
    if not native_camera_reset(controller) then
        pcall(function() main:call("onWarpTarget()") end)
        local facing = mathx.rotate(Vector3f.new(0, 0, 1), transform:get_Rotation())
        set_yaw:call(controller, math.atan(-facing.x, -facing.z))
        set_pitch:call(controller, 0)
    end
    camera_status = "Showcase off. Game camera reset requested."
    log.info("[Holiday Photo Lighting] Sent the game camera a recenter request.")
end

local function translate_camera()
    clear_camera_shift()
    if not showcase_enabled or not orbit or (move_x == 0 and move_y == 0 and move_z == 0) then
        return
    end
    local camera = sdk.get_primary_camera()
    if camera ~= orbit.camera then return end
    local transform = camera:get_GameObject():get_Transform()
    local current = transform:get_position()
    local base = Vector4f.new(current.x, current.y, current.z, current.w)
    local rotation = transform:get_Rotation()
    local horizontal = mathx.rotate(Vector3f.new(move_x, 0, -move_z), rotation)
    local written = Vector4f.new(base.x + horizontal.x, base.y + horizontal.y + move_y, base.z + horizontal.z, base.w)
    transform:set_position(written, true)
    camera_shift = {camera = camera, transform = transform, base = base, written = written}
end

local function update_orbit()
    if default_camera_requested then
        return_to_default_camera()
        return
    end
    if not showcase_enabled then
        if orbit then stop_orbit() end
        return
    end
    local player, scene, player_transform = context()
    local camera = sdk.get_primary_camera()
    if not player_transform or not camera then
        if orbit then stop_orbit() end
        return
    end
    local main = main_camera_controller()
    local controller = main and main._CurrentCameraController
    if not controller or not get_angle or not set_yaw or not set_pitch
        or not controller:get_type_definition():is_a(rotate_camera) then
        if orbit then stop_orbit() end
        return
    end
    local narrow = controller["<CurrentLevelInfo>k__BackingField"]
    local settings, distance_field
    if narrow then
        settings, distance_field = narrow, "_Distance"
    else
        settings, distance_field = controller._PlayerCameraSettings, "_CameraDistance"
    end
    if not settings then return end
    if not orbit then
        local facing = mathx.rotate(Vector3f.new(0, 0, 1), player_transform:get_Rotation())
        local origin = player_transform:get_Position()
        if camera:get_WorldMatrix()[1].y < 0 then controller:call("onWarpTarget()") end
        local original_angle = get_angle:call(controller)
        orbit = {
            player = player, scene = scene, camera = camera, controller = controller, settings = settings,
            distance_field = distance_field, original_distance = settings[distance_field],
            original_yaw = original_angle.y, original_pitch = original_angle.x,
            origin = {x = origin.x, y = origin.y, z = origin.z},
            heading = math.atan(facing.x, facing.z),
        }
    end
    if player ~= orbit.player or scene ~= orbit.scene or camera ~= orbit.camera
        or controller ~= orbit.controller or settings ~= orbit.settings then
        stop_orbit()
        return
    end
    local center = player_transform:get_Position()
    local origin = orbit.origin
    if (center.x - origin.x)^2 + (center.y - origin.y)^2 + (center.z - origin.z)^2 > 36 then
        stop_orbit()
        return
    end
    local now = os.clock()
    local dt = math.max(0, math.min(now - (orbit.last or now), .05))
    local previous_dt = orbit.frame_delta or dt
    orbit.frame_delta = previous_dt + (dt - previous_dt) * .35
    orbit.last = now
    if speed > 0 then
        horizontal_angle = (horizontal_angle + speed * orbit.frame_delta + 180) % 360 - 180
    end
    local yaw = (orbit.heading + math.rad(horizontal_angle) + math.pi) % (2 * math.pi) - math.pi
    local distance = 5.2 / zoom
    if math.abs(settings[distance_field] - distance) > .001 then settings[distance_field] = distance end
    set_yaw:call(controller, yaw)
    set_pitch:call(controller, math.rad(vertical_angle))
    orbit.center = {x = center.x, y = center.y, z = center.z}
    if not orbit.reported then
        orbit.reported = true
        orbit.measure_after = now + 1.25
        log.info(("[Holiday Photo Lighting] Orbit using the game camera controller at %.2f m."):format(distance))
    end
end

local function verify_frame()
    if not orbit or not orbit.center then return end
    local subject = orbit.center
    local hood = draw.world_to_screen(Vector3f.new(subject.x, subject.y + 2.0, subject.z))
    local boots = draw.world_to_screen(Vector3f.new(subject.x, subject.y -.04, subject.z))
    local display = imgui.get_display_size()
    if not hood or not boots or not display or display.y < 1 then return end
    local matrix = orbit.camera:get_WorldMatrix()
    local eye, camera_back, camera_up = matrix[3], matrix[2], matrix[1]
    local dx, dy, dz = eye.x - subject.x, eye.y - subject.y - .96, eye.z - subject.z
    local depth = dx * camera_back.x + dy * camera_back.y + dz * camera_back.z
    local top, bottom = math.min(hood.y, boots.y) / display.y, math.max(hood.y, boots.y) / display.y
    if not orbit.projection_reported and (orbit.last or 0) > (orbit.measure_after or 0) then
        orbit.projection_reported = true
        log.info(("[Holiday Photo Lighting] Render sample: up Y %.3f, subject depth %.2f m, hood %.0f%%, boots %.0f%%.")
            :format(camera_up.y, depth, hood.y * 100 / display.y, boots.y * 100 / display.y))
    end
    if (orbit.last or 0) < (orbit.measure_after or 0) then return end
    if not orbit.frame_reported and hood.y < boots.y and top > .025 and bottom < .975 then
        orbit.frame_reported = true
        log.info(("[Holiday Photo Lighting] Rendered hood-to-boots frame verified at %.0f%%–%.0f%% of screen height.")
            :format(top * 100, bottom * 100))
    end
end

local function update()
    if command == "clear" then
        clear()
        command, status = nil, "Photo lights cleared"
        return
    end
    if not command and not anchor then return end
    local player, scene, transform = context()
    if command == "stage" and transform then
        command = nil
        if request and request.stage_requested then
            request.stage_requested = false
            json.dump_file(request_file, request)
        end
        clear()
        owner, owner_scene = player, scene
        stage(transform)
    elseif anchor then
        local position = transform and transform:get_Position()
        if not position or player ~= owner or scene ~= owner_scene or
            (position.x - anchor.x)^2 + (position.y - anchor.y)^2 + (position.z - anchor.z)^2 > 144 then
            clear()
            status = "Photo lights cleared after leaving the staging area"
        end
    end
end

re.on_frame(function()
    if tree_lights.is_active() then
        local ok, err = pcall(function()
            local _, scene, transform = context()
            tree_lights.update(scene, transform)
        end)
        if not ok then
            tree_lights.abort()
            log.error("[Holiday Tree Lights] " .. tostring(err))
        end
    end
    local now = os.clock()
    if now < next_update then return end
    next_update = now + .20
    local ok, error_message = pcall(update)
    if not ok then
        clear()
        command, status = nil, "Photo lighting could not be staged"
        log.error("[Holiday Photo Lighting] " .. tostring(error_message))
    end
    local npc_ok, npc_error = pcall(showcase_npc.update, showcase_enabled and orbit or nil)
    if not npc_ok and npc_error ~= last_npc_error then
        log.warn("[Holiday Photo Lighting] Showcase character: " .. tostring(npc_error))
        last_npc_error = npc_error
    elseif npc_ok then
        last_npc_error = nil
    end
    if orbit then
        local frame_ok, frame_error = pcall(verify_frame)
        if not frame_ok and not orbit.verify_failed then
            orbit.verify_failed = true
            log.warn("[Holiday Photo Lighting] Frame verification: " .. tostring(frame_error))
        end
    end
end)

re.on_pre_application_entry("LockScene", function()
    local ok, err = pcall(translate_camera)
    if not ok then
        move_x, move_y, move_z = 0, 0, 0
        clear_camera_shift()
        log.error("[Holiday Photo Lighting] Camera movement: " .. tostring(err))
    end
end)

re.on_application_entry("UnlockScene", clear_camera_shift)

re.on_pre_application_entry("UpdateBehavior", function()
    clear_camera_shift()
    local ok, error_message = pcall(update_orbit)
    if not ok then
        stop_orbit()
        log.error("[Holiday Photo Lighting] Orbit: " .. tostring(error_message))
    end
end)

local function draw_controls()
    imgui.text(status)
    if imgui.button("Stage here") then command = "stage" end
    imgui.same_line()
    if imgui.button("Clear lights") then command = "clear" end
    local changed, value = imgui.slider_float("Brightness", strength, 0.25, 1.75)
    if changed then
        strength = value
        for _, record in ipairs(lights) do
            pcall(function() record.light:call("set_Intensity", strength * record.intensity) end)
        end
    end
    changed, value = imgui.checkbox("Model showcase camera", showcase_enabled)
    if changed then
        showcase_enabled = value
        if not value then default_camera_requested = true end
    end
    if imgui.button("Return to default game camera") then default_camera_requested = true end
    local player, scene = context()
    showcase_npc.draw(player, scene)
    changed, value = imgui.slider_float("Orbit speed (deg/s)", speed, 0, 60, "%.0f")
    if changed then speed = value end
    changed, value = imgui.slider_float("Zoom", zoom, .70, 1.85, "%.2fx")
    if changed then zoom = value end
    changed, value = imgui.slider_float("X angle (horizontal)", horizontal_angle, -180, 180, "%.0f°")
    if changed then horizontal_angle = value end
    changed, value = imgui.slider_float("Y angle (vertical)", vertical_angle, -55, 45, "%.0f°")
    if changed then vertical_angle = value end
    changed, value = imgui.slider_float("Move sideways (X)", move_x, -3, 3, "%.2f m")
    if changed then move_x = value end
    changed, value = imgui.slider_float("Move vertically (Y)", move_y, -2, 3, "%.2f m")
    if changed then move_y = value end
    changed, value = imgui.slider_float("Move forward/back (Z)", move_z, -4, 2, "%.2f m")
    if changed then move_z = value end
    if imgui.button("Reset camera position offsets") then move_x, move_y, move_z = 0, 0, 0 end
    if imgui.button("Save showcase camera settings") then
        local ok, written = pcall(json.dump_file, camera_file, {
            speed = speed, zoom = zoom, horizontal_angle = horizontal_angle, vertical_angle = vertical_angle,
            move_x = move_x, move_y = move_y, move_z = move_z,
        })
        camera_status = ok and written ~= false and "Showcase camera settings saved." or "Could not save camera settings."
    end
    if camera_status then imgui.text(camera_status) end
    local outfit = HolidayMageOutfit or Transmogify
    if outfit and outfit.GetHolidayComparisonState then
        local original, ready, message = outfit.GetHolidayComparisonState()
        imgui.begin_disabled(not ready)
        local label = HolidayMageOutfit and "Holiday Mage" or "BAMage"
        if imgui.button(original and ("Switch to " .. label .. " colors") or ("Switch to original " .. label .. " colors")) and ready then
            outfit.RequestHolidayComparison(not original)
        end
        imgui.end_disabled()
        if message then imgui.text(message) end
    end
    clock.draw()
    tree_lights.draw()
end

local last_ui_error
re.on_draw_ui(function()
    if not imgui.tree_node("Holiday Photo Lighting") then return end
    local ok, reason = pcall(draw_controls)
    imgui.tree_pop()
    if not ok then
        local message = tostring(reason)
        if message ~= last_ui_error then log.error("[Holiday Photo Lighting] Controls: " .. message) end
        last_ui_error = message
    else
        last_ui_error = nil
    end
end)

re.on_script_reset(function()
    if orbit or anchor then
        request.orbit_requested = false
        request.stage_requested = anchor ~= nil
        request.resume_until = os.time() + 45
        json.dump_file(request_file, request)
    end
    stop_orbit()
    clear()
    tree_lights.clear()
end)

-- Fire Shield for DD2. Uses the native Magick Barrier input.
local SCRIPT_KEY = "DDONRebornRegularFireShield"
if rawget(_G, SCRIPT_KEY) then return end

local runtime = require("DragonCore.game.runtime")
local effects = require("DragonCore.game.effectplayer")
local actor_fx = require("DragonCore.game.actor_fx")
local aim = require("DragonCore.game.aim")
local mathx = require("DragonCore.game.mathx")

local CHARGE = "vfx/effects/ddon_reborn/rex_fire_charge.efx"
local HOLLOW_ORB = "vfx/effects/ddon_reborn/fire_shield_hollow.efx"
local DODGE_SMOKE = "vfx/effects/character/ch00/cm/13_ch00_dodge_019_00.efx"
local MAGIC = "AppSystem/Shell/UserData/HumanShellParamData_JobMagic.user"
local WARD_BUTTON = 1 << 29
local ORBIT_TIME, FADE_TIME = 1.15, 1.35
local ORB_SCALE, ORB_SPEED = .15, 16
local SHIELD_MIN_RADIUS, SHIELD_PADDING = 1.45, .42
local SHIELD_JOINTS = {"L_Arm_Hand", "R_Arm_Hand"}
local BASE_SHIELD_RADIUS, BASE_HOLLOW = 2.2, .72 -- Matches the native billboard and aperture presets.
local SPHERE_SEGMENTS = 48
local sphere_directions = {}
for index = 0, SPHERE_SEGMENTS - 1 do
    local angle = index * 2 * math.pi / SPHERE_SEGMENTS
    sphere_directions[index + 1] = {math.cos(angle), math.sin(angle)}
end
local MAX_ORBS, MAX_DASH_DISTANCE = 16, 8
local fire_sizes_available = true
local BLINK_ACTION = "Job04_AbsoluteAvoidanceAvoid"
local DASH_TIME, TRAIL_SPACING = .42, 1.1
local BLINK_IGNITE, BLINK_REFORM = .10, .20
local BLINK_FLASH_TIME = .22
local DASH_SEARCH_STEP, DASH_MIN_DISTANCE, DASH_WALL_GAP = .5, .4, .28
local DASH_RETREAT_ANGLES = {25, -25, 45, -45}
local FIRE_BOMB = {
    type = "shell", shell = "AppSystem/Shell/UserData/HumanShellParamData_Job08.user",
    shell_id = 91, cast = {mode = "previous"}, element = "Fire",
}
local LAVA = {
    type = "shell", shell = MAGIC, shell_id = 41, cast = {mode = "previous"},
    element = "Fire", lifetime = 4, color = {255, 105, 30, 255},
}
local ARCHER = "ch230001_02"
local TEST_ARCHER_SUFFIX = "_DDONRebornFireShieldTest"
local TEST_ARROW = {
    type = "shell", shell = "AppSystem/ch/ch230/UserData/Shell/ch230ShellParamData_Job02_Em.user",
    shell_id = 1, cast = {mode = "previous"},
}
local stale_archers_pending = true
local REQUEST_SHELL = "requestCreateShell(via.GameObject, via.vec3, via.Quaternion, app.ShellRequest.ShellCreateInfo, app.ShellParamData, app.ShellRequest.EventCreateShellSuccess, app.ShellRequest.EventBeforeShellInstantiate)"
local DESTROY = "requestDestroy(app.GenerateInfo.GenerateInfoContainer, System.Boolean, System.Boolean, System.Boolean, System.Boolean)"

local enabled, queued, shield, retaliation, archer, shells = false, nil, nil, nil, nil, nil
local release_button, concept_camera
local status = "Enable Fire Shield, then tap Magick Barrier with a staff equipped."
local test_status = "No test archer."
local button_was_down = false
local APPEARANCE_FILE = "ddon_reborn_fire_shield_appearance.json"
local appearance = {
    r = 1, g = .36, b = .08, transparency = 75,
    shield_size = 100, hollow_depth = 100,
    sphere_depth = 45, sphere_r = 1, sphere_g = .43, sphere_b = .12,
    orb_count = 5, orb_size = 100, dash_distance = 4.5, blink_orb_size = 100,
}
local appearance_ranges = {
    r = {0, 1}, g = {0, 1}, b = {0, 1}, transparency = {0, 100, 1},
    shield_size = {75, 175, 5}, hollow_depth = {0, 125, 5},
    sphere_depth = {0, 100, 1}, sphere_r = {0, 1}, sphere_g = {0, 1}, sphere_b = {0, 1},
    orb_count = {1, MAX_ORBS, 1}, orb_size = {5, 100, 5}, dash_distance = {0, MAX_DASH_DISTANCE},
    blink_orb_size = {25, 200, 5},
}
local save_appearance_at

do
    local ok, saved = pcall(function()
        local existing = fs.glob("ddon_reborn_fire_shield_appearance[.]json")
        if existing and #existing > 0 then return json.load_file(APPEARANCE_FILE) end
    end)
    if ok and type(saved) == "table" then
        for key, range in pairs(appearance_ranges) do
            local value, step = saved[key], range[3]
            if type(value) == "number" and value >= range[1] and value <= range[2] then
                appearance[key] = step and math.floor(value / step + .5) * step or value
            end
        end
    end
end

local function save_appearance()
    if not save_appearance_at then return end
    save_appearance_at = nil
    local ok, result = pcall(json.dump_file, APPEARANCE_FILE, appearance)
    if not ok or result == false then log.error("[Fire Shield] Could not save shield appearance.") end
end

local function method(type_name, signature)
    local definition = sdk.find_type_definition(type_name)
    return definition and definition:get_method(signature)
end

local start = method("app.JobMagicUserMagicBarrier", "start(via.behaviortree.ActionArg)")
local update = method("app.JobMagicUserMagicBarrier", "update(via.behaviortree.ActionArg)")
local finish = method("app.JobMagicUserMagicBarrier", "end(via.behaviortree.ActionArg)")
local process_input = method("app.JobMagicUserInputProcessor", "processMagicBarrier")
local damage = method("app.HitController", "calcDamageValue(app.HitController.DamageInfo)")
local request_shell = method("app.ShellManager", REQUEST_SHELL)
local camera_update = method("app.MainCameraController", "lateUpdate")
local color_type = sdk.find_type_definition("via.Color")
local node_info_type = sdk.find_type_definition("via.behaviortree.SetNodeInfo")
if not (start and update and finish and process_input and damage and request_shell) then
    log.error("[Fire Shield] Required DD2 methods are unavailable.")
    return
end

rawset(_G, SCRIPT_KEY, true)

local function report(message)
    status = message
    log.info("[Fire Shield] " .. message)
end

local function active(current)
    return current and current.armed and not current.hit
end

local function same_player(actor)
    return actor and runtime.player() == actor and actor:valid() and not actor.character:get_IsDead()
end

local function restore_camera_joint(view)
    if not view.joint then return end
    pcall(view.joint.set_Position, view.joint, view.native_position)
    pcall(view.joint.set_Rotation, view.joint, view.native_rotation)
    view.joint = nil
end

local function clear_concept_camera()
    if not concept_camera then return end
    local view = concept_camera
    concept_camera = nil
    restore_camera_joint(view)
end

local function toggle_concept_camera(actor)
    if concept_camera then
        clear_concept_camera()
        report("Gameplay camera restored.")
        return
    end
    if not camera_update or not same_player(actor) then
        report("The concept camera needs an active Arisen and the main gameplay camera.")
        return
    end
    local transform = actor.game_object:get_Transform()
    local facing = mathx.rotate(Vector3f.new(0, 0, 1), transform:get_Rotation())
    local forward = Vector3f.new(facing.x, 0, facing.z)
    local length = forward:length()
    if length < .05 then return end
    forward = forward * (1 / length)
    local left = Vector3f.new(-forward.z, 0, forward.x)
    local focus = transform:get_Position() + forward * 2.4 + Vector3f.new(0, .85, 0)
    local eye = focus + left * 9.3 + forward * 2.1 + Vector3f.new(0, 3.9, 0)
    if aim.terrain_hit(focus, eye) then
        report("The concept camera sightline is blocked. Try an open area.")
        return
    end
    -- DD2's camera looks along its local negative Z axis.
    concept_camera = {actor = actor, eye = eye, rotation = mathx.look_at(focus, eye)}
    report("Concept camera locked for this shot.")
end

local function apply_concept_camera(camera)
    if not camera or camera._Role ~= 0 then return end
    local view = concept_camera
    local joint, native_position, native_rotation = camera._CameraJoint, camera._Position, camera._Rotation
    if not (joint and native_position and native_rotation) then return end
    if view.joint ~= joint then restore_camera_joint(view) end
    view.joint = joint
    view.native_position = Vector3f.new(native_position.x, native_position.y, native_position.z)
    view.native_rotation = native_rotation
    joint:set_Position(view.eye)
    joint:set_Rotation(view.rotation)
end

if camera_update then
    sdk.hook(camera_update, function(args)
        if concept_camera then thread.get_hook_storage().fire_shield_concept_camera = args[2] end
    end, function(retval)
        local address = thread.get_hook_storage().fire_shield_concept_camera
        if address and concept_camera then
            local ok, reason = pcall(function() apply_concept_camera(sdk.to_managed_object(address)) end)
            if not ok then
                clear_concept_camera()
                log.error("[Fire Shield] Concept camera interrupted: " .. tostring(reason))
            end
        end
        return retval
    end)
end

local function leave_barrier_stance()
    local current = shield
    if not current or not current.armed or not current.action or not same_player(current.actor) then return end

    if current.dash and current.dash.action_requested then return end

    local manager = current.actor.character:get_ActionManager()
    if not current.exit_requested then
        current.exit_requested = true
        manager:requestActionCore(0, "NormalLocomotion", 0)
    elseif not current.exit_forced and node_info_type then
        -- Some builds keep the native turn in its stance after the first request.
        -- The matching end hook clears current.action before any later action can be touched.
        current.exit_forced = true
        local fsm = manager.Fsm
        if fsm then
            fsm:call("setCurrentNode(System.String, System.UInt32, via.behaviortree.SetNodeInfo)",
                "NormalLocomotion", 0, ValueType.new(node_info_type))
        end
    end
end

local function clear_blink_visual(dash)
    local visual = dash and dash.visual
    if not visual then return end
    dash.visual = nil
    for _, part in ipairs(visual.parts) do
        if part.object:get_Valid() then
            for _, param in ipairs(part.params) do
                pcall(part.mesh.setMaterialFloat, part.mesh, param.material, param.index, param.original)
            end
            if not part.visible then pcall(part.object.set_DrawSelf, part.object, true) end
        end
    end
    pcall(effects.stop, visual.orb)
    if visual.flash then pcall(effects.stop, visual.flash) end
end

local function clear_shield()
    local current = shield
    shield = nil
    if not current then return end
    clear_blink_visual(current.dash)
    if current.visual then effects.stop(current.visual) end
    for _, smoke in ipairs(current.dash_smoke or {}) do effects.stop(smoke) end
end

local function clear_retaliation()
    local current = retaliation
    retaliation = nil
    for _, orb in ipairs(current and current.orbs or {}) do effects.stop(orb.handle) end
end

local function clear_shells()
    local current = shells
    shells = nil
    if not current then return end
    pcall(current.owner.destroy_shells, current.owner, current.records)
    for _, pool in ipairs(current.pools) do effects.stop(pool) end
end

local function shield_bounds(transform)
    local feet = transform:get_Position()
    local head_joint = transform:getJointByName("Head_0")
    local head = head_joint and head_joint:get_Position() or feet + Vector3f.new(0, 1.85, 0)
    local center = (feet + head) * .5
    local reach = (head - center):length()
    for _, name in ipairs(SHIELD_JOINTS) do
        local joint = transform:getJointByName(name)
        if joint then reach = math.max(reach, (joint:get_Position() - center):length()) end
    end
    return center, math.max(SHIELD_MIN_RADIUS, reach + SHIELD_PADDING)
end

local function refresh_shield_orb(current, fade)
    local transform = current.actor.game_object:get_Transform()
    local center, radius = shield_bounds(transform)
    local scale = radius / SHIELD_MIN_RADIUS
    local size, depth = appearance.shield_size, appearance.hollow_depth
    current.sphere_center, current.sphere_fade = center, fade
    current.sphere_radius = BASE_SHIELD_RADIUS * size / 100 * scale

    local opacity = fade * (1 - appearance.transparency / 100)
    if opacity <= 0 then
        if current.visual then effects.stop(current.visual) end
        current.visual, current.visual_requested = nil, nil
        return
    end

    local path = HOLLOW_ORB
    if size ~= 100 or depth ~= 100 then
        path = ("vfx/effects/ddon_reborn/fire_shield_hollow_%03d_%03d.efx"):format(size, depth)
    end
    local handle = current.visual
    if current.visual_requested ~= path then
        current.visual_requested = path
        local options = {position = center, rotation = transform:get_Rotation(), scale = scale}
        local replacement, reason = effects.play(path, options)
        if not replacement then
            report("Shield preset unavailable. Restart DD2 with the updated hollow orb PAK.")
            log.error("[Fire Shield] " .. tostring(reason))
            if not handle and path ~= HOLLOW_ORB then replacement = effects.play(HOLLOW_ORB, options) end
        end
        if replacement then
            if handle then effects.stop(handle) end
            current.visual, handle = replacement, replacement
        end
    end
    if not handle then return end
    handle.tr:set_Position(center)
    handle.tr:set_LocalScale(Vector3f.new(scale, scale, scale))
    if color_type and handle.ep then
        local color = ValueType.new(color_type)
        color:call(".ctor(via.vec4)", Vector4f.new(appearance.r, appearance.g, appearance.b, opacity))
        pcall(handle.ep.call, handle.ep, "set_Color", color)
    end
end

local function sphere_color(opacity, highlight)
    local r = math.floor(255 * (appearance.sphere_r + (1 - appearance.sphere_r) * highlight))
    local g = math.floor(255 * (appearance.sphere_g + (1 - appearance.sphere_g) * highlight))
    local b = math.floor(255 * (appearance.sphere_b + (1 - appearance.sphere_b) * highlight))
    return (math.floor(255 * opacity + .5) << 24) | (b << 16) | (g << 8) | r
end

local function draw_sphere_band(center, a, b, inner, outer, color)
    local ax, ay = a.x - center.x, a.y - center.y
    local bx, by = b.x - center.x, b.y - center.y
    draw.filled_quad(center.x + ax * inner, center.y + ay * inner,
        center.x + ax * outer, center.y + ay * outer,
        center.x + bx * outer, center.y + by * outer,
        center.x + bx * inner, center.y + by * inner, color)
end

local function draw_shield_sphere()
    local current = shield
    local depth = appearance.sphere_depth / 100
    if not current or not current.sphere_center or current.sphere_fade <= 0 or depth == 0 then return end
    local camera = sdk.get_primary_camera()
    local world = camera and camera:get_WorldMatrix()
    local eye = world and world[3]
    if not eye then return end
    local center, radius = current.sphere_center, current.sphere_radius
    local offset = Vector3f.new(eye.x, eye.y, eye.z) - center
    local distance = offset:length()
    if distance <= radius * 1.08 then return end

    -- Project the circle of tangency so the outline stays on the sphere's visible edge.
    local toward_eye = offset * (1 / distance)
    local reference = math.abs(toward_eye.y) < .95 and Vector3f.new(0, 1, 0) or Vector3f.new(1, 0, 0)
    local right = reference:cross(toward_eye)
    right = right * (1 / right:length())
    local up = toward_eye:cross(right)
    local ratio = radius / distance
    local ring_center = center + toward_eye * (radius * ratio)
    local ring_radius = radius * math.sqrt(1 - ratio * ratio)
    local screen_center = draw.world_to_screen(ring_center)
    if not screen_center then return end
    local rim = {}
    for index, direction in ipairs(sphere_directions) do
        rim[index] = draw.world_to_screen(ring_center
            + (right * direction[1] + up * direction[2]) * ring_radius)
    end

    local hollow = math.max(.001, BASE_HOLLOW * appearance.hollow_depth / 100)
    local inner_rim = 1 - (1 - hollow) * (.15 + .55 * depth)
    local fade = current.sphere_fade
    local pulse = .72 + .28 * math.sin(current.elapsed * 3.4)
    local glass = sphere_color((.025 + .045 * depth) * fade, 0)
    local glow = sphere_color((.035 + .065 * depth) * pulse * fade, 0)
    for index = 1, SPHERE_SEGMENTS do
        local a, b = rim[index], rim[index % SPHERE_SEGMENTS + 1]
        if a and b then
            local reflection = .7 + .3 * math.sin(index * 6 * math.pi / SPHERE_SEGMENTS - current.elapsed * 2.2)
            local edge = sphere_color((.065 + .17 * depth) * pulse * fade * reflection, .18)
            draw_sphere_band(screen_center, a, b, hollow, inner_rim, glass)
            draw_sphere_band(screen_center, a, b, inner_rim, 1, edge)
            draw_sphere_band(screen_center, a, b, 1, 1.035 + .025 * depth, glow)
            draw.line(a.x, a.y, b.x, b.y, sphere_color(.44 * pulse * fade * reflection, .3))
        end
    end

    local facet_color = sphere_color(.55 * pulse * fade, .4)
    local first = math.floor(current.elapsed * 5) % 12
    for index = first + 1, SPHERE_SEGMENTS, 12 do
        local point = rim[index]
        if point then
            local rx, ry = point.x - screen_center.x, point.y - screen_center.y
            local side = .027 + .014 * pulse
            draw.filled_quad(point.x + rx * .037, point.y + ry * .037,
                point.x - ry * side, point.y + rx * side,
                point.x - rx * .037, point.y - ry * .037,
                point.x + ry * side, point.y - rx * side, facet_color)
        end
    end
end

local function orbit_position(orb, center, time)
    local angle = orb.phase + time * orb.rate
    local x, y, z = orb.radius * math.cos(angle), 0, orb.radius * math.sin(angle)
    -- Tilt each orbital plane independently around both axes.
    y, z = y * orb.cx - z * orb.sx, y * orb.sx + z * orb.cx
    x, z = x * orb.cy + z * orb.sy, z * orb.cy - x * orb.sy
    return center + Vector3f.new(x, y + orb.height, z)
end

local function play_retaliation_orb(position, rotation, size)
    local options = {position = position, rotation = rotation, scale = ORB_SCALE}
    if size < 100 and fire_sizes_available then
        local file = ("vfx/effects/ddon_reborn/orbit_fire_%02d.efx"):format(size)
        local handle = effects.play(file, options)
        if handle then return handle end
        fire_sizes_available = false
        log.info("[Fire Shield] Fire size pack unavailable. Using transform scale until scripts reload.")
    end
    options.scale = ORB_SCALE * size / 100
    return effects.play(CHARGE, options)
end

local function begin_retaliation(current)
    clear_retaliation()
    local position = current.actor.game_object:get_Transform():get_Position()
    local rotation = current.actor.game_object:get_Transform():get_Rotation()
    local volley = {
        owner = current.actor, target = current.target, test_ground = current.test_ground,
        origin = position, orbs = {}, elapsed = 0,
    }
    retaliation = volley
    local count, size = appearance.orb_count, appearance.orb_size
    for i = 1, count do
        local pitch, yaw = (math.random() - .5) * .95, (math.random() - .5) * 2 * math.pi
        local orb = {
            phase = (i - 1) * 2 * math.pi / count + math.random() * .35,
            rate = 4.2 + math.random(), radius = 1.05 + math.random() * .35,
            height = 1 + math.random() * .55, launch = ORBIT_TIME + (i - 1) * .08,
            cx = math.cos(pitch), sx = math.sin(pitch), cy = math.cos(yaw), sy = math.sin(yaw),
        }
        orb.position = orbit_position(orb, position, 0)
        local handle, reason = play_retaliation_orb(orb.position, rotation, size)
        assert(handle, reason)
        orb.handle = handle
        volley.orbs[i] = orb
    end
    local message = current.test_ground and "Test break. Fire orbs forming." or "Hit detected. Fire orbs forming."
    report(current.dash_note and (message .. " " .. current.dash_note) or message)
end

local function target_positions(object)
    if not object or not object:get_Valid() then return end
    local character = object:call("getComponent(System.Type)", sdk.typeof("app.Character"))
    if not character or not character:get_Valid() or character:get_IsDead() then return end
    local transform = object:get_Transform()
    local feet = transform:get_Position()
    local hip = transform:getJointByName("Hip")
    return hip and hip:get_Position() or feet + Vector3f.new(0, 1, 0), feet
end

local function dash_landing(origin, heading, distance)
    local point = origin + heading * distance
    local ground = aim.terrain_hit(point + Vector3f.new(0, .75, 0), point - Vector3f.new(0, 1.1, 0))
    if not ground or ground.y > origin.y + .6 or ground.y < origin.y - 1.05 then return end
    local landing = Vector3f.new(point.x, ground.y + .05, point.z)
    local side = Vector3f.new(-heading.z * .36, 0, heading.x * .36)
    local supported = false
    local front_pad = heading * DASH_WALL_GAP
    for _, offset in ipairs({side, side * -1}) do
        local support = aim.terrain_hit(landing + offset + Vector3f.new(0, .36, 0),
            landing + offset - Vector3f.new(0, .55, 0))
        supported = supported or support ~= nil
        local chest = offset + Vector3f.new(0, .95, 0)
        if aim.terrain_hit(origin + chest, landing + chest + front_pad) then return end
    end
    if not supported then return end
    for _, height in ipairs({.4, 1.55}) do
        local up = Vector3f.new(0, height, 0)
        if aim.terrain_hit(origin + up, landing + up + front_pad) then return end
    end
    if aim.terrain_hit(landing + Vector3f.new(0, .2, 0), landing + Vector3f.new(0, 1.85, 0)) then return end
    return landing
end

local function leave_dash_smoke(current, position, rotation, scale)
    local ok, smoke = pcall(effects.play, DODGE_SMOKE, {
        position = position + Vector3f.new(0, .18, 0), rotation = rotation, scale = scale, lifetime = .5,
    })
    if ok and smoke then current.dash_smoke[#current.dash_smoke + 1] = smoke end
end

local function blink_parts(actor)
    local parts, seen = {}, {}
    local mesh_type = sdk.typeof("via.render.Mesh")
    local function visit(object)
        if not object or seen[object] or not object:get_Valid() then return end
        seen[object] = true
        local mesh = object:call("getComponent(System.Type)", mesh_type)
        if mesh and object:get_DrawSelf() then
            local params = {}
            for material = 0, mesh:get_MaterialNum() - 1 do
                for index = 0, mesh:getMaterialVariableNum(material) - 1 do
                    if mesh:getMaterialVariableName(material, index) == "DitherFadeRate" then
                        local original = mesh:getMaterialFloat(material, index)
                        if type(original) == "number" then
                            params[#params + 1] = {material = material, index = index, original = original}
                        end
                        break
                    end
                end
            end
            parts[#parts + 1] = {object = object, mesh = mesh, params = params, visible = true}
        end
        local child = object:get_Transform():call("get_Child")
        while child do
            visit(child:get_GameObject())
            child = child:call("get_Next")
        end
    end
    visit(actor.game_object)
    local character = actor.character
    for _, weapon in pairs({character:get_RightWeapon(), character:get_LeftWeapon()}) do
        if weapon:get_Valid() then visit(weapon:get_GameObject()) end
    end
    return parts
end

local function begin_blink_visual(current, transform)
    local dash = current.dash
    local parts = blink_parts(current.actor)
    if #parts == 0 then
        log.error("[Fire Shield] Could not find the Arisen's render parts for the blink.")
        return
    end
    local center = shield_bounds(transform)
    local offset = center - dash.origin
    local path = CHARGE
    if appearance.blink_orb_size ~= 100 then
        path = ("vfx/effects/ddon_reborn/blink_fire_%03d.efx"):format(appearance.blink_orb_size)
    end
    local options = {position = center, rotation = dash.rotation, scale = .18}
    local orb, reason = effects.play(path, options)
    if not orb and path ~= CHARGE then
        log.info("[Fire Shield] Blink size preset unavailable. Using the original fire orb.")
        path = CHARGE
        orb, reason = effects.play(path, options)
    end
    if not orb then
        log.error("[Fire Shield] Could not start the blink orb: " .. tostring(reason))
        return
    end
    dash.visual = {parts = parts, offset = offset, orb = orb, path = path}
    current.blink_visual_started = true
end

local function ease_blink(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function update_blink_visual(dash, position, elapsed, travel)
    local visual = dash.visual
    local ignite = ease_blink(elapsed / BLINK_IGNITE)
    local reform = ease_blink((elapsed - BLINK_IGNITE - DASH_TIME) / BLINK_REFORM)
    local model = math.max(1 - ignite, reform)
    for index, part in ipairs(visual.parts) do
        if part.object:get_Valid() then
            for _, param in ipairs(part.params) do
                part.mesh:setMaterialFloat(param.material, param.index, param.original * model)
            end
            -- Materials without the dither parameter emerge in successive groups under the flare.
            local threshold = #part.params > 0 and 0 or .38 + .12 * (index % 4)
            local visible = model > threshold
            if part.visible ~= visible then
                part.object:set_DrawSelf(visible)
                part.visible = visible
            end
        end
    end

    local center = position + visual.offset
    local pulse = .84 + .16 * math.sin(travel * math.pi * 3)
    local opacity = math.min(1, (.22 + ignite) * (1 - reform) * pulse)
    local scale = (.18 + .32 * ignite) * (1 - .68 * reform) * pulse
    visual.orb.tr:set_Position(center)
    visual.orb.tr:set_LocalScale(Vector3f.new(scale, scale, scale))
    if color_type and visual.orb.ep then
        local color = ValueType.new(color_type)
        color:call(".ctor(via.vec4)", Vector4f.new(1, .79, .48, opacity))
        pcall(visual.orb.ep.call, visual.orb.ep, "set_Color", color)
    end
    if travel >= 1 and not visual.arrived then
        visual.arrived = true
        local ok, flash = pcall(effects.play, visual.path, {
            position = center, rotation = dash.rotation, scale = .36, lifetime = BLINK_FLASH_TIME,
        })
        if ok then visual.flash = flash end
    end
end

local function find_dash_landing(origin, heading, maximum)
    local distance = maximum
    local minimum = math.min(maximum, DASH_MIN_DISTANCE)
    while true do
        local landing = dash_landing(origin, heading, distance)
        if landing then return landing, distance end
        if distance <= minimum then return end
        distance = math.max(minimum, distance - DASH_SEARCH_STEP)
    end
end

local function start_break_dash(current)
    local maximum = appearance.dash_distance
    if maximum == 0 then
        current.dash_note = "Blink distance is set to 0 m."
        return
    end
    local actor = current.actor
    local transform = actor.game_object:get_Transform()
    local origin, rotation = transform:get_Position(), transform:get_Rotation()
    local back = mathx.rotate(Vector3f.new(0, 0, -1), rotation)
    local heading = Vector3f.new(back.x, 0, back.z)
    local length = heading:length()
    if length < .05 then return end
    heading = heading * (1 / length)

    local landing, distance = find_dash_landing(origin, heading, maximum)
    if not landing then
        for _, degrees in ipairs(DASH_RETREAT_ANGLES) do
            local angle = math.rad(degrees)
            local c, s = math.cos(angle), math.sin(angle)
            local direction = Vector3f.new(heading.x * c - heading.z * s, 0, heading.x * s + heading.z * c)
            landing, distance = find_dash_landing(origin, direction, maximum)
            if landing then
                current.dash_note = ("Blink angled around an obstruction (%.1f m)."):format(distance)
                break
            end
        end
    elseif distance < maximum then
        current.dash_note = ("Blink shortened to %.1f m."):format(distance)
    end
    if not landing then
        current.dash_note = "No clear landing behind the Arisen."
        return
    end

    current.dash = {origin = origin, offset = landing - origin, landing = landing,
        distance = distance, rotation = rotation, elapsed = 0, next_trail = TRAIL_SPACING}
    current.dash.action_requested = actor:request_action(BLINK_ACTION, 0)
    if not current.dash.action_requested then
        log.error("[Fire Shield] Could not request " .. BLINK_ACTION .. ": "
            .. tostring(actor.errors.request_action))
    end
    current.dash_smoke = {}
    leave_dash_smoke(current, origin, rotation, .65)
    local ok, reason = pcall(begin_blink_visual, current, transform)
    if not ok then
        clear_blink_visual(current.dash)
        log.error("[Fire Shield] Could not initialize the blink visuals: " .. tostring(reason))
    end
end

local function advance_break_dash(current, dt)
    local dash = current.dash
    local transform = current.actor.game_object:get_Transform()
    dash.elapsed = dash.elapsed + dt
    local ignition = dash.visual and BLINK_IGNITE or 0
    local travel = math.max(0, math.min(1, (dash.elapsed - ignition) / DASH_TIME))
    local progress = ease_blink(travel)
    if not dash.landed then
        while dash.next_trail <= progress * dash.distance and dash.next_trail < dash.distance - .25 do
            leave_dash_smoke(current, dash.origin + dash.offset * (dash.next_trail / dash.distance), dash.rotation, .4)
            dash.next_trail = dash.next_trail + TRAIL_SPACING
        end
        transform:set_Position(dash.origin + dash.offset * progress)
        dash.landed = travel >= 1
    elseif not dash.settled then
        -- Correct one large rollback while allowing regular movement during the reform.
        if (transform:get_Position() - dash.landing):length() > math.max(.25, dt * 10) then
            transform:set_Position(dash.landing)
        end
        dash.settled = true
        local travelled = (transform:get_Position() - dash.origin):length()
        log.info(("[Fire Shield] Break dash completed (%.1f m)."):format(travelled))
    end

    if dash.visual then update_blink_visual(dash, transform:get_Position(), dash.elapsed, travel) end
    local tail = dash.visual and BLINK_REFORM or 0
    if dash.settled and dash.elapsed >= ignition + DASH_TIME + tail then
        clear_blink_visual(dash)
        current.dash = nil
    end
end

local function break_shield(current)
    local transform = current.actor.game_object:get_Transform()
    local forward = mathx.rotate(Vector3f.new(0, 0, 1), transform:get_Rotation())
    local ahead = transform:get_Position() + Vector3f.new(forward.x * 6, 0, forward.z * 6)
    current.test_ground = aim.terrain_hit(ahead + Vector3f.new(0, 3, 0), ahead - Vector3f.new(0, 4, 0)) or ahead
    current.target = archer and archer.owner == current.actor and archer.object or nil
    current.hit = true
end

local function spawn_impact(owner, node, position)
    local result = owner:spawn_shell(node, {from = {
        pos = position, rot = owner.game_object:get_Transform():get_Rotation(),
    }})
    if not result or not result.record then error(owner.errors.spawn_shell or "Fire impact shell failed") end
    if not shells then shells = {owner = owner, records = {}, pools = {}, remaining = 7} end
    shells.remaining = 7
    shells.records[#shells.records + 1] = result.record
end

local function impact(volley, target, feet)
    if volley.bomb then return end
    volley.bomb = true
    spawn_impact(volley.owner, FIRE_BOMB, target)
    local ground = aim.terrain_hit(feet + Vector3f.new(0, .6, 0), feet - Vector3f.new(0, 3, 0)) or feet
    spawn_impact(volley.owner, LAVA, ground)
    local pool, reason = effects.play(CHARGE, {position = ground + Vector3f.new(0, .05, 0), lifetime = 4})
    if pool then
        shells.pools[#shells.pools + 1] = pool
        pool.tr:set_LocalScale(Vector3f.new(1.25, .06, 1.25))
    else
        log.error("[Fire Shield] Molten pool visual: " .. tostring(reason))
    end
    report("First orb landed. Fire bomb and ground fire triggered.")
end

local function tick_retaliation(dt)
    local volley = retaliation
    if not volley then return end
    volley.elapsed = volley.elapsed + dt
    local target, feet = target_positions(volley.target)
    if not target and volley.test_ground then
        feet = volley.test_ground
        target = feet + Vector3f.new(0, 1, 0)
    end
    if volley.elapsed > ORBIT_TIME + 3 or (volley.elapsed >= ORBIT_TIME and not target) then
        if not volley.bomb then report("Fire orbs dispersed without a reachable attacker.") end
        clear_retaliation()
        return
    end
    local flying = false
    for _, orb in ipairs(volley.orbs) do
        if not orb.done then
            if volley.elapsed < orb.launch then
                orb.position = orbit_position(orb, volley.origin, volley.elapsed)
            elseif target then
                local delta = target - orb.position
                local distance = delta:length()
                local step = math.min(distance, ORB_SPEED * dt)
                local next_position = distance > 0 and orb.position + delta * (step / distance) or target
                local wall = step > 0 and aim.terrain_hit(orb.position, next_position)
                if wall or distance <= step + .20 then
                    orb.done = true
                    effects.stop(orb.handle)
                    if not wall then impact(volley, target, feet) end
                else
                    orb.position = next_position
                end
            end
            if not orb.done then
                flying = true
                orb.handle.tr:set_Position(orb.position)
            end
        end
    end
    if not flying then
        if not volley.bomb then report("The terrain stopped the fire orbs.") end
        clear_retaliation()
    end
end

-- Native hooks only capture the effect/hit or gate this test actor's outgoing shells.
sdk.hook(process_input, function(args)
    if not enabled or not (shield or retaliation or release_button) then return end
    local processor = sdk.to_managed_object(args[2])
    local actor = (shield and shield.actor) or (retaliation and retaliation.owner) or release_button
    if processor and actor and processor:get_Chara() == actor.character then
        thread.get_hook_storage().fire_shield_input = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end, function(retval)
    if thread.get_hook_storage().fire_shield_input then return sdk.to_ptr(0) end
    return retval
end)

sdk.hook(start, function(args)
    if enabled and not (shield or retaliation or release_button) then
        thread.get_hook_storage().fire_shield_action = sdk.to_managed_object(args[2])
    end
end, function(retval)
    local action = thread.get_hook_storage().fire_shield_action
    if action then
        local actor = runtime.player()
        if same_player(actor) and action:get_field("Chara") == actor.character then
            shield = {actor = actor, action = action, elapsed = 0}
        end
    end
    return retval
end)

sdk.hook(update, function(args)
    local current = shield
    if current and not current.armed and current.action == sdk.to_managed_object(args[2]) then
        thread.get_hook_storage().fire_shield_capture = current
    end
end, function(retval)
    local current = thread.get_hook_storage().fire_shield_capture
    if current and current == shield and current.actor.character:get_IsGuard() then
        local effect = current.action:get_field("Effect")
        if effect then
            effect:killAll()
            current.armed = true
            report("Armed. Waiting for the first hit.")
        end
    end
    return retval
end)

sdk.hook(finish, function(args)
    local current = shield
    if current and current.action == sdk.to_managed_object(args[2]) then
        if current.armed then
            -- Read the track before the native end can release or change it.
            thread.get_hook_storage().fire_shield_stance = {
                actor = current.actor, track = current.action:get_AllowTrack(),
            }
        end
        current.action = nil
    end
end, function(retval)
    local stance = thread.get_hook_storage().fire_shield_stance
    if stance and stance.track and same_player(stance.actor) then
        local human = stance.actor.character:get_Human()
        local overwriter = human and human:get_PlayerTrackOverwriter()
        if overwriter and overwriter.AllowTrack == stance.track then human:setAllowTrack(nil) end
    end
    return retval
end)

sdk.hook(damage, function(args)
    local current = shield
    if not active(current) then return end
    local info = sdk.to_managed_object(args[3])
    if info and info:get_DamageOwnerHitController() == current.actor.hit then
        local owner = info["<AttackOwnerObject>k__BackingField"]
        if owner ~= current.actor.game_object then
            local storage = thread.get_hook_storage()
            storage.fire_shield = {current = current, info = info, owner = owner}
        end
    end
end, function(retval)
    local hit = thread.get_hook_storage().fire_shield
    if hit and hit.current == shield and active(hit.current) then
        hit.current.hit, hit.current.target = true, hit.owner
        hit.info.Damage = 0
    end
    return retval
end)

sdk.hook(request_shell, function(args)
    local test = archer
    if not test or not test.object or sdk.to_managed_object(args[3]) ~= test.object then return end
    if active(shield) and shield.actor == test.owner then
        test.shots = test.shots + 1
    else
        thread.get_hook_storage().fire_shield_blocked = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end, function(retval)
    if thread.get_hook_storage().fire_shield_blocked then return sdk.to_ptr(0) end
    return retval
end)


local function destroy_test_object(object)
    if object and object:get_Valid() then object:destroy(object) end
end

local function sweep_stale_archers()
    local manager = sdk.get_managed_singleton("app.EnemyManager")
    local list = manager and manager._EnemyList
    if not list then return false end
    local marked = {}
    for i = 0, list._size - 1 do
        local entry = list._items[i]
        local character = entry and entry._Chara
        local object = character and character:get_Valid() and character:get_GameObject()
        if object and object:get_Valid() and tostring(object:get_Name()):sub(-#TEST_ARCHER_SUFFIX) == TEST_ARCHER_SUFFIX then
            marked[#marked + 1] = object
        end
    end
    for _, object in ipairs(marked) do destroy_test_object(object) end
    return true
end

local function clear_test_arrow(test)
    if test.arrow then
        actor_fx.destroy_shells_of(test.emitter, {test.arrow})
        test.arrow = nil
    end
end

local function remove_archer()
    local test = archer
    archer = nil
    test_status = "No test archer."
    if not test then return end

    pcall(clear_test_arrow, test)
    if test.requested then
        local object = test.object or test.instance["<Instance>k__BackingField"]
        local ok, reason = pcall(test.manager.call, test.manager, DESTROY, test.info, false, false, false, false)
        if not ok then log.error("[Fire Shield] Could not cancel the test archer's generation: " .. tostring(reason)) end
        destroy_test_object(object)
    end
end

local function archer_prefab(manager, id)
    local catalog = manager._CatalogCtrl._EnemyCatalog["<MergedCatalog>k__BackingField"]
    for _, entry in pairs(catalog._entries) do
        if entry.key == id and entry.value then
            local holder = entry.value._Item
            return holder and holder._Item
        end
    end
end

local function spawn_method()
    local definition = sdk.find_type_definition("app.GenerateManager")
    -- The callback types carry build-specific suffixes.
    for _, candidate in ipairs(definition:get_methods()) do
        if candidate:get_name() == "requestCreateInstance" and candidate:get_num_params() == 6 then
            local parameters = candidate:get_param_types()
            if parameters[1]:get_full_name() == "app.PrefabController"
                    and parameters[2]:get_full_name() == "app.GenerateInfo.GenerateInfoContainer"
                    and parameters[3]:get_full_name() == "System.Int32"
                    and parameters[4]:get_full_name() == "app.InstanceInfo" then
                return candidate
            end
        end
    end
end

local function spawn_archer(owner)
    assert(same_player(owner) and owner.character:get_IsGround(), "Stand on open ground before spawning the archer.")
    local manager = assert(sdk.get_managed_singleton("app.GenerateManager"), "GenerateManager is unavailable.")
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    assert(scene, "The active scene is unavailable.")
    local enemy_folder = assert(scene:call("findFolder(System.String)", "Enemy"), "The scene has no Enemy folder.")
    local transform = owner.game_object:get_Transform()
    local pos = transform:get_Position()
    local facing = mathx.rotate(Vector3f.new(0, 0, 1), transform:get_Rotation())
    local front = Vector3f.new(facing.x, 0, facing.z)
    local candidate = pos + front * 9
    local spawn = aim.terrain_hit(candidate + Vector3f.new(0, 3, 0), candidate - Vector3f.new(0, 4, 0)) or candidate
    local chara_id = sdk.find_type_definition("app.CharacterID"):get_field(ARCHER):get_data(nil)
    local prefab = assert(archer_prefab(manager, chara_id), "Mercenary archer is missing from the enemy catalog.")
    local create = assert(spawn_method(), "DD2's enemy spawn method is unavailable.")
    prefab:set_Standby(true)

    local info = sdk.create_instance("app.GenerateInfo.GenerateInfoContainer"):add_ref()
    local where = scene:toUniversalPosition(spawn)
    local facing_player = mathx.look_at(spawn, spawn - front)
    local common = info._CommonInfo
    common._Category = 3
    common:setCharaID(chara_id)
    common:setInitialPosition(where)
    common:setContextPosition(where)
    common:setInitialAngle(facing_player)
    common:setContextAngle(facing_player)
    info["<HumanInfo>k__BackingField"]["<Job>k__BackingField"] = 2 -- Archer
    info._CharaInfo._IsWanderMode = false
    info._CharaInfo._IsThinkStop = true
    info._StatusInfo["<ScaleRate>k__BackingField"] = 1

    archer = {
        manager = manager, folder = enemy_folder, owner = owner, prefab = prefab, info = info,
        create = create, instance = sdk.create_instance("app.InstanceInfo"):add_ref(), remaining = 15, shots = 0,
    }
    test_status = "Loading mercenary archer..."
end

local function fire_test_arrow(test)
    local tr = test.object:get_Transform()
    local hand = tr:getJointByName("L_Arm_Hand")
    local source = hand and hand:get_Position() or tr:get_Position() + Vector3f.new(0, 1.35, 0)
    local player_tr = test.owner.game_object:get_Transform()
    local hip = player_tr:getJointByName("Hip")
    local target = hip and hip:get_Position() or player_tr:get_Position() + Vector3f.new(0, 1, 0)
    local delta = target - source
    local distance = delta:length()
    if distance < 2 or distance > 30 then
        test_status = "Stand 2 to 30 m from the test archer."
        return
    end
    local origin = source + delta * (.45 / distance)
    clear_test_arrow(test)
    local result = actor_fx.spawn_shell(test.emitter, TEST_ARROW, {from = {
        pos = origin, rot = mathx.look_at(origin, target),
    }})
    assert(result and result.record, "DD2 did not create a test arrow request.")
    test.arrow = result.record
    test_status = "Test archer firing at the Arisen."
end

local function tick_archer(dt)
    local test = archer
    if not test then return end
    if not same_player(test.owner) then
        remove_archer()
        return
    end
    if not test.character then
        test.remaining = test.remaining - dt
        if test.remaining <= 0 then
            remove_archer()
            test_status = "Archer spawn timed out."
        elseif not test.requested and test.prefab:get_Ready() then
            local controller = sdk.create_instance("app.PrefabController"):add_ref()
            controller._Item = test.prefab
            test.controller = controller
            test.requested = true
            test.create:call(test.manager, controller, test.info, 0, test.instance, nil, nil)
        elseif test.requested then
            local object = test.instance["<Instance>k__BackingField"]
            local character = test.instance["<Chara>k__BackingField"]
            if object and character and character:get_Valid() then
                test.object, test.character = object, character
                object:set_Name(object:get_Name() .. TEST_ARCHER_SUFFIX)
                object:set_FolderSelf(test.folder)
                test.emitter = {
                    game_object = object,
                    valid = function() return object:get_Valid() and not character:get_IsDead() end,
                }
                local appearance = character.CharaEditWarpCtrl
                if appearance then appearance:call("buildPartsFromCh230(System.Byte, System.Byte)", 1, 1) end
                pcall(test.manager.call, test.manager, "app.GenerateManager.prepareSound(app.Character)", character)
                test_status = "Mercenary archer spawned."
                log.info("[Fire Shield] Mercenary test archer spawned.")
            end
        end
    elseif not test.character:get_Valid() or test.character:get_IsDead() then
        remove_archer()
        test_status = "Test archer defeated or removed."
    else
        if not (active(shield) and shield.actor == test.owner) then
            clear_test_arrow(test)
            test.next_shot = nil
            test_status = "Archer waiting for Fire Shield."
            return
        end
        -- The mercenary uses the stock enemy arrow shell. Its AI stays stopped so it does
        -- not depend on acquiring an AI target or fire after the shield goes down.
        test.next_shot = (test.next_shot or .45) - dt
        if test.next_shot <= 0 then
            test.next_shot = 1.5
            fire_test_arrow(test)
        end
    end
end

local function test_error(reason)
    pcall(remove_archer)
    test_status = "Archer test failed: " .. tostring(reason)
    log.error("[Fire Shield] " .. test_status)
end

local function stop_all()
    clear_concept_camera()
    local ok, reason = pcall(remove_archer)
    if not ok then log.error("[Fire Shield] Archer cleanup failed: " .. tostring(reason)) end
    clear_shield()
    clear_retaliation()
    clear_shells()
end

local function tick()
    local dt = runtime.tick(true, "ddon_reborn_fire_shield")
    local command = queued
    queued = nil
    if command == "enable" then
        assert(actor_fx.preload_shell(FIRE_BOMB.shell))
        assert(actor_fx.preload_shell(LAVA.shell))
        assert(actor_fx.preload_shell(TEST_ARROW.shell))
        enabled = true
        report("Ready. Tap Magick Barrier to arm Fire Shield.")
    elseif command == "disable" then
        enabled, release_button = false, nil
        stop_all()
        report("Fire Shield disabled.")
    elseif command == "spawn" then
        remove_archer()
        local ok, reason = pcall(spawn_archer, runtime.player())
        if not ok then test_error(reason) end
    elseif command == "remove" then
        remove_archer()
    end
    if not enabled then return end

    local actor = runtime.player()
    if concept_camera and not same_player(concept_camera.actor) then clear_concept_camera() end
    if command == "concept_camera" then toggle_concept_camera(actor) end
    local current = shield
    if current and not same_player(current.actor) then
        clear_shield()
        current = nil
    end
    if command == "break" and active(current) then break_shield(current) end
    local input = actor and actor.input
    local down = input and input:isButtonOn(WARD_BUTTON) or false
    if not down then release_button = nil end
    if current then
        current.elapsed = current.elapsed + dt
        -- Observe a release before treating a press as an off toggle.
        if not down then current.saw_release = true end
        if current.hit then
            if not current.fade then
                current.fade = 0
                release_button = actor
                local ok, reason = pcall(start_break_dash, current)
                if not ok then log.error("[Fire Shield] Could not start break dash: " .. tostring(reason)) end
                begin_retaliation(current)
            end
            if current.dash and dt > 0 then
                local ok, reason = pcall(advance_break_dash, current, dt)
                if not ok then
                    clear_blink_visual(current.dash)
                    current.dash = nil
                    log.error("[Fire Shield] Break dash interrupted: " .. tostring(reason))
                end
            end
            current.fade = current.fade + dt
            if current.fade >= FADE_TIME then
                clear_shield()
            else
                local collapse = current.blink_visual_started and BLINK_IGNITE or FADE_TIME
                refresh_shield_orb(current, math.max(0, 1 - current.fade / collapse))
            end
        elseif current.saw_release and down and not button_was_down then
            release_button = actor
            clear_shield()
            report("Toggled off. Tap Magick Barrier to arm again.")
        elseif current.armed then
            refresh_shield_orb(current, 1)
        elseif not current.action or current.elapsed > 3 then
            clear_shield()
            report("Magick Barrier ended before its effect could be captured. Try again.")
        end
    end
    button_was_down = down

    if retaliation and not same_player(retaliation.owner) then clear_retaliation() end
    tick_retaliation(dt)
    if shells then
        shells.remaining = shells.remaining - dt
        if shells.remaining <= 0 or not same_player(shells.owner) then clear_shells() end
    end
    local ok, reason = pcall(tick_archer, dt)
    if not ok then test_error(reason) end
end

re.on_application_entry("UpdateBehavior", leave_barrier_stance)

re.on_application_entry("LateUpdateBehavior", function()
    if stale_archers_pending and same_player(runtime.player()) then
        local ok, cleaned = pcall(sweep_stale_archers)
        stale_archers_pending = ok and not cleaned
        if not ok then log.error("[Fire Shield] Previous test archer cleanup failed: " .. tostring(cleaned)) end
    end
    if save_appearance_at and os.clock() >= save_appearance_at then save_appearance() end
    if not (enabled or queued) then return end
    local ok, reason = pcall(tick)
    if not ok then
        stop_all()
        enabled, release_button = false, nil
        status = tostring(reason)
        log.error("[Fire Shield] " .. status)
    end
end)

re.on_frame(draw_shield_sphere)

re.on_draw_ui(function()
    if not imgui.tree_node("DDON Reborn - Fire Shield###" .. SCRIPT_KEY) then return end
    imgui.text(status)
    if imgui.button(enabled and "Disable Fire Shield" or "Enable Fire Shield") then
        queued = enabled and "disable" or "enable"
    end
    if enabled then
        local adjusted, transparency = imgui.slider_int("Shield flame transparency", appearance.transparency, 0, 100, "%d%%")
        if adjusted then
            appearance.transparency = transparency
            save_appearance_at = os.clock() + .5
        end
        local recolored, rgb = imgui.color_edit4("Shield color (RGB)",
            Vector4f.new(appearance.r, appearance.g, appearance.b, 1), 1 << 1) -- NoAlpha
        if recolored then
            appearance.r, appearance.g, appearance.b = rgb.x, rgb.y, rgb.z
            save_appearance_at = os.clock() + .5
        end
        local size_range, depth_range = appearance_ranges.shield_size, appearance_ranges.hollow_depth
        local shield_changed, shield_size = imgui.slider_int("Shield size", appearance.shield_size,
            size_range[1], size_range[2], "%d%%")
        local hollow_changed, hollow_depth = imgui.slider_int("Hollow", appearance.hollow_depth,
            depth_range[1], depth_range[2], "%d%%")
        local sphere_changed, sphere_depth = imgui.slider_int("Sphere depth", appearance.sphere_depth,
            0, 100, "%d%%")
        if sphere_changed then
            appearance.sphere_depth = sphere_depth
            save_appearance_at = os.clock() + .5
        end
        local sphere_recolored, sphere_rgb = imgui.color_edit4("Sphere color (RGB)",
            Vector4f.new(appearance.sphere_r, appearance.sphere_g, appearance.sphere_b, 1), 1 << 1)
        if sphere_recolored then
            appearance.sphere_r, appearance.sphere_g, appearance.sphere_b = sphere_rgb.x, sphere_rgb.y, sphere_rgb.z
            save_appearance_at = os.clock() + .5
        end
        if shield_changed or hollow_changed then
            appearance.shield_size = math.floor(shield_size / size_range[3] + .5) * size_range[3]
            appearance.hollow_depth = math.floor(hollow_depth / depth_range[3] + .5) * depth_range[3]
            save_appearance_at = os.clock() + .5
        end
        local count_changed, count = imgui.slider_int("Orb count", appearance.orb_count, 1, MAX_ORBS, "%d")
        local size_changed, size = imgui.slider_int("Orb size", appearance.orb_size, 5, 100, "%d%%")
        local distance_changed, distance = imgui.slider_float("Blink distance (m)", appearance.dash_distance,
            0, MAX_DASH_DISTANCE, "%.1f m")
        local blink_range = appearance_ranges.blink_orb_size
        local blink_changed, blink_size = imgui.slider_int("Blink orb size", appearance.blink_orb_size,
            blink_range[1], blink_range[2], "%d%%")
        if blink_changed then
            appearance.blink_orb_size = math.floor(blink_size / blink_range[3] + .5) * blink_range[3]
            save_appearance_at = os.clock() + .5
        end
        if count_changed or size_changed or distance_changed then
            appearance.orb_count, appearance.orb_size = count, math.floor((size + 2.5) / 5) * 5
            appearance.dash_distance = distance
            save_appearance_at = os.clock() + .5
        end
        if active(shield) and imgui.button("Break shield") then queued = "break" end
        if imgui.button(concept_camera and "Restore gameplay camera" or "Enable concept camera") then
            queued = "concept_camera"
        end
        imgui.text(test_status)
        if archer and archer.object then imgui.text(("Archer shots requested: %d"):format(archer.shots)) end
        if imgui.button("Spawn test archer") then queued = "spawn" end
        imgui.same_line()
        if imgui.button("Remove test archer") then queued = "remove" end
    end
    imgui.tree_pop()
end)

re.on_script_reset(function()
    rawset(_G, SCRIPT_KEY, nil)
    save_appearance()
    enabled, queued, release_button = false, nil, nil
    stop_all()
end)

log.info("[Fire Shield] Loaded Fire Shield with adjustable blink orb size and concept camera. Open Script Generated UI to enable.")

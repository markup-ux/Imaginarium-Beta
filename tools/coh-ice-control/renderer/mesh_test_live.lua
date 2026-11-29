-- Live implementation of the original Block of Ice mesh test. The loader owns REFramework callbacks.
local function load_file(name)
    local file = assert(io.open("coh-direct-fx/" .. name, "rb"))
    local bytes = file:read("*a")
    file:close()
    return bytes
end

local fx = require("coh_direct_fx")
local game_volume = require("dd2_fx_volume")
local direct_ice = require("coh_direct_ice_root")
local catalog = fx.open_catalog(load_file("fxinfo.bin"), "effects")
local mesh_effects = {
    ice_root = {id = 0x31465843, geometry = "IceRoot", file = "icerootcontinuing"},
    flash_freeze = {id = 0x32465843, geometry = "IceRootFlashFreeze", file = "flashfreezecontinuing"},
    glacier = {id = 0x33465843, geometry = "Fx_Glacier", file = "glacier"},
}
for _, effect in pairs(mesh_effects) do
    effect.timeline = fx.timeline(catalog, "powers/coldcontrol/" .. effect.file .. ".fx")
end
local particle_fx = require("coh_direct_particles")
local other_fx = require("coh_direct_resources")
local emitters, resources = {}, {}
local particle_catalog, behavior_catalog
local previews = {}
local status = "Start with the camera test, then try terrain."
local cast, start_at, camera_test
local alternate = false
local terrain_depth, terrain_lift = true, 0.15
local COH_FEET_TO_METRES = 0.3048

local function now()
    return os.clock()
end

local function draw_packet(origin, camera, ignore_depth, model, particle, camera_world, view, projection)
    view = view or camera:call("get_ViewProjMatrix")
    projection = projection or camera:call("get_ProjectionMatrix")
    local function depth(z)
        return (z * projection[2].z + projection[3].z) /
               (z * projection[2].w + projection[3].w)
    end
    local reversed = ignore_depth and 2 or (depth(-0.5) > depth(-400) and 1 or 0)
    local a, b, c, t = view[0], view[1], view[2], view[3]
    local x, y, z = origin.x, origin.y, origin.z
    local s = particle and particle.size or COH_FEET_TO_METRES
    local tint = particle and particle.tint or {1, 1, 1, 1}
    local x_axis, y_axis = a, b
    local sx, sy, sz = s, s, s
    local z_axis = c
    if particle and particle.scale then
        sx, sy, sz = table.unpack(particle.scale)
        if particle.rotation then
            local V = Vector3f.new
            local mathx = require("DragonCore.game.mathx")
            local function axis(i, j, k)
                local d = mathx.rotate(V(i, j, k), particle.rotation)
                return {x = a.x*d.x+b.x*d.y+c.x*d.z, y = a.y*d.x+b.y*d.y+c.y*d.z,
                        z = a.z*d.x+b.z*d.y+c.z*d.z, w = a.w*d.x+b.w*d.y+c.w*d.z}
            end
            x_axis, y_axis, z_axis = axis(1, 0, 0), axis(0, 1, 0), axis(0, 0, 1)
        elseif particle.flat then
            y_axis = c
            sy = sz
            y = y + 0.03
        end
    elseif particle then
        local c_angle, s_angle = math.cos(particle.angle), math.sin(particle.angle)
        local right, up = camera_world[0], camera_world[1]
        if particle.flat then
            right, up = {x = 1, y = 0, z = 0}, {x = 0, y = 0, z = 1}
            y = y + 0.07
        end
        local rx, ry, rz = right.x, right.y, right.z
        local ux, uy, uz = up.x, up.y, up.z
        local function projected(i, j)
            local vx, vy, vz = i*rx+j*ux, i*ry+j*uy, i*rz+j*uz
            return {x = a.x*vx+b.x*vy+c.x*vz, y = a.y*vx+b.y*vy+c.y*vz,
                    z = a.z*vx+b.z*vy+c.z*vz, w = a.w*vx+b.w*vy+c.w*vz}
        end
        x_axis, y_axis = projected(c_angle, s_angle), projected(-s_angle, c_angle)
    end
    return string.pack("<I4I4" .. string.rep("f", 20), model, reversed,
        x_axis.x*sx, x_axis.y*sx, x_axis.z*sx, x_axis.w*sx,
        y_axis.x*sy, y_axis.y*sy, y_axis.z*sy, y_axis.w*sy,
        z_axis.x*sz, z_axis.y*sz, z_axis.z*sz, z_axis.w*sz,
        a.x*x + b.x*y + c.x*z + t.x, a.y*x + b.y*y + c.y*z + t.y,
        a.z*x + b.z*y + c.z*z + t.z, a.w*x + b.w*y + c.w*z + t.w,
        table.unpack(tint))
end

local function write_frame(bytes)
    local file = assert(io.open(alternate and "coh-direct-fx/frame-b.bin" or "coh-direct-fx/frame-a.bin", "wb"))
    alternate = not alternate
    assert(file:write(bytes))
    file:close()
end

local function new_mesh(request)
    local effect = assert(mesh_effects[request.kind])
    local instance = {origin = request.origin, character = request.character, id = effect.id}
    instance.play = fx.player(effect.timeline, function(event)
        local ok, geometry = pcall(fx.event_assets, event)
        if ok then
            for _, name in ipairs(geometry) do
                if name == effect.geometry then instance.show = true end
            end
        end
    end)
    return instance
end

local function arm(camera, time)
    local aim = require("DragonCore.game.aim")
    local world = camera:get_WorldMatrix()
    local position
    if not camera_test then
        local actor = require("DragonCore.game.runtime").player()
        if not actor or not actor:valid() then error("Load a save before testing terrain.", 0) end
        local player = actor.game_object:get_Transform():get_Position()
        local V = Vector3f.new
        local aim_hit = aim.terrain_hit(world[3], world[3] - world[2] * 18)
        local aimed = aim_hit and V(aim_hit.x, aim_hit.y, aim_hit.z)
        if aimed and (aimed - player):length() <= 12 then
            position = aim.terrain_hit(aimed + V(0, 1, 0), aimed - V(0, 3, 0))
        end
        if not position then
            local dir = V(-world[2].x, 0, -world[2].z)
            local length = dir:length()
            local nearby = length > 0.001 and player + dir * (3.5 / length) or player
            position = aim.terrain_hit(nearby + V(0, 2, 0), nearby - V(0, 4, 0))
            if not position then
                position = nearby
                log.info("[CoH Direct FX] No ground hit. Using player height for the terrain test.")
            end
        end
    end
    cast = {starts = time, camera_test = camera_test,
            meshes = {new_mesh({kind = "ice_root", origin = position})}}
    status = camera_test and "Camera test runs for six seconds." or "Terrain test runs for 20 seconds."
    log.info("[CoH Direct FX] IceRoot mesh test started: " .. (camera_test and "camera, depth bypassed." or "terrain, scene depth."))
end

local function tick()
    local time = now()
    local camera = sdk.get_primary_camera()
    if not camera then return end
    if start_at and time >= start_at then
        start_at = nil
        arm(camera, time)
    end
    if not cast then return end
    local age = time - cast.starts
    if age > ((cast.power or cast.camera_test) and 6 or 20) then
        status = "Mesh test finished."
        cast = nil
        return
    end
    local packets = {}
    for _, mesh in ipairs(cast.meshes) do
        mesh.play(age * 30)
        if mesh.show then
            local origin = mesh.origin
            if cast.camera_test then
                local world = camera:get_WorldMatrix()
                origin = world[3] - world[2] * 4 - world[1] * 0.7
            elseif mesh.character then
                local character = mesh.character
                local hit = character:get_Valid() and character["<Hit>k__BackingField"]
                local tr = hit and character["<Transform>k__BackingField"]
                origin = tr and hit:get_Hp() > 0 and tr:get_Position() or nil
            elseif not cast.power then
                origin = Vector3f.new(origin.x, origin.y + terrain_lift, origin.z)
            end
            if origin then
                packets[#packets + 1] = draw_packet(origin, camera,
                    cast.camera_test or (not cast.power and not terrain_depth), mesh.id)
            end
        end
    end
    return packets
end

local joint_names = {WepL = "L_Arm_Hand", WepR = "R_Arm_Hand", Head = "Head",
    Neck = "Neck", chest = "Spine_2", Hips = "Hip",
    LlegL = "L_Leg_Lower", LlegR = "R_Leg_Lower", ULEGL = "L_Leg_Upper", ULEGR = "R_Leg_Upper",
    FootL = "L_Leg_Ankle", FootR = "R_Leg_Ankle", LArmL = "L_Arm_Lower", LArmR = "R_Arm_Lower",
    UArmL = "L_Arm_Upper", UArmR = "R_Arm_Upper"}

local function anchors_for(subject, age)
    if subject.flight then
        local flight = subject.flight
        local q = math.min(1, math.max(0, age / flight.ticks))
        local a, b = flight.origin, flight.destination
        local point = {x = a.x + (b.x - a.x)*q, y = a.y + (b.y - a.y)*q, z = a.z + (b.z - a.z)*q,
            rotation = flight.rotation}
        return {WepR = point, WepL = point, Origin = point}
    end
    if subject.origin then
        if subject.target_only then
            return {T_Root = subject.origin, Pivot1 = subject.origin, Pivot2 = subject.origin}
        end
        return {Root = subject.origin, Origin = subject.origin, T_Root = subject.origin}
    end
    local tr
    if subject.actor and subject.actor:valid() then
        tr = subject.actor.game_object:get_Transform()
    elseif subject.character and subject.character:get_Valid() then
        if subject.bone_rotation then
            local hit = subject.character["<Hit>k__BackingField"]
            if not hit or hit:get_Hp() <= 0 then return end
        end
        tr = subject.character["<Transform>k__BackingField"]
    end
    if not tr then return end
    local root = tr:get_Position()
    local anchors = {Root = root, Origin = root, T_Root = root}
    for key, name in pairs(joint_names) do
        if not subject.body_only or (key ~= "WepL" and key ~= "WepR") then
            local joint = tr:getJointByName(name)
            if joint then
                local point = joint:get_Position()
                if subject.bone_rotation then
                    local ok, rotation = pcall(function() return joint:get_Rotation() end)
                    anchors[key] = {x = point.x, y = point.y, z = point.z, rotation = ok and rotation or nil}
                else
                    anchors[key] = point
                end
            end
        end
    end
    if subject.hands_only then return {Origin = root, WepL = anchors.WepL, WepR = anchors.WepR} end
    anchors.Prime = root
    if subject.character then
        anchors.chest = anchors.chest or (subject.character.Hip and subject.character.Hip:get_Position()) or
            {x = root.x, y = root.y + 0.8, z = root.z}
        anchors.Hips = anchors.Hips or anchors.chest
        anchors.Neck = anchors.Neck or anchors.chest
    end
    return anchors
end

local function append_particles(camera, packets, time)
    local batches = {}
    local world = camera:get_WorldMatrix()
    local view = camera:call("get_ViewProjMatrix")
    local projection = camera:call("get_ProjectionMatrix")
    local listener = world[3]
    local volume
    local function draw(entry, point, size, opacity)
        if #packets >= 256 then return end
        local shape = {scale = size, flat = entry.flat, rotation = point.rotation, tint = {1, 1, 1, opacity}}
        packets[#packets + 1] = draw_packet(point, camera, false, entry.id, shape, world, view, projection)
    end
    local function play(id, voice, gain, loop)
        if #packets >= 256 or gain <= 0 then return end
        volume = volume or game_volume()
        packets[#packets + 1] = string.pack("<I4I4fff", ((0x30 + id) << 24) | 0x465843, 3,
            voice, gain * volume, loop and 1 or 0) .. string.rep("\0", 68)
    end
    for index = #previews, 1, -1 do
        local preview = previews[index]
        local flight = preview.subject.flight
        local age = flight and (require("DragonCore.game.runtime").game_time() - flight.starts) * 30
            or (time - preview.starts) * 30
        local anchors = age <= preview.duration + 110 and anchors_for(preview.subject, age)
        if anchors then
            preview.resources(age, anchors, listener, draw, play, flight and (flight.arrived or age >= flight.ticks))
            local particles = preview.play(age, anchors, preview.forward)
            if #particles > 0 then batches[#batches + 1] = particles end
        else
            table.remove(previews, index)
        end
    end
    if #batches == 0 then return end
    local item, drew = 1, true
    while drew and #packets < 256 do
        drew = false
        for _, particles in ipairs(batches) do
            local particle = particles[item]
            if particle and #packets < 256 then
                packets[#packets + 1] = draw_packet(particle, camera, false, particle.id, particle, world, view, projection)
                drew = true
            end
        end
        item = item + 1
    end
end

local function handle_request(request, time)
    if request.stop then
        previews = {}
        if cast and cast.power then cast = nil; status = "Original cast mesh stopped." end
    elseif request.stop_channel then
        for index = #previews, 1, -1 do
            if previews[index].subject.channel == request.stop_channel then table.remove(previews, index) end
        end
    elseif request.effect then
        local name, phase = request.effect, request.subject.phase
        local track = phase and (name .. "/" .. phase) or name
        if not emitters[track] then
            particle_catalog = particle_catalog or fx.open_catalog(load_file("particles.bin"), "particles")
            local particle_emitters = particle_fx.compile(fx, catalog, particle_catalog, name, function(message)
                log.info("[CoH Direct FX] " .. message)
            end, phase)
            behavior_catalog = behavior_catalog or fx.open_catalog(load_file("behaviors.bin"), "behaviors")
            resources[track] = other_fx.compile(fx, catalog, behavior_catalog, name, phase)
            emitters[track] = particle_emitters
            log.info(("[CoH Direct FX] %s resolved %d particle emitters and %d geometry/audio records."):format(
                track, #emitters[track], #resources[track]))
        end
        if #previews >= 32 then table.remove(previews, 1) end
        previews[#previews + 1] = {subject = request.subject, starts = time, duration = request.duration,
            forward = request.forward, play = particle_fx.player(emitters[track], request.duration),
            resources = other_fx.player(resources[track], request.duration)}
    elseif request.meshes then
        start_at = nil
        local meshes = {}
        for _, mesh in ipairs(request.meshes) do meshes[#meshes + 1] = new_mesh(mesh) end
        cast = {starts = time, power = true, meshes = meshes}
        status = "Original cast mesh test runs for six seconds."
        log.info(("[CoH Direct FX] Original cast accepted %d mesh requests."):format(#meshes))
    end
end

local function on_frame()
    local requests = direct_ice.take()
    local time = now()
    for _, request in ipairs(requests) do
        local ok, failure = pcall(handle_request, request, time)
        if not ok then log.error("[CoH Direct FX] " .. tostring(failure)) end
    end
    if not start_at and not cast and #previews == 0 then return end
    local success, why = pcall(function()
        local packets = tick() or {}
        local camera = #previews > 0 and sdk.get_primary_camera()
        if camera then append_particles(camera, packets, time) end
        if #packets > 0 then write_frame(table.concat(packets)) end
    end)
    if not success then
        status, cast, start_at, previews = tostring(why), nil, nil, {}
        log.error("[CoH Direct FX] " .. status)
    end
end

local function on_draw_ui()
    if imgui.tree_node("CoH Direct FX - mesh test") then
        imgui.text(status)
        if imgui.button("Test mesh in front of camera (no depth)") then
            start_at, cast, camera_test = now() + 3, nil, true
            status = "Close the overlay. The mesh appears in front of the camera after 3 seconds."
        end
        if imgui.button("Place terrain mesh") then
            start_at, cast, camera_test = now() + 3, nil, false
            status = "Close the overlay and aim at clear ground within 12 m."
        end
        local changed, depth = imgui.checkbox("Use scene depth for terrain mesh", terrain_depth)
        if changed then
            terrain_depth = depth
            log.info("[CoH Direct FX] Terrain scene depth " .. (depth and "on." or "off."))
        end
        local adjusted, lift = imgui.slider_float("Terrain mesh lift (m)", terrain_lift, 0, 1.5)
        if adjusted then terrain_lift = lift end
        if (start_at or cast) and imgui.button("Stop mesh test") then
            start_at, cast = nil, nil
            status = "Mesh test stopped."
        end
        imgui.tree_pop()
    end
end

direct_ice.ready = true
return {on_frame = on_frame, on_draw_ui = on_draw_ui}

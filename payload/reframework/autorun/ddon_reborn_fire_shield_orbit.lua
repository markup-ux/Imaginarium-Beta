-- Fire Shield (Orbit) for DD2. The native Magick Barrier input arms the orbiting Rex flames.
local runtime = require("DragonCore.game.runtime")
local effects = require("DragonCore.game.effectplayer")
local actor_fx = require("DragonCore.game.actor_fx")
local aim = require("DragonCore.game.aim")
local mathx = require("DragonCore.game.mathx")

local CHARGE = "vfx/effects/ddon_reborn/rex_fire_charge.efx"
local MAGIC = "AppSystem/Shell/UserData/HumanShellParamData_JobMagic.user"
local WARD_BUTTON = 1 << 29
local MAGE_JOB = 3
local ORBIT_TIME, ORB_SPEED = 1.15, 16
local MAX_ORBIT_COUNT = 16
local BUILD_BEAT, BUILD_BEATS = .16, 8
local fire_sizes_available = true
local AIR_BLEND_TIME = .24
local TAU = math.pi * 2
local quaternion_w_first = math.abs(Quaternion.new(1, 0, 0, 0).w) > .5
local AIR_PATHS = {0, 1, -1}
local RAIN_RANGE = 35
local RAIN_RISE, RAIN_GATHER, RAIN_BURST = .55, .98, 1.35
local MAGICK_BOLTS = {{
    label = "Magick Bolt", rain_elements = {"magick"},
    -- The native outer shell is roughly 1 x 1 x 2.54. Shorten its forward axis to round it out.
    file = "vfx/effects/character/ch03/ns/13_ch03_ns_001_01.efx",
    scale = .34, depth = .134, refresh = 1.5,
}}
local ICE = {
    label = "Ice", rain_elements = {"ice"},
    file = "vfx/effects/character/ch00/atk/13_ch00_weaponsnow_000_00.efx", scale = .25, refresh = 1.15,
}
local EARTH = {
    label = "Earth", rain_elements = {"earth"},
    file = "vfx/effects/character/ch02/cs005/13_ch02_cs_005_24.efx", scale = .35, refresh = 1.1,
}
local BOULDER = {{
    label = "Boulder", rain_elements = {"earth"},
    file = "Character/ddon_reborn/orbit/boulder.mesh",
    material = "Character/ddon_reborn/orbit/boulder.mdf2",
    scale = 4, even_spacing = true,
}}
local ROCK_PARTICLES = {{
    label = "Rock particles", rain_elements = {"ice", "earth"},
    file = "Character/ddon_reborn/orbit/rock.mesh",
    material = "Character/ddon_reborn/orbit/rock_ice.mdf2",
    scale = .4, even_spacing = true,
}}
local GLACIES = {{
    label = "Glacies", rain_elements = {"ice"},
    file = "AppSystem/IceShards/Models/IceShard.mesh",
    material = "Character/ddon_reborn/orbit/glacies.mdf2",
    scale = .7, even_spacing = true,
    fallback = {file = "Character/ddon_reborn/orbit/glacies.mesh", scale = .09},
}}
local LIGHTNING = {{
    label = "Lightning orb", rain_elements = {"lightning"},
    file = "vfx/effects/character/ch06/cs010/13_ch06_cs_010_31.efx", scale = .32, refresh = 2.5,
}}
local STYLES = {
    {label = "Fire", effects = {{label = "Fire orb", rain_elements = {"fire"}, file = CHARGE, scale = .15, refresh = 2.05, baked_size = true}}},
    {label = "Ice", effects = {ICE}},
    {label = "Earth", effects = {EARTH}},
    {label = "Ice + Earth", effects = {ICE, EARTH}},
    {label = "Leaves", effects = {{
        label = "Leaves", rain_elements = {"leaves"},
        file = "vfx/effects/environment/common/plant/13_env_common_plant_000_00.efx", scale = .25, refresh = 1.5,
    }}},
    {label = "Water droplets", effects = {{
        label = "Water droplets", rain_elements = {"water"},
        file = "vfx/effects/environment/contentsdata/dng_02/13_env_dng002_drop_000_00.efx", scale = .65, refresh = .9,
    }}},
}
local style_names = {}
for index, style in ipairs(STYLES) do style_names[index] = style.label end
local color_profiles = {STYLES[1].effects[1], MAGICK_BOLTS[1], ICE, EARTH, STYLES[5].effects[1],
    STYLES[6].effects[1], BOULDER[1], ROCK_PARTICLES[1], GLACIES[1], LIGHTNING[1]}
local WHITE = {x = 1, y = 1, z = 1, w = 1}
local SETTINGS_FILE = "ddon_reborn_orbit_shield_settings.json"
local limits = {
    selected_style = {1, #STYLES, 1, 1},
    desired_orbs = {0, MAX_ORBIT_COUNT, 7, 1},
    desired_bolts = {0, MAX_ORBIT_COUNT, 8, 1},
    desired_boulders = {0, 8, 0, 1},
    desired_rocks = {0, MAX_ORBIT_COUNT, 0, 1},
    desired_glacies = {0, MAX_ORBIT_COUNT, 0, 1},
    desired_lightning = {0, MAX_ORBIT_COUNT, 0, 1},
    fire_size = {5, 100, 100, 5},
    orb_size = {.35, 2.5, 1},
    bolt_size = {.35, 2.5, 1},
    boulder_size = {.35, 2.5, 1},
    rock_size = {.35, 2.5, 1},
    glacies_size = {.35, 2.5, 1},
    lightning_size = {.35, 2.5, 1},
    rain_radius = {0, 15, 6},
}

local function valid_number(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum
end

local function read_settings()
    local ok, saved = pcall(function()
        local files = fs.glob("ddon_reborn_orbit_shield_settings[.]json")
        if files and #files > 0 then return json.load_file(SETTINGS_FILE) end
    end)
    if ok and type(saved) == "table" and saved.version == 1 then return saved end
end

local function orbit_counts(settings)
    return {settings.desired_orbs, settings.desired_bolts, settings.desired_boulders, settings.desired_rocks,
        settings.desired_glacies, settings.desired_lightning}
end

local function count_total(counts)
    local total = 0
    for _, count in ipairs(counts) do total = total + count end
    return total
end

local function load_settings()
    local saved = read_settings()
    local loaded = saved ~= nil
    saved = saved or {}
    local settings = {version = 1, colors = {}, enabled = saved.enabled == true}
    for key, spec in pairs(limits) do
        local value = saved[key]
        if not valid_number(value, spec[1], spec[2]) then value = spec[3] end
        local step = spec[4]
        settings[key] = step and math.floor(value / step + .5) * step or value
    end
    if count_total(orbit_counts(settings)) == 0 then
        settings.desired_orbs = 1
    end
    local saved_colors = type(saved.colors) == "table" and saved.colors or {}
    for _, profile in ipairs(color_profiles) do
        local colors = {}
        if type(saved_colors[profile.label]) == "table" then
            for key, rgb in pairs(saved_colors[profile.label]) do
                if type(key) == "string" and type(rgb) == "table"
                        and valid_number(rgb.x, 0, 1) and valid_number(rgb.y, 0, 1) and valid_number(rgb.z, 0, 1) then
                    colors[key] = {x = rgb.x, y = rgb.y, z = rgb.z}
                end
            end
        end
        settings.colors[profile.label] = colors
        profile.saved_colors = colors
        profile.color_revision = next(colors) and 1 or 0
    end
    return settings, loaded and "Saved settings loaded." or nil
end

local settings, settings_status = load_settings()

local function write_settings(data)
    local ok, result = pcall(json.dump_file, SETTINGS_FILE, data)
    return ok and result ~= false
end

local function save_settings()
    if write_settings(settings) then
        settings_status = "Orbit Shield settings saved."
        log.info("[Fire Shield (Orbit)] " .. settings_status)
    else
        settings_status = "Could not save Orbit Shield settings."
        log.error("[Fire Shield (Orbit)] " .. settings_status)
    end
end

local function remember_enabled(enabled)
    settings.enabled = enabled
    local saved = read_settings() or {version = 1}
    saved.enabled = enabled
    if not write_settings(saved) then
        settings_status = "Could not remember whether Orbit Shield is enabled."
        log.error("[Fire Shield (Orbit)] " .. settings_status)
    end
end

local IMPACT_DURATION = 4
local FIRE_BOMB = {
    type = "shell", shell = "AppSystem/Shell/UserData/HumanShellParamData_Job08.user",
    shell_id = 91, cast = {mode = "previous"}, element = "Fire",
}
local LAVA = {
    type = "shell", shell = MAGIC, shell_id = 41, cast = {mode = "previous"},
    element = "Fire", lifetime = IMPACT_DURATION, color = {255, 105, 30, 255},
}
local ICE_PATCH = {
    type = "shell", shell = MAGIC, shell_id = 42, cast = {mode = "previous"},
    ground = "ground", cosmetic = true, mute = true, scale = .45, lifetime = IMPACT_DURATION,
}
local RAIN_IMPACTS = {
    ice = {file = "vfx/effects/character/ch06/cs009/13_ch06_cs_009_01.efx", scale = .45, lifetime = IMPACT_DURATION, limit = 3},
    earth = {file = "vfx/effects/character/ch06/cs012/13_ch06_cs_012_05.efx", scale = .8, lifetime = 1.4, limit = 3},
    water = {file = "vfx/effects/common/wmplop/13_waterplop_001_00.efx", scale = .7, lifetime = 1.1, interval = .75, limit = 3},
    leaves = {file = STYLES[5].effects[1].file, scale = .65, lifetime = 1.3, interval = 1, limit = 2},
    magick = {file = "vfx/effects/character/ch03/ns/13_ch03_ns_001_05.efx", scale = .6, lifetime = .65, limit = 2},
    lightning = {
        file = "vfx/effects/character/ch06/cs010/13_ch06_cs_010_33.efx",
        scale = .35, lifetime = 1.1, interval = .9, limit = 2,
    },
}
local EARTH_PATCH = {
    label = "Earth impact",
    file = ROCK_PARTICLES[1].file,
    material = "Character/ddon_reborn/orbit/rock.mdf2",
    scale = 1.4,
}
local MAGICK_RESIDUE = {file = MAGICK_BOLTS[1].file, scale = .15, lifetime = 1, interval = .8}
local ARCHER = "ch230001_02"
local TEST_ARCHER_SUFFIX = "_DDONRebornFireShieldOrbitTest"
local TEST_ARROW = {
    type = "shell", shell = "AppSystem/ch/ch230/UserData/Shell/ch230ShellParamData_Job02_Em.user",
    shell_id = 1, cast = {mode = "previous"},
}
local stale_archers_pending = true
local REQUEST_SHELL = "requestCreateShell(via.GameObject, via.vec3, via.Quaternion, app.ShellRequest.ShellCreateInfo, app.ShellParamData, app.ShellRequest.EventCreateShellSuccess, app.ShellRequest.EventBeforeShellInstantiate)"
local DESTROY = "requestDestroy(app.GenerateInfo.GenerateInfoContainer, System.Boolean, System.Boolean, System.Boolean, System.Boolean)"

local enabled, queued = false, settings.enabled and "restore" or nil
local shield, retaliation, archer, shells
local release_button
local status = "Enable Orbit Shield, then tap Magick Barrier with a staff equipped."
local test_status = "No test archer."
local button_was_down = false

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
local color_type = sdk.find_type_definition("via.Color")
local extern_type = sdk.find_type_definition("via.effect.detail.ExternType")
local external_color_type = 1 -- DD2 via.effect.detail.ExternType.Color
if extern_type then
    for _, field in ipairs(extern_type:get_fields()) do
        if field:get_name():lower() == "color" then
            external_color_type = field:get_data(nil) or external_color_type
            break
        end
    end
end
local node_info_type = sdk.find_type_definition("via.behaviortree.SetNodeInfo")
if not (start and update and finish and process_input and damage and request_shell) then
    log.error("[Fire Shield (Orbit)] Required DD2 methods are unavailable.")
    return
end

local function report(message)
    status = message
    log.info("[Fire Shield (Orbit)] " .. message)
end

local function active(current)
    return current and current.armed and not current.hit
end

local function same_player(actor)
    return actor and runtime.player() == actor and actor:valid() and not actor.character:get_IsDead()
end

local function can_cast_in_air(actor)
    return same_player(actor) and not actor.character:get_IsGround() and actor:weapon_job() == MAGE_JOB
end

local function new_shield(actor, action)
    return {
        actor = actor, action = action, elapsed = 0, style = STYLES[settings.selected_style], groups = {{}, {}, {}, {}, {}, {}},
    }
end

local function leave_barrier_stance()
    local current = shield
    if not current or not current.armed or not current.action or not same_player(current.actor) then return end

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

local function stop_orb(orb)
    if not orb.handle then return end
    if orb.profile.material then
        local object = orb.handle.go
        pcall(object.call, object, "destroy(via.GameObject)", object)
    else
        effects.stop(orb.handle)
    end
    orb.handle, orb.applied_size = nil, nil
end

local function stop_orbs(orbs)
    for _, orb in ipairs(orbs) do stop_orb(orb) end
end

local function clear_shield()
    local current = shield
    shield = nil
    if current and current.groups then
        for _, group in ipairs(current.groups) do stop_orbs(group) end
    end
end

local function clear_retaliation()
    local current = retaliation
    retaliation = nil
    if current then
        stop_orbs(current.orbs)
        if current.core then stop_orb(current.core) end
    end
end

local function clear_shells()
    local current = shells
    shells = nil
    if not current then return end
    pcall(current.owner.destroy_shells, current.owner, current.records)
    for _, pool in ipairs(current.pools) do effects.stop(pool) end
    stop_orbs(current.ground_models)
end

local function air_blend(actor, previous, dt)
    local change = dt / AIR_BLEND_TIME
    if actor.character:get_IsGround() then return math.max(0, previous - change) end
    return math.min(1, previous + change)
end

local function orbit_position(orb, center, time, air)
    local angle = orb.phase + time * orb.rate
    local pitch, yaw, height, radius = orb.pitch, orb.yaw, orb.height, orb.radius
    if air == 0 then
        orb.air_path = nil
    else
        if not orb.air_path and orb.air_band ~= 0 then
            orb.air_path = {
                pitch = math.rad(71 + math.random() * 18),
                offset = (math.random() - .5) * 1.5 + orb.air_band * math.pi / 2,
            }
        end
        local path = orb.air_path
        if path and orb.air_band ~= 0 then
            pitch = pitch + (path.pitch - pitch) * air
            angle = angle + path.offset * air
        end
        radius = radius + (2.05 - radius) * air
        height = height + (1.05 - height) * air
    end
    -- Rotate a circle in its plane, then tilt the plane around X and Y.
    local x, z = radius * math.cos(angle), radius * math.sin(angle)
    local y = -z * math.sin(pitch)
    z = z * math.cos(pitch)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    return center + Vector3f.new(x * cy + z * sy, height + y, z * cy - x * sy)
end

local next_mesh_id = 0
local function mesh_resource(kind, path)
    return assert(sdk.create_resource(kind, path), "Orbit resource unavailable: " .. path):add_ref()
end

local function add_color_channel(profile, key, label, original)
    profile.colors = profile.colors or {}
    profile.channels = profile.channels or {}
    local channel = profile.channels[key]
    if not channel then
        channel = {label = label, key = key, original = original or WHITE, value = profile.saved_colors[key]}
        profile.channels[key] = channel
        profile.colors[#profile.colors + 1] = channel
    end
    return channel
end

for _, profile in ipairs(color_profiles) do
    if not profile.material then add_color_channel(profile, "overall", "Overall tint", WHITE) end
end

local function try_call(object, signature, ...)
    local ok, result = pcall(object.call, object, signature, ...)
    if ok then return result end
end

local function scan_effect_colors(profile, player)
    local bindings = {}
    local function scan(kind, count, params)
        if not params then return end
        for index = 0, count - 1 do
            local param = params[index]
            local param_type = param and kind == "Extern" and try_call(param, "get_Type")
            if param and (kind == "Group" or param_type == external_color_type) then
                local name = try_call(param, "get_Name")
                local label = kind .. ": " .. (name and tostring(name) ~= "" and tostring(name) or (index + 1))
                local key = kind .. index
                local native = try_call(param, "get_Color")
                bindings[key] = param
                add_color_channel(profile, key, label, native and native.rgba)
            end
        end
    end
    scan("Extern", try_call(player, "getExternParametersCount") or 0, try_call(player, "get_ExternParameters"))
    local groups = try_call(player, "get_GroupParameters")
    if groups then
        local count = try_call(player, "getGroupParametersCount") or try_call(groups, "get_Count") or 0
        scan("Group", count, groups)
    end
    return bindings
end

local function scan_material_colors(profile, mesh)
    local bindings = {}
    local count = mesh:get_MaterialNum()
    for material = 0, count - 1 do
        for variable = 0, mesh:getMaterialVariableNum(material) - 1 do
            local name = mesh:getMaterialVariableName(material, variable)
            if name and name:lower():find("color", 1, true) and mesh:getMaterialVariableType(material, variable) == 4 then
                local value = mesh:getMaterialFloat4(material, variable)
                if value then
                    local key = ("material%d:%s"):format(material, name)
                    local label = count == 1 and name or mesh:getMaterialName(material) .. " / " .. name
                    add_color_channel(profile, key, label, value)
                    bindings[key] = {material, variable}
                end
            end
        end
    end
    return bindings
end

local function update_orbit_colors(orb, now)
    local profile, handle = orb.profile, orb.handle
    if handle.wait or (not handle.ep and not handle.mesh) then return end
    -- Resource metadata may arrive one or more frames after the carrier is created.
    if not handle.color_scan or (handle.color_retry and now >= handle.color_scan) then
        local ok, bindings
        if handle.mesh then
            ok, bindings = pcall(scan_material_colors, profile, handle.mesh)
        else
            ok, bindings = pcall(scan_effect_colors, profile, handle.ep)
        end
        handle.color_bindings = ok and bindings or {}
        handle.color_retry = not handle.color_scan
        handle.color_scan = now + .25
        handle.color_revision = nil
    end
    local revision = profile.color_revision or 0
    if handle.color_revision == revision then return end
    handle.color_revision = revision
    if revision == 0 then return end
    for _, channel in ipairs(profile.colors or {}) do
        local value = channel.value
        local binding = handle.color_bindings[channel.key]
        if value and (binding or channel.key == "overall") then
            local rgba = Vector4f.new(value.x, value.y, value.z, channel.original.w or 1)
            if handle.mesh then
                pcall(handle.mesh.setMaterialFloat4, handle.mesh, binding[1], binding[2], rgba)
            elseif color_type then
                local native = ValueType.new(color_type)
                native:call(".ctor(via.vec4)", rgba)
                try_call(binding or handle.ep, "set_Color", native)
            end
        end
    end
end

local function show_mesh(orb, rotation)
    if orb.mesh_failed then return end
    local profile = orb.profile
    local asset = orb.mesh_asset or (profile.use_fallback and profile.fallback or profile)
    orb.mesh_asset = asset
    local ok, reason = pcall(function()
        if not orb.handle then
            asset.mesh_resource = asset.mesh_resource or mesh_resource("via.render.MeshResource", asset.file)
            profile.material_resource = profile.material_resource
                or mesh_resource("via.render.MeshMaterialResource", profile.material)
            local create = assert(method("via.GameObject", "create(System.String, via.Folder)"))
            next_mesh_id = next_mesh_id + 1
            local name = ("DDONRebornOrbitMesh_%d"):format(next_mesh_id)
            local object = assert(create:call(nil, name, 0)):add_ref()
            local handle = {go = object, wait = 4}
            orb.handle = handle
            object:call(".ctor")
            object:set_Name(name)
            object:set_DrawSelf(false)
            handle.tr = object:get_Transform()
            handle.mesh = assert(object:call("createComponent(System.Type)", sdk.typeof("via.render.Mesh")))
            try_call(handle.mesh, "set_StaticMesh", false)
            try_call(handle.mesh, "set_ForceDynamicMesh", true)
            handle.model = asset.mesh_resource:create_holder("via.render.MeshResourceHolder"):add_ref()
            handle.material = profile.material_resource:create_holder("via.render.MeshMaterialResourceHolder"):add_ref()
        end
        local handle = orb.handle
        handle.tr:set_Position(orb.position)
        handle.tr:set_Rotation(rotation)
        if orb.applied_size ~= orb.size then
            local width = asset.scale * orb.size
            handle.tr:set_LocalScale(Vector3f.new(width, width, width))
            orb.applied_size = orb.size
        end
        if handle.wait then
            handle.wait = handle.wait - 1
            if handle.wait > 0 then return end
            assert(try_call(handle.model, "get_ResourcePath"), "mesh resource did not open")
            assert(try_call(handle.material, "get_ResourcePath"), "material resource did not open")
            handle.mesh:call("setMesh", handle.model)
            handle.mesh:call("set_Material", handle.material)
            handle.go:set_DrawSelf(true)
            handle.wait = nil
        end
    end)
    if not ok then
        stop_orb(orb)
        if asset == profile and profile.fallback then
            orb.mesh_asset, orb.applied_size = nil, nil
            if not profile.use_fallback then
                profile.use_fallback = true
                log.info("[Fire Shield (Orbit)] Using stock Frost Spike while the Glacies model is unavailable.")
            end
            return
        end
        orb.mesh_failed = true
        local message = profile.label .. " model unavailable: " .. tostring(reason)
        if profile.mesh_error ~= message then log.error("[Fire Shield (Orbit)] " .. message) end
        profile.mesh_error = message
    end
end

local function new_spin()
    local y, azimuth = math.random() * 2 - 1, math.random() * TAU
    local horizontal = math.sqrt(1 - y * y)
    return {
        x = horizontal * math.cos(azimuth), y = y, z = horizontal * math.sin(azimuth),
        phase = math.random() * TAU, rate = (.8 + math.random() * 2) * (math.random() < .5 and -1 or 1),
    }
end

local function spin_rotation(spin, now)
    local half = ((spin.phase + now * spin.rate) % TAU) * .5
    local sine, w = math.sin(half), math.cos(half)
    local x, y, z = spin.x * sine, spin.y * sine, spin.z * sine
    if quaternion_w_first then return Quaternion.new(w, x, y, z) end
    return Quaternion.new(x, y, z, w)
end

local function show_orb(orb, rotation, now)
    if orb.spin then rotation = spin_rotation(orb.spin, now) end
    if orb.profile.material then
        show_mesh(orb, rotation)
        if orb.handle then update_orbit_colors(orb, now) end
        return
    end
    local profile = orb.profile
    local file = profile.file
    local scale = profile.baked_size and 1 or orb.size
    if profile.baked_size and fire_sizes_available and orb.size < 100 then
        file = ("vfx/effects/ddon_reborn/orbit_fire_%02d.efx"):format(orb.size)
    end

    if not orb.handle or now >= orb.refresh or orb.file ~= file then
        local options = {position = orb.position, rotation = rotation, scale = profile.scale * scale}
        local handle, reason = effects.play(file, options)
        if not handle and file ~= profile.file then
            fire_sizes_available = false
            report("Restart DD2 to load the fire orb size pack.")
            file = profile.file
            handle, reason = effects.play(file, options)
        end
        assert(handle, reason)
        orb.refresh = now + profile.refresh * (orb.handle and 1 or orb.first_refresh)
        stop_orb(orb)
        orb.handle, orb.file = handle, file
        orb.applied_size = nil
    else
        orb.handle.tr:set_Position(orb.position)
        if orb.spin then orb.handle.tr:set_Rotation(rotation) end
    end
    if orb.applied_size ~= scale then
        local width = profile.scale * scale
        local depth = (profile.depth or profile.scale) * scale
        orb.handle.tr:set_LocalScale(Vector3f.new(width, width, depth))
        orb.applied_size = scale
    end
    update_orbit_colors(orb, now)
end

local function show_group(group, count, slots, profiles, center, rotation, elapsed, air, size, direction, radius)
    for index = #group, count + 1, -1 do
        stop_orb(group[index])
        group[index] = nil
    end
    local profile = profiles[1]
    for index = 1, count do
        local orb = group[index]
        if not orb then
            local pitch, yaw = (math.random() - .5) * 1.15, (math.random() - .5) * 2 * math.pi
            orb = {
                phase_offset = math.random() * .3, rate = (2.4 + math.random() * .75) * direction,
                radius = radius + math.random() * .35, height = .8 + math.random() * .85,
                pitch = pitch, yaw = yaw, spin = new_spin(),
                first_refresh = 1 - ((index - 1) % 7) * .055,
                profile = profiles[(index - 1) % #profiles + 1],
            }
            group[index] = orb
        end
        orb.phase = (index - 1) * 2 * math.pi / slots + orb.phase_offset
        local band = slots == 1 and 1 or AIR_PATHS[(index - 1) % #AIR_PATHS + 1]
        orb.air_band = band * direction
        if profile.even_spacing then
            -- Compensate for each tilted plane's yaw so the starting slots are spread around the Arisen.
            orb.phase = (index - 1) * 2 * math.pi / slots + orb.yaw
            orb.rate = 2.65 * direction
        end
        orb.size = size
        orb.position = orbit_position(orb, center, elapsed, air)
        show_orb(orb, rotation, elapsed)
    end
end

local function visible_counts(slots, elapsed)
    local beat = math.floor(elapsed / BUILD_BEAT) + 1
    if beat >= BUILD_BEATS then return slots end
    local total = count_total(slots)
    local budget = beat * math.ceil(total / BUILD_BEATS)
    if budget >= total then return slots end

    local visible = {0, 0, 0, 0, 0, 0}
    for index = 1, math.max(table.unpack(slots)) do
        for group, count in ipairs(slots) do
            if index <= count then
                visible[group] = index
                budget = budget - 1
                if budget == 0 then return visible end
            end
        end
    end
    return visible
end

local function show_shield(current, dt)
    if current.native then
        current.native:killAll()
        current.native = nil
    end
    local transform = current.actor.game_object:get_Transform()
    local center, rotation = transform:get_Position(), transform:get_Rotation()
    current.orbit_started = current.orbit_started or current.elapsed
    local elapsed = current.elapsed - current.orbit_started
    current.air = air_blend(current.actor, current.air or 0, dt)
    local size = current.style == STYLES[1] and settings.fire_size or settings.orb_size
    local groups, air = current.groups, current.air
    local slots = orbit_counts(settings)
    local visible = visible_counts(slots, elapsed)
    show_group(groups[1], visible[1], slots[1], current.style.effects, center, rotation, elapsed, air, size, 1, 1.0)
    show_group(groups[2], visible[2], slots[2], MAGICK_BOLTS, center, rotation, elapsed, air, settings.bolt_size, -1, 1.35)
    show_group(groups[3], visible[3], slots[3], BOULDER, center, rotation, elapsed, air, settings.boulder_size, 1, 1.7)
    show_group(groups[4], visible[4], slots[4], ROCK_PARTICLES, center, rotation, elapsed, air, settings.rock_size, 1, 2.0)
    show_group(groups[5], visible[5], slots[5], GLACIES, center, rotation, elapsed, air, settings.glacies_size, -1, 1.9)
    show_group(groups[6], visible[6], slots[6], LIGHTNING, center, rotation, elapsed, air, settings.lightning_size, 1, 1.5)
end

local function take_projectiles(current)
    if not current.orbit_started then show_shield(current, 0) end
    local projectiles = {}
    local count = 0
    for _, group in ipairs(current.groups) do count = math.max(count, #group) end
    for index = 1, count do
        for _, group in ipairs(current.groups) do
            local orb = group[index]
            if orb and not orb.mesh_failed then projectiles[#projectiles + 1] = orb end
        end
    end
    current.groups = nil
    return projectiles
end

local function begin_retaliation(current)
    clear_retaliation()
    local projectiles = take_projectiles(current)
    if #projectiles == 0 then report("No orbit models are available to launch.") return end
    local spacing = math.min(.08, .65 / #projectiles)
    for index, orb in ipairs(projectiles) do orb.launch = ORBIT_TIME + (index - 1) * spacing end
    retaliation = {
        owner = current.actor, target = current.target, test_ground = current.test_ground,
        orbs = projectiles, elapsed = 0, orbit_age = current.elapsed - current.orbit_started, air = current.air,
    }
    report(current.test_ground and "Test break. Shield projectiles launching." or "Hit detected. Shield projectiles launching.")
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

local function ground_ahead(transform, distance, depth)
    local forward = mathx.rotate(Vector3f.new(0, 0, 1), transform:get_Rotation())
    local ahead = transform:get_Position() + Vector3f.new(forward.x * distance, 0, forward.z * distance)
    return aim.terrain_hit(ahead + Vector3f.new(0, 3, 0), ahead - Vector3f.new(0, depth or 4, 0)) or ahead
end

local function break_shield(current)
    current.test_ground = ground_ahead(current.actor.game_object:get_Transform(), 6)
    current.target = archer and archer.owner == current.actor and archer.object or nil
    current.hit = true
end

local function impact_state(owner)
    if not shells then
        shells = {owner = owner, records = {}, pools = {}, patches = {}, ground_models = {}, remaining = 7}
    end
    shells.remaining = 7
    return shells
end

local function spawn_impact(owner, node, position)
    local result = owner:spawn_shell(node, {from = {
        pos = position, rot = owner.game_object:get_Transform():get_Rotation(),
    }})
    if not result or not result.record then error(owner.errors.spawn_shell or "Impact shell failed") end
    local state = impact_state(owner)
    state.records[#state.records + 1] = result.record
end

local function impact(volley, target, feet)
    if volley.bomb then return end
    volley.bomb = true
    spawn_impact(volley.owner, FIRE_BOMB, target)
    local ground = aim.terrain_hit(feet + Vector3f.new(0, .6, 0), feet - Vector3f.new(0, 3, 0)) or feet
    spawn_impact(volley.owner, LAVA, ground)
    local pool, reason = effects.play(CHARGE, {
        position = ground + Vector3f.new(0, .05, 0), lifetime = IMPACT_DURATION,
    })
    if pool then
        shells.pools[#shells.pools + 1] = pool
        pool.tr:set_LocalScale(Vector3f.new(1.25, .06, 1.25))
    else
        log.error("[Fire Shield (Orbit)] Molten pool visual: " .. tostring(reason))
    end
    report("First projectile landed. Fire bomb and ground fire triggered.")
end

local function play_rain_patch(owner, definition, ground, time_left)
    local ok, handle, reason = pcall(effects.play, definition.file, {
        position = ground + Vector3f.new(0, .06, 0), scale = definition.scale,
        lifetime = math.min(definition.lifetime, time_left or IMPACT_DURATION),
    })
    if not ok or not handle then
        log.error("[Fire Shield (Orbit)] Rain effect unavailable: " .. tostring(ok and reason or handle))
        return
    end
    local pools = impact_state(owner).pools
    pools[#pools + 1] = handle
    return handle
end

local function start_ground_loop(owner, definition, ground)
    if play_rain_patch(owner, definition, ground, IMPACT_DURATION) then
        local patches = shells.patches
        patches[#patches + 1] = {definition = definition, ground = ground, elapsed = 0, next_pulse = definition.interval}
    end
end

local function leave_earth_debris(owner, ground)
    local rotation = owner.game_object:get_Transform():get_Rotation()
    local model = {profile = EARTH_PATCH, position = ground + Vector3f.new(0, .04, 0), size = 1}
    show_mesh(model, rotation)
    if model.handle then
        local models = impact_state(owner).ground_models
        model.rotation, model.time_left = rotation, IMPACT_DURATION
        models[#models + 1] = model
    end
end

local function rain_impact(volley, orb)
    volley.landed = true
    for _, element in ipairs(orb.profile.rain_elements) do
        if element == "fire" then
            impact(volley, orb.landing, orb.ground)
        else
            local definition = RAIN_IMPACTS[element]
            local spots = volley.impact_spots[element]
            if not spots then
                spots = {}
                volley.impact_spots[element] = spots
            end
            local distinct = #spots < definition.limit
            for _, spot in ipairs(spots) do
                if (spot - orb.ground):length() < 1.25 then distinct = false break end
            end
            if distinct then
                spots[#spots + 1] = orb.ground
                if element == "ice" then
                    local ok = pcall(spawn_impact, volley.owner, ICE_PATCH, orb.ground)
                    if not ok then play_rain_patch(volley.owner, definition, orb.ground) end
                elseif definition.interval then
                    start_ground_loop(volley.owner, definition, orb.ground)
                else
                    play_rain_patch(volley.owner, definition, orb.ground)
                    if element == "earth" then
                        leave_earth_debris(volley.owner, orb.ground)
                    elseif element == "magick" then
                        start_ground_loop(volley.owner, MAGICK_RESIDUE, orb.ground)
                    end
                end
            end
        end
    end
end

local function update_ground_patches(state, dt)
    for index = #state.patches, 1, -1 do
        local patch = state.patches[index]
        patch.elapsed = patch.elapsed + dt
        local time_left = IMPACT_DURATION - patch.elapsed
        if time_left <= 0 then
            table.remove(state.patches, index)
        elseif patch.elapsed >= patch.next_pulse then
            patch.next_pulse = patch.next_pulse + patch.definition.interval
            if not play_rain_patch(state.owner, patch.definition, patch.ground, time_left) then
                table.remove(state.patches, index)
            end
        end
    end
    for index = #state.ground_models, 1, -1 do
        local model = state.ground_models[index]
        model.time_left = model.time_left - dt
        if model.time_left > 0 and model.handle.wait then show_mesh(model, model.rotation) end
        if model.time_left <= 0 or not model.handle then
            stop_orb(model)
            table.remove(state.ground_models, index)
        end
    end
end

local function rain_target(actor)
    local transform = actor.game_object:get_Transform()
    local origin = transform:get_Position()
    local ok, focus = pcall(aim.point, actor.game_object)
    if not ok then focus = nil end
    local manager = sdk.get_managed_singleton("app.EnemyManager")
    local enemies = manager and manager._EnemyList
    local closest, aimed
    local closest_distance, aimed_distance = RAIN_RANGE, 3.25
    for index = 0, (enemies and enemies._size or 0) - 1 do
        local entry = enemies._items[index]
        local character = entry and entry._Chara
        local object = character and character:get_Valid() and character:get_GameObject()
        local position = object and target_positions(object)
        if position and object ~= actor.game_object then
            local distance = (position - origin):length()
            if distance <= RAIN_RANGE then
                if distance < closest_distance then closest, closest_distance = object, distance end
                local aim_distance = focus and (position - focus):length()
                if aim_distance and aim_distance < aimed_distance then aimed, aimed_distance = object, aim_distance end
            end
        end
    end
    if aimed then return aimed end
    local dummy = archer and archer.owner == actor and archer.object
    local dummy_pos = dummy and target_positions(dummy)
    if dummy_pos and (dummy_pos - origin):length() <= RAIN_RANGE then return dummy end
    if closest then return closest end
    if focus then
        local delta = focus - origin
        local distance = delta:length()
        if distance >= 4 then
            local point = origin + delta * math.min(1, RAIN_RANGE / distance)
            local ground = aim.terrain_hit(point + Vector3f.new(0, 2, 0), point - Vector3f.new(0, 12, 0))
            if ground then return nil, ground end
        end
    end
    return nil, ground_ahead(transform, 12, 80)
end

local function rain_crown(target)
    local above = target + Vector3f.new(0, 7.5, 0)
    local ceiling = aim.terrain_hit(target + Vector3f.new(0, .15, 0), above)
    if not ceiling then return above end
    return target + Vector3f.new(0, math.max(.25, ceiling.y - target.y - .45), 0)
end

local function begin_rain(current)
    local enemy, ground = rain_target(current.actor)
    local target, feet = target_positions(enemy)
    if not target then
        feet = ground or ground_ahead(current.actor.game_object:get_Transform(), 12)
        target = feet + Vector3f.new(0, .15, 0)
    end
    local crown = rain_crown(target)
    local clearance = crown.y - target.y

    clear_retaliation()
    local projectiles = take_projectiles(current)
    if #projectiles == 0 then
        clear_shield()
        report("No orbit models are available to launch.")
        return
    end

    for i, orb in ipairs(projectiles) do
        local angle = (i - 1) * 2 * math.pi / #projectiles
        orb.rise_from = orb.position
        orb.rise_offset = Vector3f.new(math.cos(angle) * 1.6, ((i - 1) % 3) * math.min(.23, clearance * .06), math.sin(angle) * 1.6)
    end
    retaliation = {
        owner = current.actor, target = enemy, orbs = projectiles, elapsed = 0, rain = true,
        aim = target, feet = feet, crown = crown, arc = math.min(2.1, clearance * .3),
        orbit_age = current.elapsed - current.orbit_started, radius = settings.rain_radius, impact_spots = {},
    }
    clear_shield()
    report(enemy and "Orbit Rain launched at an enemy." or "Orbit Rain launched at the ground.")
end

local function burst_rain(volley)
    local direction = math.random() * 2 * math.pi
    local scattered = #volley.orbs - 1
    for index, orb in ipairs(volley.orbs) do
        orb.landing, orb.ground = volley.aim, volley.feet
        orb.fall_at, orb.fall_time = RAIN_BURST, .65
        orb.position = volley.crown
        if index > 1 and volley.radius > 0 then
            -- Jitter one point per angular sector and sample radius uniformly by area.
            local angle = direction + (index - 2 + math.random()) * 2 * math.pi / scattered
            local distance = volley.radius * math.sqrt(math.random())
            local point = volley.feet + Vector3f.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)
            local hit = aim.terrain_hit(point + Vector3f.new(0, 3, 0), point - Vector3f.new(0, 10, 0))
            orb.ground = hit and Vector3f.new(point.x, hit.y, point.z) or point
            orb.landing = orb.ground + Vector3f.new(0, .12, 0)
            orb.fall_at = RAIN_BURST + math.random() * .12
            orb.fall_time = .70 + math.random() * .22
        end
    end
end

local function tick_rain(volley, dt)
    local time = volley.elapsed
    local rotation = volley.owner.game_object:get_Transform():get_Rotation()
    if time < RAIN_BURST then
        local target, feet = target_positions(volley.target)
        if target then
            volley.aim, volley.feet = target, feet
            volley.crown = rain_crown(target)
            volley.arc = math.min(2.1, (volley.crown.y - target.y) * .3)
        end
    end
    local crown = volley.crown
    if time >= RAIN_GATHER and time < RAIN_BURST then
        if not volley.core then
            for _, orb in ipairs(volley.orbs) do
                if orb.profile.material and orb.handle and not orb.handle.wait then
                    orb.handle.go:set_DrawSelf(false)
                    orb.hidden = true
                else
                    stop_orb(orb)
                end
            end
            volley.core = {profile = MAGICK_BOLTS[1], first_refresh = 1}
        end
        local charge = (time - RAIN_GATHER) / (RAIN_BURST - RAIN_GATHER)
        volley.core.position, volley.core.size = crown, 3.0 + 1.8 * charge
        show_orb(volley.core, rotation, time)
        return
    end
    if time >= RAIN_BURST and not volley.burst then
        if volley.core then stop_orb(volley.core) end
        volley.burst = true
        burst_rain(volley)
    end

    local flying = false
    for _, orb in ipairs(volley.orbs) do
        if not orb.done then
            if time < RAIN_RISE then
                local t = time / RAIN_RISE
                local staging = crown + orb.rise_offset
                orb.position = orb.rise_from + (staging - orb.rise_from) * t
                    + Vector3f.new(0, volley.arc * math.sin(math.pi * t), 0)
            elseif time < RAIN_GATHER then
                local t = (time - RAIN_RISE) / (RAIN_GATHER - RAIN_RISE)
                orb.position = crown + orb.rise_offset * (1 - t * t * (3 - 2 * t))
            elseif time >= orb.fall_at then
                local t = math.min(1, (time - orb.fall_at) / orb.fall_time)
                local delta = orb.landing - crown
                local spread = t * (2 - t)
                local next_position = crown + Vector3f.new(delta.x * spread, delta.y * t * t, delta.z * spread)
                local from = orb.handle and orb.position or crown
                local moving = (next_position - from):length() > .001
                local wall = dt > 0 and moving and aim.terrain_hit(from, next_position)
                orb.position = wall or next_position
                if wall or t >= 1 then
                    orb.done = true
                    stop_orb(orb)
                    if not wall or (wall - orb.landing):length() <= .4 then
                        rain_impact(volley, orb)
                    end
                end
            end
            if not orb.done then
                flying = true
                if time < RAIN_GATHER or time >= orb.fall_at then
                    if orb.hidden then
                        orb.handle.go:set_DrawSelf(true)
                        orb.hidden = nil
                    end
                    show_orb(orb, rotation, volley.orbit_age + time)
                end
            end
        end
    end
    if not flying then
        if not volley.landed then
            report("Terrain blocked Orbit Rain.")
        elseif not volley.bomb then
            report("Orbit Rain landed.")
        end
        clear_retaliation()
    end
end

local function tick_retaliation(dt)
    local volley = retaliation
    if not volley then return end
    volley.elapsed = volley.elapsed + dt
    if volley.rain then tick_rain(volley, dt) return end
    local target, feet = target_positions(volley.target)
    if not target and volley.test_ground then
        feet = volley.test_ground
        target = feet + Vector3f.new(0, 1, 0)
    end
    if volley.elapsed > ORBIT_TIME + 3 or (volley.elapsed >= ORBIT_TIME and not target) then
        if not volley.bomb then report("Shield projectiles dispersed without a reachable attacker.") end
        clear_retaliation()
        return
    end
    local transform = volley.owner.game_object:get_Transform()
    local center, rotation = transform:get_Position(), transform:get_Rotation()
    local orbit_age = volley.orbit_age + volley.elapsed
    volley.air = air_blend(volley.owner, volley.air, dt)
    local flying = false
    for _, orb in ipairs(volley.orbs) do
        if not orb.done then
            if volley.elapsed < orb.launch then
                orb.position = orbit_position(orb, center, orbit_age, volley.air)
            elseif target then
                local delta = target - orb.position
                local distance = delta:length()
                local step = math.min(distance, ORB_SPEED * dt)
                local next_position = distance > 0 and orb.position + delta * (step / distance) or target
                local wall = step > 0 and aim.terrain_hit(orb.position, next_position)
                if wall or distance <= step + .20 then
                    orb.done = true
                    stop_orb(orb)
                    if not wall then impact(volley, target, feet) end
                else
                    orb.position = next_position
                end
            end
            if not orb.done then
                flying = true
                show_orb(orb, rotation, orbit_age)
            end
        end
    end
    if not flying then
        if not volley.bomb then report("The terrain stopped the shield projectiles.") end
        clear_retaliation()
    end
end

-- Native hooks only capture the effect/hit or gate this test actor's outgoing shells.
sdk.hook(process_input, function(args)
    if not enabled then return end
    local processor = sdk.to_managed_object(args[2])
    if not processor then return end
    local actor = (shield and shield.actor) or (retaliation and retaliation.owner) or release_button
    if not actor then
        local player = runtime.player()
        if player and processor:get_Chara() == player.character and player.input
                and player.input:isButtonOn(WARD_BUTTON) and can_cast_in_air(player) then
            actor = player
        end
    end
    if actor and processor:get_Chara() == actor.character then
        thread.get_hook_storage().fire_shield_orbit_input = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end, function(retval)
    if thread.get_hook_storage().fire_shield_orbit_input then return sdk.to_ptr(0) end
    return retval
end)

sdk.hook(start, function(args)
    if enabled and not (shield or retaliation or release_button) then
        thread.get_hook_storage().fire_shield_orbit_action = sdk.to_managed_object(args[2])
    end
end, function(retval)
    local action = thread.get_hook_storage().fire_shield_orbit_action
    if action then
        local actor = runtime.player()
        if same_player(actor) and action:get_field("Chara") == actor.character then
            shield = new_shield(actor, action)
        end
    end
    return retval
end)

sdk.hook(update, function(args)
    local current = shield
    if current and not current.armed and current.action == sdk.to_managed_object(args[2]) then
        thread.get_hook_storage().fire_shield_orbit_capture = current
    end
end, function(retval)
    local current = thread.get_hook_storage().fire_shield_orbit_capture
    if current and current == shield and current.actor.character:get_IsGuard() then
        local effect = current.action:get_field("Effect")
        if effect then
            current.native = effect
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
            thread.get_hook_storage().fire_shield_orbit_stance = {
                actor = current.actor, track = current.action:get_AllowTrack(),
            }
        end
        current.action, current.native = nil, nil
    end
end, function(retval)
    local stance = thread.get_hook_storage().fire_shield_orbit_stance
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
        thread.get_hook_storage().fire_shield_orbit_blocked = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end, function(retval)
    if thread.get_hook_storage().fire_shield_orbit_blocked then return sdk.to_ptr(0) end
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
        if not ok then log.error("[Fire Shield (Orbit)] Could not cancel the test archer's generation: " .. tostring(reason)) end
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
                log.info("[Fire Shield (Orbit)] Mercenary test archer spawned.")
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
    log.error("[Fire Shield (Orbit)] " .. test_status)
end

local function stop_all()
    local ok, reason = pcall(remove_archer)
    if not ok then log.error("[Fire Shield (Orbit)] Archer cleanup failed: " .. tostring(reason)) end
    clear_shield()
    clear_retaliation()
    clear_shells()
end

local function tick()
    local dt = runtime.tick(true, "ddon_reborn_fire_shield_orbit")
    local command = queued
    queued = nil
    if command == "enable" or command == "restore" then
        assert(actor_fx.preload_shell(FIRE_BOMB.shell))
        assert(actor_fx.preload_shell(LAVA.shell))
        assert(actor_fx.preload_shell(TEST_ARROW.shell))
        enabled = true
        if command == "enable" then remember_enabled(true) end
        report("Ready. Tap Magick Barrier on the ground or in the air.")
    elseif command == "disable" then
        enabled, release_button = false, nil
        remember_enabled(false)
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
    local current = shield
    if current and not same_player(current.actor) then
        clear_shield()
        current = nil
    end
    if command == "break" and active(current) then break_shield(current) end
    local input = actor and actor.input
    local down = input and input:isButtonOn(WARD_BUTTON) or false
    if not down then release_button = nil end
    -- DD2 does not start the barrier action in the air. Arm directly from a fresh press
    -- so the Arisen stays in the current jump or Levitate action.
    if not (current or retaliation or release_button) and command ~= "enable" and command ~= "restore" and dt > 0
            and down and not button_was_down and can_cast_in_air(actor) then
        current = new_shield(actor)
        current.armed, current.air = true, 1
        shield = current
        report("Armed in the air. Waiting for the first hit.")
    end
    if current then
        current.elapsed = current.elapsed + dt
        -- Observe a release before treating a press as an off toggle.
        if not down then current.saw_release = true end
        if command == "rain" and active(current) then
            release_button = actor
            begin_rain(current)
        elseif current.hit then
            release_button = actor
            begin_retaliation(current)
            clear_shield()
        elseif current.saw_release and down and not button_was_down then
            release_button = actor
            clear_shield()
            report("Toggled off. Tap Magick Barrier to arm again.")
        elseif current.armed then
            show_shield(current, dt)
        elseif not current.action or current.elapsed > 3 then
            clear_shield()
            report("Magick Barrier ended before its effect could be captured. Try again.")
        end
    end
    button_was_down = down

    if retaliation and not same_player(retaliation.owner) then clear_retaliation() end
    if shells then
        shells.remaining = shells.remaining - dt
        if shells.remaining <= 0 or not same_player(shells.owner) then
            clear_shells()
        else
            update_ground_patches(shells, dt)
        end
    end
    tick_retaliation(dt)
    local ok, reason = pcall(tick_archer, dt)
    if not ok then test_error(reason) end
end

re.on_application_entry("UpdateBehavior", leave_barrier_stance)

re.on_application_entry("LateUpdateBehavior", function()
    if stale_archers_pending and same_player(runtime.player()) then
        local ok, cleaned = pcall(sweep_stale_archers)
        stale_archers_pending = ok and not cleaned
        if not ok then log.error("[Fire Shield (Orbit)] Previous test archer cleanup failed: " .. tostring(cleaned)) end
    end
    if not (enabled or queued) then return end
    local ok, reason = pcall(tick)
    if not ok then
        stop_all()
        enabled, release_button = false, nil
        status = tostring(reason)
        log.error("[Fire Shield (Orbit)] " .. status)
    end
end)

local function count_slider(label, count, maximum)
    local changed, value = imgui.slider_int(label, count, 0, maximum, "%d")
    if not changed then return count end
    local total = count_total(orbit_counts(settings))
    return math.max(value, count == total and 1 or 0)
end

local function draw_orbit_colors()
    if not imgui.tree_node("Orbit colors") then return end
    for _, profile in ipairs(color_profiles) do
        if imgui.tree_node(profile.label) then
            for _, channel in ipairs(profile.colors or {}) do
                local value = channel.value or channel.original
                local changed, rgb = imgui.color_edit4(channel.label .. "##" .. channel.key,
                    Vector4f.new(value.x, value.y, value.z, 1), 2)
                if changed then
                    channel.value = {x = rgb.x, y = rgb.y, z = rgb.z}
                    profile.saved_colors[channel.key] = channel.value
                    profile.color_revision = profile.color_revision + 1
                end
            end
            if not profile.colors then imgui.text("Set the count above and arm the shield to load the material colors.") end
            imgui.tree_pop()
        end
    end
    imgui.tree_pop()
end

local function show_model_count(group_index, profile, desired)
    if not shield or not shield.armed or desired == 0 then return end
    local ready = 0
    for _, orb in ipairs(shield.groups[group_index]) do
        if orb.handle and not orb.handle.wait then ready = ready + 1 end
    end
    imgui.text(("%s models bound %d / %d"):format(profile.label, ready, desired))
    if ready < desired and profile.mesh_error then imgui.text(profile.mesh_error) end
end

re.on_draw_ui(function()
    if not imgui.tree_node("DDON Reborn - Fire Shield (Orbit)") then return end
    imgui.text(status)
    if imgui.button(enabled and "Disable Orbit Shield" or "Enable Orbit Shield") then
        queued = enabled and "disable" or "enable"
    end
    if enabled then
        if shield or retaliation then
            imgui.text("Orbit style: " .. STYLES[settings.selected_style].label)
        else
            local changed, next_style = imgui.combo("Orbit style", settings.selected_style, style_names)
            if changed then settings.selected_style = next_style end
        end
        local orb_label = settings.selected_style == 1 and "Fire orbs" or "Orbit style particles"
        settings.desired_orbs = count_slider(orb_label, settings.desired_orbs, MAX_ORBIT_COUNT)
        settings.desired_bolts = count_slider("Magick Bolt projectiles", settings.desired_bolts, MAX_ORBIT_COUNT)
        if settings.selected_style == 1 then
            local changed, value = imgui.slider_int("Fire orb size", settings.fire_size, 5, 100, "%d%%")
            if changed then settings.fire_size = math.floor((value + 2.5) / 5) * 5 end
        else
            local _, value = imgui.slider_float("Orbit style particle size", settings.orb_size, .35, 2.5, "%.2fx")
            settings.orb_size = value
        end
        local _, next_bolt_size = imgui.slider_float("Magick Bolt size", settings.bolt_size, .35, 2.5, "%.2fx")
        settings.bolt_size = next_bolt_size
        if imgui.tree_node("Geomancer Boulder") then
            settings.desired_boulders = count_slider("Boulder count", settings.desired_boulders, 8)
            local _, next_boulder_size = imgui.slider_float("Boulder size", settings.boulder_size, .35, 2.5, "%.2fx")
            settings.boulder_size = next_boulder_size
            settings.desired_rocks = count_slider("Rock particle count", settings.desired_rocks, MAX_ORBIT_COUNT)
            local _, next_rock_size = imgui.slider_float("Rock particle size", settings.rock_size, .35, 2.5, "%.2fx")
            settings.rock_size = next_rock_size
            show_model_count(3, BOULDER[1], settings.desired_boulders)
            show_model_count(4, ROCK_PARTICLES[1], settings.desired_rocks)
            imgui.tree_pop()
        end
        if imgui.tree_node("Sorcerer Spell Suite") then
            settings.desired_glacies = count_slider("Glacies count", settings.desired_glacies, MAX_ORBIT_COUNT)
            local _, glacies_size = imgui.slider_float("Glacies size", settings.glacies_size, .35, 2.5, "%.2fx")
            settings.glacies_size = glacies_size
            show_model_count(5, GLACIES[1], settings.desired_glacies)
            if GLACIES[1].use_fallback then imgui.text("Glacies is using the stock Frost Spike.") end
            settings.desired_lightning = count_slider("Lightning orb count", settings.desired_lightning, MAX_ORBIT_COUNT)
            local _, lightning_size = imgui.slider_float("Lightning orb size", settings.lightning_size, .35, 2.5, "%.2fx")
            settings.lightning_size = lightning_size
            imgui.tree_pop()
        end
        draw_orbit_colors()
        local _, radius = imgui.slider_float("Rain radius (m)", settings.rain_radius, 0, 15, "%.1f m")
        settings.rain_radius = radius
        if active(shield) then
            if imgui.button("Break shield") then queued = "break" end
            imgui.same_line()
            if imgui.button("Rain on target") then queued = "rain" end
        end
        imgui.text(test_status)
        if archer and archer.object then imgui.text(("Archer shots requested: %d"):format(archer.shots)) end
        if imgui.button("Spawn test archer") then queued = "spawn" end
        imgui.same_line()
        if imgui.button("Remove test archer") then queued = "remove" end
    end
    if imgui.button("Save settings") then save_settings() end
    if settings_status then imgui.text(settings_status) end
    imgui.tree_pop()
end)

re.on_script_reset(function()
    enabled, queued, release_button = false, nil, nil
    stop_all()
end)

log.info("[Fire Shield (Orbit)] Loaded Orbit Shield with Glacies and lightning orb layers.")

local casts = {
    ["chilblain"] = {label = "Chilblain", resource = "animation/ddon_reborn/coh_ice_control/chilblain.motlist", release = 111, end_frame = 222},
    ["block_of_ice"] = {label = "Block of Ice", resource = "animation/ddon_reborn/coh_ice_control/block_of_ice.motlist", release = 83, end_frame = 146},
    ["frostbite"] = {label = "Frostbite", resource = "animation/ddon_reborn/coh_ice_control/frostbite.motlist", release = 90, end_frame = 164},
    ["arctic_air"] = {label = "Arctic Air", resource = "animation/ddon_reborn/coh_ice_control/arctic_air.motlist", release = 139, end_frame = 232},
    ["shiver"] = {label = "Shiver", resource = "animation/ddon_reborn/coh_ice_control/shiver.motlist", release = 96, end_frame = 178},
    ["ice_slick"] = {label = "Ice Slick", resource = "animation/ddon_reborn/coh_ice_control/ice_slick.motlist", release = 146, end_frame = 276},
    ["flash_freeze"] = {label = "Flash Freeze", resource = "animation/ddon_reborn/coh_ice_control/flash_freeze.motlist", release = 128, end_frame = 232},
    ["glacier"] = {label = "Glacier", resource = "animation/ddon_reborn/coh_ice_control/glacier.motlist", release = 127, end_frame = 208},
    ["jack_frost"] = {label = "Jack Frost", resource = "animation/ddon_reborn/coh_ice_control/jack_frost.motlist", release = 166, end_frame = 272},
}

-- Ice Control test runner. The build prepends the local Homecoming animation metadata.
local version_ok, version = pcall(require, "DragonCore.version")
if not version_ok or (version.number or 0) < 10212 then
    re.on_draw_ui(function() imgui.text("CoH Ice Control requires DragonCore 1.2.12 or newer.") end)
    return
end

local frame = require("DragonCore.game.frame")
local runtime = require("DragonCore.game.runtime")
local fx = require("DragonCore.game.actor_fx")
local aim = require("DragonCore.game.aim")
local mathx = require("DragonCore.game.mathx")
local enums = require("DragonCore.game.enums")
local direct_ok, direct_ice = pcall(require, "coh_direct_ice_root")
local use_original_meshes = false
local blast_ok, blast = pcall(require, "coh_ice_blast")
if not blast_ok then blast = {} end

local ID = "coh.ice.control"
local MAGIC = "AppSystem/Shell/UserData/HumanShellParamData_JobMagic.user"
local STATUS_ENUM = "app.StatusConditionDef.StatusConditionEnum"
local APPLY = "reqStatusConditionApplyCore(app.StatusConditionDef.StatusConditionEnum, app.HitController.DamageInfo, app.StatusConditionDef.RequestInfo, System.Boolean)"
local CHANGE_MOTION = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"
local MOTION_TIMEOUT = 0.85
local FROST = "AppSystem/ch/ch226/prefab/ch226000_00.pfb"
local TEST_ARCHER = "ch230001_02"
local DESTROY_TARGET = "requestDestroy(app.GenerateInfo.GenerateInfoContainer, System.Boolean, System.Boolean, System.Boolean, System.Boolean)"
local MAX_TARGETS = 8
local ORDER = {"chilblain", "block_of_ice", "frostbite", "arctic_air", "shiver",
               "ice_slick", "flash_freeze", "glacier", "jack_frost"}
for _, key in ipairs({"ice_bolt", "freeze_ray", "ice_blast", "bitter_ice_blast"}) do
    if blast[key] then
        casts[key] = blast[key]
        ORDER[#ORDER + 1] = key
    end
end
local V = Vector3f.new
local CLEAR_GROUND = 6
local RANGE = 23
local TICKS = {arctic_air = 1.6, ice_slick = 1.15}

local enabled, warmed, effects_only = false, false, false
local status = "Enable this panel after loading your save."
local queued, active, owner, frost_request
local cancel = false
local zones, slowed, shells, shots = {}, {}, {}, {}
local target_count, target_command, test_group = 3, nil, nil
local target_status = "No test enemies."

local function report(message)
    status = message
    if log then log.info("[CoH Ice Control] " .. message) end
end

local function transform(actor)
    return actor.game_object:get_Transform()
end

local function grounded(point)
    return aim.terrain_hit(point + V(0, 2, 0), point - V(0, CLEAR_GROUND, 0))
end

local function horizontal_distance(a, b)
    return math.sqrt((a.x - b.x)^2 + (a.z - b.z)^2)
end

local function character_position(character)
    if not character or not character:get_Valid() then return nil end
    local hit = character["<Hit>k__BackingField"]
    local tr = character["<Transform>k__BackingField"]
    if not hit or hit:get_Hp() <= 0 or not tr then return nil end
    local position = tr:get_Position()
    local center = character.Hip and character.Hip:get_Position() or position + V(0, 0.8, 0)
    return {character = character, position = position, center = center}
end

local function is_test_enemy(actor, character)
    if not test_group or test_group.actor ~= actor then return false end
    for _, test in ipairs(test_group.targets) do
        if test.character == character then return true end
    end
    return false
end

local function enemy_position(entry, actor)
    local character = entry and entry._Chara
    local candidate = character_position(character)
    if not candidate then return nil end
    -- EnemyManager also contains allies. Check the same faction relation the game uses.
    local known, hostile = pcall(function() return entry:call("get_IsHostileArisen()") end)
    if not known or type(hostile) ~= "boolean" then
        hostile = character:call("isHostile(app.Character)", actor.character)
    end
    if not hostile and not is_test_enemy(actor, character) then return nil end
    return candidate
end

local function enemies(actor, center, radius)
    local manager = sdk.get_managed_singleton("app.EnemyManager")
    local list = manager and manager._EnemyList
    local result, seen = {}, {}
    local function add(enemy)
        if not enemy then return end
        local address = enemy.character:get_address()
        if seen[address] then return end
        enemy.distance = (enemy.position - center):length()
        if enemy.distance <= radius then
            seen[address] = true
            result[#result + 1] = enemy
        end
    end
    if test_group and test_group.actor == actor then
        for _, test in ipairs(test_group.targets) do
            local ok, enemy = pcall(character_position, test.character)
            if ok then add(enemy) end
        end
    end
    for i = 0, (list and list._size or 0) - 1 do
        local ok, enemy = pcall(enemy_position, list._items[i], actor)
        if ok then add(enemy) end
    end
    table.sort(result, function(a, b) return a.distance < b.distance end)
    return result
end

local function clear_line(origin, target)
    local hit = aim.terrain_hit(origin, target)
    return not hit or (hit - target):length() < 0.30
end

local function choose_target(actor, origin, view)
    local eye = origin + V(0, 1.2, 0)
    local camera = aim.camera_matrix()
    local ray_origin = camera and V(camera[3].x, camera[3].y, camera[3].z) or eye
    local ray = camera and V(-camera[2].x, -camera[2].y, -camera[2].z) or view - eye
    local length = ray:length()
    if length < 0.05 then return nil end
    local direction = ray * (1 / length)
    local best, best_score
    for _, enemy in ipairs(enemies(actor, origin, RANGE)) do
        local delta = enemy.center - ray_origin
        local depth = delta.x * direction.x + delta.y * direction.y + delta.z * direction.z
        local offset = (delta - direction * depth):length()
        local close = (enemy.center - view):length()
        local score = close <= 3.5 and close or 3.5 + offset
        if (close <= 3.5 or (depth > 0 and offset <= math.max(1.1, depth * 0.19)))
            and (not best_score or score < best_score) and clear_line(eye, enemy.center) then
            best, best_score = enemy, score
        end
    end
    return best
end

local function only_test_target(actor, origin)
    if not test_group or test_group.actor ~= actor then return nil end
    local target
    for _, entry in ipairs(test_group.targets) do
        local candidate = character_position(entry.character)
        if candidate then
            if target then return nil end
            target = candidate
        end
    end
    if target and (target.position - origin):length() <= RANGE
        and clear_line(origin + V(0, 1.2, 0), target.center) then
        log.info("[CoH Ice Control] Selected the only living test enemy.")
        return target
    end
end

local function ground_aim(origin, rotation, view, forward_only)
    local forward
    if forward_only then
        local facing = mathx.rotate(V(0, 0, 1), rotation)
        local length = math.sqrt(facing.x^2 + facing.z^2)
        if length < 0.01 then return nil end
        forward = V(facing.x / length, 0, facing.z / length)
    end
    local eye = origin + V(0, 1, 0)
    if view and (view - origin):length() <= RANGE then
        local point = grounded(view)
        if point and not forward then return point end
        if point then
            local delta = point - origin
            if delta.x * forward.x + delta.z * forward.z > 0.15
                and clear_line(eye, point + V(0, 1, 0)) then return point end
        end
    end
    if not forward then
        local ahead = origin + mathx.rotate(V(0, 0, 6), rotation)
        if clear_line(eye, ahead + V(0, 1, 0)) then return grounded(ahead) end
        return nil
    end
    for _, distance in ipairs({6, 4, 2}) do
        local point = grounded(origin + forward * distance)
        if point and clear_line(eye, point + V(0, 1, 0)) then return point end
    end
end

local function remove_test_target(group, test)
    if not test.requested then return end
    pcall(group.manager.call, group.manager, DESTROY_TARGET, test.info, false, false, false, false)
    pcall(function()
        local object = test.object or test.instance["<Instance>k__BackingField"]
        if object and object:get_Valid() then object:destroy(object) end
    end)
end

local function clear_test_targets()
    local group = test_group
    test_group, target_command = nil, nil
    for _, test in ipairs(group and group.targets or {}) do remove_test_target(group, test) end
    target_status = "No test enemies."
end

local function native_spawn_method()
    for _, method in ipairs(sdk.find_type_definition("app.GenerateManager"):get_methods()) do
        if method:get_name() == "requestCreateInstance" and method:get_num_params() == 6 then
            local p = method:get_param_types()
            if p[1]:get_full_name() == "app.PrefabController"
                and p[2]:get_full_name() == "app.GenerateInfo.GenerateInfoContainer"
                and p[3]:get_full_name() == "System.Int32"
                and p[4]:get_full_name() == "app.InstanceInfo" then
                return method
            end
        end
    end
end

local function find_test_spawn_points(origin, front, side, count)
    local positions = {}
    local eye = origin + V(0, 1.2, 0)
    local spacing = 1.55
    local function add(forward, lateral)
        if #positions == count then return end
        local at = origin + front * forward + side * lateral
        for _, other in ipairs(positions) do
            if horizontal_distance(at, other) < 1.5 then return end
        end
        local floor = grounded(at)
        if floor and math.abs(floor.y - origin.y) <= 2.2
            and clear_line(eye, floor + V(0, 1.1, 0)) then
            positions[#positions + 1] = floor
        end
    end
    for i = 0, count - 1 do
        local row = math.floor(i / 3)
        local width = math.min(3, count - row * 3)
        add(7 + row * spacing, (i % 3 - (width - 1) / 2) * spacing)
    end
    for _, forward in ipairs({7, 5.45, 8.55, 10.1, 11.65}) do
        if #positions == count then break end
        for _, lateral in ipairs({0, -spacing, spacing, -2 * spacing, 2 * spacing}) do
            add(forward, lateral)
        end
    end
    return positions
end

local function queue_test_targets(actor, count)
    assert(actor:is_grounded() and aim.scriptcore_available(), "Stand on open ground with _ScriptCore available.")
    local manager = assert(sdk.get_managed_singleton("app.GenerateManager"), "Enemy generation is unavailable.")
    local scene = assert(sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene"), "The active scene is unavailable.")
    local folder = assert(scene:call("findFolder(System.String)", "Enemy"), "The scene has no Enemy folder.")
    local id = assert(enums.value("app.CharacterID", TEST_ARCHER), "Test archer ID is unavailable.")
    local entries = manager._CatalogCtrl._EnemyCatalog["<MergedCatalog>k__BackingField"]._entries
    local prefab
    for _, entry in pairs(entries) do
        if entry.key == id and entry.value then
            prefab = entry.value._Item._Item
            break
        end
    end
    assert(prefab, "Test archer is missing from the native enemy catalog.")
    local create = assert(native_spawn_method(), "DD2 enemy spawn method is unavailable.")
    local tr = transform(actor)
    local origin = tr:get_Position()
    local facing = mathx.rotate(V(0, 0, 1), tr:get_Rotation())
    local length = math.sqrt(facing.x^2 + facing.z^2)
    assert(length > 0.01, "The Arisen has no horizontal facing.")
    local front = V(facing.x / length, 0, facing.z / length)
    local side = V(front.z, 0, -front.x)
    local positions = find_test_spawn_points(origin, front, side, count)
    if #positions < count then
        report(("Found %d clear spawn spots for %d enemies. Face a more open area and try again.")
            :format(#positions, count))
        return false
    end
    local group = {actor = actor, manager = manager, folder = folder, prefab = prefab,
                   create = create, requested_count = count, targets = {}, deadline = runtime.game_time() + 15}
    for _, floor in ipairs(positions) do
        local info = sdk.create_instance("app.GenerateInfo.GenerateInfoContainer"):add_ref()
        local instance = sdk.create_instance("app.InstanceInfo"):add_ref()
        local where, rotation = scene:toUniversalPosition(floor), mathx.look_at(floor, origin)
        local common = info._CommonInfo
        common._Category = 3
        common:setCharaID(id)
        common:setInitialPosition(where)
        common:setContextPosition(where)
        common:setInitialAngle(rotation)
        common:setContextAngle(rotation)
        info["<HumanInfo>k__BackingField"]["<Job>k__BackingField"] = 2
        info._CharaInfo._IsWanderMode = false
        info._CharaInfo._IsThinkStop = true
        info._StatusInfo["<ScaleRate>k__BackingField"] = 1
        group.targets[#group.targets + 1] = {info = info, instance = instance}
    end
    prefab:set_Standby(true)
    clear_test_targets()
    test_group = group
    target_status = ("Loading %d test enemies."):format(count)
    return true
end

local function tick_test_targets()
    if target_command == "clear" then clear_test_targets(); return end
    if not target_command and not test_group then return end
    local actor = runtime.player()
    if not actor or not actor:valid() or (test_group and test_group.actor ~= actor) then
        clear_test_targets()
        target_status = "Load a save and stand on open ground to spawn test enemies."
        return
    end
    local screen = runtime.gui_state()
    if not screen or screen.busy then return end
    if target_command then
        local count = target_command
        target_command = nil
        if not queue_test_targets(actor, count) then return end
    end
    local group = test_group
    if not group then return end
    local pending, alive, failed = 0, 0, 0
    local now, submitted = runtime.game_time(), false
    for _, test in ipairs(group.targets) do
        if test.character then
            if test.character:get_Valid() and not test.character:get_IsDead() then alive = alive + 1 end
        elseif not test.failed then
            if test.requested then
                local object = test.instance["<Instance>k__BackingField"]
                local character = test.instance["<Chara>k__BackingField"]
                if object and character and character:get_Valid() then
                    test.object, test.character = object, character
                    object:set_FolderSelf(group.folder)
                    local warp = character.CharaEditWarpCtrl
                    if warp then pcall(warp.call, warp, "buildPartsFromCh230(System.Byte, System.Byte)", 1, 1) end
                    pcall(group.manager.call, group.manager, "app.GenerateManager.prepareSound(app.Character)", character)
                    alive = alive + 1
                end
            elseif not submitted and now < group.deadline and group.prefab:get_Ready() then
                local controller = sdk.create_instance("app.PrefabController"):add_ref()
                controller._Item = group.prefab
                test.controller, test.requested, submitted = controller, true, true
                group.create:call(group.manager, controller, test.info, 0, test.instance, nil, nil)
            end
            if not test.character then
                if now >= group.deadline then
                    remove_test_target(group, test)
                    test.failed, test.requested = true, false
                else pending = pending + 1 end
            end
        end
        if test.failed then failed = failed + 1 end
    end
    local details = pending > 0 and (", " .. pending .. " loading") or ""
    if failed > 0 then details = details .. ", " .. failed .. " could not spawn" end
    target_status = ("%d of %d test enemies active%s."):format(alive, group.requested_count, details)
    if alive == 0 and pending == 0 then
        clear_test_targets()
        if failed > 0 then
            target_status = ("No test enemies active. DD2 failed to spawn %d."):format(failed)
        else
            target_status = "Test group defeated or unavailable."
        end
    end
end

local function native_status(enemy, name)
    local id = enums.value(STATUS_ENUM, name)
    if not id then error("DD2 status unavailable: " .. name, 0) end
    local control = enemy.character["<StatusConditionCtrl>k__BackingField"]
    if not control then return false end
    local info = sdk.create_instance("app.StatusConditionDef.RequestInfo")
    if not info then return false end
    local result = control:call(APPLY, id, nil, info, false)
    return result ~= false
end

local function enemy_work_rate(character)
    local work = character.WorkRate or character["<WorkRate>k__BackingField"]
    if work then return work end
    local ok, fallback = pcall(character.call, character, "get_WorkRate")
    if ok and fallback then return fallback end
    ok, fallback = pcall(function()
        local object = character:call("get_GameObject")
        return object and object:call("getComponent(System.Type)", sdk.typeof("app.WorkRate"))
    end)
    return ok and fallback or nil
end

local function slow(enemy, effect, rate, seconds, now)
    local key = enemy.character:get_address()
    local entry = slowed[key]
    if not entry then
        local work = enemy_work_rate(enemy.character)
        if not work then return false end
        entry = {character = enemy.character, work = work, effects = {}}
        slowed[key] = entry
    end
    entry.effects[effect] = {rate = rate, until_time = now + seconds}
    return true
end

local function release_slow(entry)
    if not entry.character:get_Valid() or not entry.last then return end
    if math.abs(entry.work.NextRateValue - entry.last) < 0.001
        and math.abs(entry.work.NextApplyRate - entry.last) < 0.001 then
        entry.work.NextRateValue = entry.prior_rate
        entry.work.NextApplyRate = entry.prior_apply
    end
end

local function update_slows(actor, now)
    for key, entry in pairs(slowed) do
        local keep = false
        local ok, fault = pcall(function()
            if not entry.character:get_Valid()
                or not (is_test_enemy(actor, entry.character)
                    or entry.character:call("isHostile(app.Character)", actor.character)) then
                release_slow(entry)
                return
            end
            local rate = 1
            for effect, control in pairs(entry.effects) do
                if now >= control.until_time then entry.effects[effect] = nil
                else rate = math.min(rate, control.rate) end
            end
            if rate == 1 then release_slow(entry); return end
            local current, apply = entry.work.NextRateValue, entry.work.NextApplyRate
            if not entry.last or math.abs(current - entry.last) > 0.001
                or math.abs(apply - entry.last) > 0.001 then
                entry.prior_rate = current > 0 and current or 1
                entry.prior_apply = apply > 0 and apply or 1
            end
            local actual = math.min(entry.prior_rate, rate)
            entry.work.NextRateValue, entry.work.NextApplyRate = actual, actual
            entry.last, keep = actual, true
        end)
        if not ok and log then log.info("[CoH Ice Control] Slow ended: " .. tostring(fault)) end
        if not keep then slowed[key] = nil end
    end
end

local function spawn(actor, point, options, now)
    local node = {
        type = "shell", shell = MAGIC, shell_id = 42, cast = {mode = "previous"},
        ground = "ground", scale = options.scale, lifetime = options.lifetime or 1.35,
        cosmetic = options.cosmetic, element = "Ice", attack_rate = options.damage,
        damage_type = options.reaction,
    }
    local result = actor:spawn_shell(node, {from = {pos = point, rot = options.rotation or transform(actor):get_Rotation()}})
    if not result or not result.record then
        error(actor.errors.spawn_shell or "DD2 declined the ice shell.", 0)
    end
    shells[#shells + 1] = {record = result.record, expires = now + node.lifetime + 0.6}
end

local function affect(actor, group, action)
    local applied = 0
    for i = 1, math.min(#group, 8) do
        local enemy = group[i]
        local ok, horizontal_hit = pcall(aim.terrain_hit, transform(actor):get_Position() + V(0, 1.2, 0), enemy.center)
        if ok and not horizontal_hit then
            local worked = action(enemy)
            if worked ~= false then applied = applied + 1 end
        end
    end
    return applied
end

local original_casts = {
    chilblain = "chillblainshands", block_of_ice = "chillinghands",
    frostbite = "chillblainshandsa", arctic_air = "arcticiceair", shiver = "shiver",
    ice_slick = "chillblainshands", flash_freeze = "flashfreeze",
    glacier = "glacier", jack_frost = "jackfrosthands",
}

local function original_target(enemy, effect, seconds)
    if use_original_meshes then
        return direct_ice.start_particles(effect, {character = enemy.character}, seconds * 30)
    end
end

local function launch_blast(actor, def, enemy, now)
    if not direct_ok or not direct_ice.ready then return "The original projectile renderer is unavailable." end
    local tr = transform(actor)
    local hand = tr:getJointByName(def.left_hand and "L_Arm_Hand" or "R_Arm_Hand")
    local from = hand and hand:get_Position() or tr:get_Position() + V(0, 1.2, 0)
    local target = enemy.center
    local distance = (target - from):length()
    if distance < 0.05 or not clear_line(from, target) then return "The shot path is blocked." end
    local ticks = math.max(1, distance / (def.feet_per_tick * 0.3048))
    local flight = {origin = from, destination = target, starts = now, ticks = ticks,
        rotation = mathx.look_at(from, target)}
    if not direct_ice.start_particles(def.effect, {phase = "projectile", flight = flight}, ticks) then
        return "The original projectile could not start."
    end
    shots[#shots + 1] = {def = def, character = enemy.character, flight = flight, due = now + ticks / 30}
    return "Original projectile launched."
end

local function apply_blast(actor, shot, now)
    local def, flight = shot.def, shot.flight
    flight.arrived = true
    for _, enemy in ipairs(enemies(actor, flight.destination, 2)) do
        if enemy.character:get_address() == shot.character:get_address() and (enemy.center - flight.destination):length() <= 1.3
            and clear_line(flight.origin, enemy.center) then
            direct_ice.start_particles("icebolthit", {character = enemy.character}, 30)
            direct_ice.start_particles(def.continuation, {character = enemy.character}, 65)
            local hit = enemy.character["<Hit>k__BackingField"]
            local hp = hit:get_Hp()
            -- This test uses bounded, nonlethal HP changes while DD2 damage attribution is under test.
            local damage = hit:get_ReducedMaxHp() * def.damage_fraction
            hit:call("setHpValue(System.Single, System.Boolean)", math.max(math.min(hp, 1), hp - damage), false)
            if def.freeze then
                local frozen = native_status(enemy, "Freeze")
                if frozen then
                    direct_ice.start(enemy.position, enemy.character)
                    direct_ice.start_particles("icerootcontinuing", {character = enemy.character}, 90)
                end
                return frozen and "Target frozen." or "Target hit. DD2 declined Freeze."
            end
            slow(enemy, def.effect, 0.80, 3.5, now)
            return "Target hit and cold slow requested."
        end
    end
    return "Projectile missed."
end

local function update_shots(actor, now)
    for index = #shots, 1, -1 do
        local shot = shots[index]
        if now >= shot.due then
            table.remove(shots, index)
            local ok, result = pcall(apply_blast, actor, shot, now)
            report(shot.def.label .. (ok and " - " or " failed - ") .. tostring(result))
        end
    end
end

local function do_power(actor, key, now, cast_rotation)
    local tr = transform(actor)
    local origin = tr:get_Position()
    local caster_point = grounded(origin) or origin
    local view = aim.point(actor.game_object)
    if blast[key] then
        local enemy = (view and choose_target(actor, origin, view)) or only_test_target(actor, origin)
        if not enemy then return "Aim at a hostile enemy within 23 m." end
        return launch_blast(actor, blast[key], enemy, now)
    end
    if key == "chilblain" or key == "block_of_ice" or key == "frostbite" or key == "flash_freeze" then
        local target = (view and choose_target(actor, origin, view)) or only_test_target(actor, origin)
        if not target then
            if key == "block_of_ice" then
                local point = ground_aim(origin, tr:get_Rotation(), view)
                if point then
                    if use_original_meshes then
                        if direct_ice.start(point) then
                            return "Original IceRoot mesh on ground."
                        end
                        return "Original IceRoot mesh renderer is unavailable."
                    end
                    spawn(actor, point, {scale = 0.95, lifetime = 2.25, cosmetic = true}, now)
                    return "Ground visual test. Aim at a hostile enemy to request Freeze."
                end
            end
            return "Aim at a hostile enemy within 23 m."
        end
        local position = grounded(target.position) or target.position
        if key == "chilblain" then
            if use_original_meshes then
                original_target(target, "deepfreeze", 1.2)
                original_target(target, "coldmistcontinuing", 3.5)
            else
                spawn(actor, position, {scale = 0.45, lifetime = 2.6, damage = 0.22}, now)
            end
            native_status(target, "Frostbite")
            slow(target, key, 0.22, 3.5, now)
        elseif key == "block_of_ice" then
            if use_original_meshes then
                if not direct_ice.start(position, target.character) then
                    return "Original IceRoot mesh renderer is unavailable."
                end
                original_target(target, "coldmistcontinuing", 3.5)
                original_target(target, "icerootcontinuing", 4)
                local frozen = native_status(target, "Freeze")
                return frozen and "Original IceRoot mesh and Freeze applied."
                    or "Original IceRoot mesh requested. DD2 declined Freeze."
            end
            spawn(actor, position, {scale = 0.65, damage = 0.35}, now)
            if not native_status(target, "Freeze") then return "DD2 declined the Freeze request." end
        else
            local freeze = key == "flash_freeze"
            local group = enemies(actor, target.position, freeze and 5.5 or 4.5)
            local meshes = freeze and use_original_meshes and {} or nil
            if not use_original_meshes then
                spawn(actor, position, {scale = freeze and 1.15 or 1.00, cosmetic = freeze, damage = 0.15}, now)
            end
            local count = affect(actor, group, function(enemy)
                if freeze then
                    local slept = native_status(enemy, "Sleep")
                    if slept and meshes then
                        original_target(enemy, "flashfreezecontinuing", 4)
                        meshes[#meshes + 1] = {kind = "flash_freeze", origin = enemy.position, character = enemy.character}
                    end
                    return slept
                end
                original_target(enemy, "deepfreeze", 1.2)
                original_target(enemy, "coldmistcontinuing", 3.5)
                native_status(enemy, "Frostbite")
                slow(enemy, key, 0.28, 3.5, now)
            end)
            if meshes then
                direct_ice.start_particles("flashfreeze", {origin = position, target_only = true}, 90)
                direct_ice.start_group(meshes)
            end
            return tostring(count) .. " hostile targets."
        end
        return "1 hostile target."
    elseif key == "glacier" then
        local meshes = use_original_meshes and {{kind = "glacier", origin = caster_point}} or nil
        if not meshes then spawn(actor, caster_point, {scale = 1.30, cosmetic = true}, now) end
        local count = affect(actor, enemies(actor, origin, 5.0), function(enemy)
            local frozen = native_status(enemy, "Freeze")
            if frozen and meshes then
                original_target(enemy, "icehitcontinuing", 2)
                original_target(enemy, "icerootcontinuing", 4)
                meshes[#meshes + 1] = {kind = "ice_root", origin = enemy.position, character = enemy.character}
            end
            return frozen
        end)
        if meshes then direct_ice.start_group(meshes) end
        return tostring(count) .. " Freeze requests."
    elseif key == "shiver" then
        local direction = mathx.rotate(V(0, 0, 1), cast_rotation or tr:get_Rotation())
        local length = horizontal_distance(direction, V(0, 0, 0))
        if length < 0.05 then return "Aim forward to cast the cone." end
        local forward = V(direction.x / length, 0, direction.z / length)
        local cone_cosine, reach = 0.77, 11.0
        local side = V(forward.z, 0, -forward.x)
        local edge = math.sqrt(1 - cone_cosine^2)
        local group = {}
        for _, enemy in ipairs(enemies(actor, origin, reach)) do
            local delta = enemy.position - origin
            local width = horizontal_distance(enemy.position, origin)
            if width > 0.05 and (delta.x * forward.x + delta.z * forward.z) >= cone_cosine * width then
                group[#group + 1] = enemy
            end
        end
        local eye = origin + V(0, 1, 0)
        local function preview(distance, spread)
            local direction = forward * math.sqrt(1 - spread^2) + side * spread
            local point = grounded(origin + direction * distance)
            if point and clear_line(eye, point + V(0, 1, 0)) then
                local rotation = mathx.look_at(origin, origin + direction)
                spawn(actor, point, {scale = 0.53, cosmetic = true, rotation = rotation}, now)
            end
        end
        if not use_original_meshes then
            preview(2.6, 0)
            for _, spread in ipairs({-1, 0, 1}) do
                preview(5.7, spread * edge * 0.65)
                preview(reach - 0.7, spread * edge)
            end
        end
        local cold = 0
        local count = affect(actor, group, function(enemy)
            original_target(enemy, "coldmistcontinuing", 5)
            local applied = slow(enemy, key, 0.55, 5, now)
            if native_status(enemy, "Cold") then cold = cold + 1 end
            return applied
        end)
        return ("%d in cone, %d slow requests, %d Cold requests accepted."):format(#group, count, cold)
    elseif key == "ice_slick" then
        local target = view and choose_target(actor, origin, view)
        if target and is_test_enemy(actor, target.character) then view = target.position end
        local point = ground_aim(origin, cast_rotation or tr:get_Rotation(), view, true)
        if not point then return "No reachable ground ahead for Ice Slick. Face open ground and try again." end
        zones.ice_slick = {position = point, next = now, until_time = now + 10, knockdown_at = {}}
        if use_original_meshes then
            direct_ice.stop_channel("ice_slick")
            direct_ice.start_particles("iceslick", {origin = point, channel = "ice_slick"}, 300)
        end
        return "Ground patch placed for 10 seconds."
    elseif key == "arctic_air" then
        zones.arctic_air = {next = now}
        if use_original_meshes then
            direct_ice.start_particles("arcticiceair", {actor = actor, body_only = true, channel = "arctic_air"}, math.huge)
        end
        return "Aura on. Select Arctic Air again to stop it."
    elseif key == "jack_frost" then
        local existing = {}
        if use_original_meshes then
            for _, companion in ipairs(require("DragonCore.game.summons").ally_characters()) do
                existing[companion:get_address()] = true
            end
        end
        if not actor:summon({
            type = "summon", summon = FROST, count = 1, max_alive = 1, duration = 25,
            element = "Ice", apply_status = {status = "Freeze", mode = "buildup", buildup = 20},
            hostile = false, follow = true, pawn_commands = false, distance = 2.5,
        }, {group = ID .. ".jack_frost"}) then
            error(actor.errors.summon or "DD2 declined the ally request.", 0)
        end
        if use_original_meshes then
            direct_ice.stop_channel("jack_frost")
            frost_request = {existing = existing, until_time = now + 8}
            return "Jack Frost summon and original Ice Armor FX requested."
        end
        return "Ice-aligned skeleton proxy requested for 25 seconds."
    end
end

local function pulse_ice_slick(actor, zone, now)
    local at = zone.position
    if not use_original_meshes then spawn(actor, at, {scale = 1.1, lifetime = 0.9, cosmetic = true}, now) end
    local nearby = enemies(actor, at, 3.4)
    local hits, reachable = 0, 0
    for _, enemy in ipairs(nearby) do
        if clear_line(at + V(0, 0.8, 0), enemy.center) then
            reachable = reachable + 1
            slow(enemy, "ice_slick", 0.60, 1.4, now)
            local id = enemy.character:get_address()
            if now >= (zone.knockdown_at[id] or now) then
                spawn(actor, grounded(enemy.position) or enemy.position,
                    {scale = 0.45, lifetime = 0.6, damage = 0.1, reaction = "Hitdown_S"}, now)
                original_target(enemy, "deepfreeze", 1.2)
                zone.knockdown_at[id] = now + 3
                hits = hits + 1
            end
        end
    end
    if hits > 0 or zone.nearby ~= #nearby or zone.reachable ~= reachable then
        log.info(("[CoH Ice Control] Ice Slick: %d in patch, %d in reach, %d knockdown hits requested.")
            :format(#nearby, reachable, hits))
        zone.nearby, zone.reachable = #nearby, reachable
    end
end

local function pulse_arctic_air(actor, zone, now)
    local at = transform(actor):get_Position()
    if not use_original_meshes then spawn(actor, grounded(at) or at, {scale = 1.15, lifetime = 1.4, cosmetic = true}, now) end
    local nearby = enemies(actor, at, 4.8)
    local verified, confused = 0, 0
    local requested = affect(actor, nearby, function(enemy)
        local entry = slowed[enemy.character:get_address()]
        local previous = entry and entry.effects.arctic_air
        if previous and now < previous.until_time then
            local ok, rate = pcall(entry.work.call, entry.work, "get_Rate")
            if ok and type(rate) == "number" and rate <= previous.rate + 0.01 then
                verified = verified + 1
            end
        end
        local applied = slow(enemy, "arctic_air", 0.63, 2.1, now)
        if math.random() < 0.25 and native_status(enemy, "Brainwash") then
            confused = confused + 1
        end
        return applied
    end)
    local counts = ("%d nearby, %d slow requests, %d measured slow"):format(#nearby, requested, verified)
    if counts ~= zone.counts then log.info("[CoH Ice Control] Arctic Air: " .. counts .. ".") end
    zone.counts = counts
    zone.readout = ("Arctic Air: %s, %d confusion requests accepted."):format(counts, confused)
end

local function update_zones(actor, now)
    for key, zone in pairs(zones) do
        if zone.until_time and now >= zone.until_time then
            zones[key] = nil
        elseif now >= zone.next then
            zone.next = now + TICKS[key]
            local ok, why = pcall(function()
                if key == "ice_slick" then
                    pulse_ice_slick(actor, zone, now)
                else
                    pulse_arctic_air(actor, zone, now)
                end
            end)
            if not ok then
                zones[key] = nil
                report(casts[key].label .. " stopped: " .. tostring(why))
            end
        end
    end
end

local function read_animation(test)
    if not test.layer then return test.actor:anim_info(0) end
    local node = test.layer:get_HighestWeightMotionNode()
    if node then
        return {bank = node:get_MotionBankID(), id = node:get_MotionID(), frame = test.layer:get_Frame()}
    end
end

local function own_animation(test)
    local info = read_animation(test)
    local bank = test.actor.banks[test.cast.resource]
    return info and bank and info.bank == bank and info.id == 1 and info or nil
end

local function requested_animation(test)
    local bank = test.actor.banks[test.cast.resource]
    local layer = test.layer
    return bank and layer and layer:get_MotionBankID() == bank and layer:get_MotionID() == 1
end

local function stop_animation()
    local test = active
    active = nil
    if test and test.actor:valid() and not test.actor:is_staggered() then
        local ok, owns_layer = pcall(function()
            return requested_animation(test) or own_animation(test)
        end)
        if ok and owns_layer then test.actor:request_action("NormalLocomotion", 0) end
    end
end

local function clear()
    frost_request = nil
    if direct_ok then direct_ice.stop() end
    queued, zones = nil, {}
    stop_animation()
    local records = {}
    for _, item in ipairs(shells) do records[#records + 1] = item.record end
    if owner and owner:valid() then owner:destroy_shells(records) end
    for _, entry in pairs(slowed) do pcall(release_slow, entry) end
    slowed, shells, shots, owner = {}, {}, {}, nil
end

local function release(test, now, timed)
    test.released = true
    local ok, message = pcall(do_power, test.actor, test.key, now, test.cast_rotation)
    local cue = timed and " (timed release)" or ""
    report(test.cast.label .. cue .. (ok and " â€” " or " failed â€” ") .. tostring(message))
end

local function update_frost(now)
    if not frost_request then return end
    if now > frost_request.until_time or not use_original_meshes then
        frost_request = nil
        return
    end
    local expected = enums.value("app.CharacterID", "ch226000_00")
    if not expected then return end
    local chara_id_of = require("DragonCore.game.actor").chara_id_of
    for _, companion in ipairs(require("DragonCore.game.summons").ally_characters()) do
        if not frost_request.existing[companion:get_address()] and chara_id_of(companion) == expected then
            frost_request = nil
            direct_ice.start_particles("jacksicearmor",
                {character = companion, bone_rotation = true, channel = "jack_frost"}, 25 * 30)
            return
        end
    end
end

local function update()
    local ok, fault = pcall(tick_test_targets)
    if not ok then
        clear_test_targets()
        target_status = "Enemy test error: " .. tostring(fault)
        if log then log.info("[CoH Ice Control] " .. target_status) end
    end
    if cancel then
        cancel = false
        clear()
        report("Ice fields, aura and pending casts stopped. The summoned ally expires on its own.")
    end
    if not enabled then return end
    if not queued and not active and not frost_request and not next(zones) and not next(slowed)
        and #shells == 0 and #shots == 0 then return end
    local actor = runtime.player()
    if not actor or not actor:valid() or (owner and actor ~= owner) then
        clear()
        report("Cast or active effects cleared after the player changed.")
        return
    end
    local now = runtime.game_time()
    for i = #shells, 1, -1 do
        if now >= shells[i].expires then table.remove(shells, i) end
    end
    local screen = runtime.gui_state()
    if not screen or screen.busy then return end
    if not warmed then
        local ok, why = fx.preload_shell(MAGIC)
        if not ok then clear(); report("Could not preload DD2 ice shell: " .. tostring(why)); return end
        warmed = true
    end
    update_slows(actor, now)
    update_zones(actor, now)
    update_frost(now)
    update_shots(actor, now)
    if queued and now >= queued.at then
        local key = queued.key
        queued = nil
        if key == "arctic_air" and zones.arctic_air then
            zones.arctic_air = nil
            if direct_ok then direct_ice.stop_channel("arctic_air") end
            report("Arctic Air off.")
            return
        end
        if not actor:is_grounded() or actor:is_staggered() then
            report("Cast requires a grounded, steady Arisen.")
            return
        end
        if not aim.scriptcore_available() then
            report("_ScriptCore is required for aiming and ground placement.")
            return
        end
        owner = actor
        local cast = casts[key]
        active = {actor = actor, key = key, cast = cast, progress = now, timed = effects_only,
                  release_at = now + (effects_only and 0.15 or cast.release / 60),
                  request_at = now, tries = 0, last_frame = -1,
                  cast_rotation = (key == "shiver" or key == "ice_slick") and transform(actor):get_Rotation() or nil}
        if blast[key] or use_original_meshes then
            local subject = {actor = actor, hands_only = key == "arctic_air" or key == "flash_freeze", channel = "casting"}
            local forward
            if key == "shiver" then
                local direction = mathx.rotate(V(0, 0, 1), active.cast_rotation)
                local length = math.sqrt(direction.x^2 + direction.z^2)
                if length > 0 then forward = {x = direction.x / length, z = direction.z / length} end
            end
            local def = blast[key]
            subject.phase = def and "cast" or nil
            direct_ice.start_particles(def and def.effect or original_casts[key], subject, cast.end_frame / 2, forward)
        end
        report("Casting " .. active.cast.label .. ".")
    end
    local test = active
    if not test then return end
    if test.actor:is_staggered() then
        stop_animation()
        if direct_ok then direct_ice.stop_channel("casting") end
        report(test.cast.label .. " interrupted by stagger.")
        return
    end
    if not test.timed and now - test.progress >= MOTION_TIMEOUT then
        if test.released then stop_animation(); return end
        test.timed = true
        local info = read_animation(test) or {}
        report(("%s: cast motion stalled at %.1f (active bank %s, motion %s, %d requests). Using timed release.%s")
            :format(test.cast.label, test.last_frame, tostring(info.bank), tostring(info.id), test.tries,
                    test.error and (" " .. test.error) or ""))
    end
    if test.timed then
        if now < test.release_at then return end
        if actor:is_grounded() then
            release(test, now, true)
        else
            report(test.cast.label .. " interrupted before release.")
        end
        stop_animation()
        return
    end
    if not test.released and test.last_frame >= test.cast.release then
        release(test, now, false)
    end
    if test.last_frame >= test.cast.end_frame - 1 then
        log.info(("[CoH Ice Control] %s completed through frame %.1f."):format(test.cast.label, test.last_frame))
        stop_animation()
    end
end

frame.start()
frame.add("late", ID, update)
frame.add("reset", ID, function()
    clear_test_targets()
    clear()
end)
re.on_pre_application_entry("UpdateMotion", function()
    local test = active
    if not test or test.timed or not test.actor:valid()
        or runtime.paused() or test.actor:is_staggered() or not test.actor:is_grounded() then return end
    local ok, reason = pcall(function()
        local actor = test.actor
        if not test.layer and actor.character.get_Motion then
            local component = actor.character:get_Motion()
            test.layer = component and component:getLayer(0)
        end
        local bank = actor.banks[test.cast.resource]
        if requested_animation(test) and (test.last_frame >= 0 or own_animation(test)) then return end
        local now = runtime.game_time()
        -- DD2's locomotion controller can replace the cast between evaluations.
        -- Resume on the next motion update from the last pose DD2 evaluated.
        if test.last_frame < 0 and now < test.request_at then return end
        test.request_at, test.tries = now + 0.08, test.tries + 1
        if bank and test.layer then
            test.layer:call(CHANGE_MOTION, bank, 1, math.max(0, test.last_frame), 0.0, 2, 0)
        elseif not actor:play_motion({motlist = test.cast.resource, motion = 1, layer = 0, interp = 0}) then
            error(actor.errors.play_motion or "DD2 declined the motion request.", 0)
        end
        test.error = nil
    end)
    if not ok then test.error = tostring(reason) end
end)
re.on_application_entry("UpdateMotion", function()
    local test = active
    if not test or test.timed or test.tries == 0 or not test.actor:valid() then return end
    local ok, info = pcall(own_animation, test)
    if ok and info and info.frame > test.last_frame then
        if test.last_frame < 0 then
            report(("%s: DD2 evaluated cast bank %s."):format(test.cast.label, tostring(info.bank)))
        end
        test.last_frame, test.progress = info.frame, runtime.game_time()
    elseif not ok then
        test.error = tostring(info)
    end
end)
local function queue_cast(key)
    if queued or active or cancel then return false, "The Ice Control test is busy." end
    if blast[key] and (not direct_ok or not direct_ice.ready) then
        return false, "The original projectile renderer is unavailable."
    end
    local label = key == "arctic_air" and zones.arctic_air and "Arctic Air off" or casts[key].label
    queued = {key = key, at = runtime.game_time() + 3}
    status = label .. " queued. Close the overlay and aim."
    return true, status
end

local catalog_ok, power_actions = pcall(require, "coh_power_actions")
if catalog_ok then
    local source_ids = {
        chilblain = "Chilblain", block_of_ice = "Block_of_Ice", frostbite = "Frostbite",
        arctic_air = "Artic_Air", shiver = "Shiver", ice_slick = "Ice_Slick", flash_freeze = "Flash_Freeze",
        glacier = "Glacier", jack_frost = "Jack_Frost",
    }
    local function register(id, key)
        power_actions.register(id, function()
            local actor = runtime.player()
            if not actor or not actor:valid() then return false, "Load a DD2 save first." end
            local ok, message = queue_cast(key)
            if ok then enabled = true end
            return ok, message
        end)
    end
    for key, name in pairs(source_ids) do register("Controller_Control.Ice_Control." .. name, key) end
    for key, def in pairs(blast) do register("Blaster_Ranged.Ice_Blast." .. def.source_id, key) end
end

re.on_draw_ui(function()
    if not imgui.tree_node("CoH Ice Control â€” Test Build") then return end
    local changed, value = imgui.checkbox("Enable Ice Control test casts", enabled)
    if changed then enabled = value; cancel = not value end
    imgui.text(status)
    if zones.arctic_air and zones.arctic_air.readout then imgui.text(zones.arctic_air.readout) end
    local adjusted, count = imgui.slider_int("Test enemy count", target_count, 1, MAX_TARGETS)
    if adjusted then target_count = count end
    if imgui.button("Spawn test enemies") then target_command = target_count end
    if imgui.button("Remove test enemies") then target_command = "clear" end
    imgui.text(target_status)
    if enabled then
        local mode_changed, mode = imgui.checkbox("Test effects only", effects_only)
        if mode_changed then effects_only = mode end
        if direct_ok and direct_ice.ready then
            local mesh_changed, show_mesh = imgui.checkbox("Use original FX tests where available", use_original_meshes)
            if mesh_changed then
                use_original_meshes = show_mesh
                if not show_mesh then direct_ice.stop() end
            end
        end
        if use_original_meshes then imgui.text("Original geometry, particles, decals and sound previews.") end
        imgui.text("Select a skill, close the overlay and aim. The cast starts after 3 seconds.")
        if imgui.button("Stop Ice Control effects") then cancel = true end
        if not queued and not active then
            for _, key in ipairs(ORDER) do
                local label = key == "arctic_air" and zones.arctic_air and "Arctic Air off" or casts[key].label
                if imgui.button(label) then
                    queue_cast(key)
                    break
                end
            end
        end
    end
    imgui.tree_pop()
end)
if log then log.info("[CoH Ice Control] Test build loaded (original Ice Control particle previews).") end

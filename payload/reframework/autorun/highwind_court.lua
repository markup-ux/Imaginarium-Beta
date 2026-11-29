-- Highwind Court. A session-only island assembled from DD2 prefab resources.
local RECOVERY = "highwind_court_return.json"
local HEIGHT = 75
local MIN_HEIGHT = 8
local LOCAL_Y_LIMIT = 120
local STABLE_GROUND_UPDATES = 24
local SURFACE_SPEED = 3
local MAX_SURFACE_STEP = 0.5
local PLATFORM_IDS = {225, 115, 224, 740}
local PILLAR_ID = 230
local CREATE_GIMMICK = "requestCreateInstance(app.PrefabController, app.GenerateInfo.GenerateInfoContainer, System.Int32, app.InstanceInfo, System.Action`2<app.PrefabInstantiateResults,app.DummyArg_2_0_0_13>, System.Action`2<app.PrefabInstantiateResults,app.DummyArg_2_0_0_14>)"
local SAMPLE = {{0, 0}, {1.25, 0}, {-1.25, 0}, {0, 1.25}, {0, -1.25}}
local SEARCH = {{0, 0}, {2.5, 0}, {-2.5, 0}, {0, 2.5}, {0, -2.5}}
local IDENTITY = Quaternion.new(0, 0, 0, 1)
local state, command, marker
local abandoned_spawns = {}
local status = "Stand on open, level ground to begin."
local wanted_prefab = {[PILLAR_ID] = true}
for _, id in ipairs(PLATFORM_IDS) do wanted_prefab[id] = true end

local function report(message)
    status = message
    log.info("[Highwind Court] " .. message)
end

local function point(x, y, z)
    return {x = x, y = y, z = z}
end

local function universal(p)
    local value = ValueType.new(sdk.find_type_definition("via.Position"))
    value.x, value.y, value.z = p.x, p.y, p.z
    return value
end

local function distance_sq(a, b)
    return (a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2
end

local function context()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    local player = manager and manager:get_ManualPlayer()
    if not player or not player:get_Valid() or player:get_IsDead() then return end
    local gui = sdk.get_managed_singleton("app.GuiManager")
    if not gui or gui:isPausedGUI() then return end
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    local transform = player:get_GameObject():get_Transform()
    if scene and transform then return player, scene, transform end
end

local function destroy(object)
    if object and object:get_Valid() then object:destroy(object) end
end

local function clear_platform(run)
    for _, prop in ipairs(run.props) do pcall(destroy, prop) end
    run.props = {}
    pcall(destroy, run.platform)
    run.platform = nil
    if run.spawn then
        abandoned_spawns[#abandoned_spawns + 1] = run.spawn
        run.spawn = nil
    end
end

local function cleanup()
    if state then clear_platform(state) end
    state, marker = nil, nil
end

local function reap_abandoned()
    for i = #abandoned_spawns, 1, -1 do
        local spawn = abandoned_spawns[i]
        local object = spawn.instance["<Instance>k__BackingField"]
        if object then destroy(object) end
        if object or os.time() > spawn.expires then table.remove(abandoned_spawns, i) end
    end
end

local function catalog_prefabs()
    local manager = assert(sdk.get_managed_singleton("app.GenerateManager"), "Gimmick catalog unavailable.")
    local entries = manager._CatalogCtrl._GimmickCatalog["<MergedCatalog>k__BackingField"]._entries
    local prefabs = {}
    for _, entry in pairs(entries) do
        if wanted_prefab[entry.key] then
            prefabs[entry.key] = entry.value._Item._Item
        end
    end
    return prefabs, manager
end

local function request_platform(run)
    local controller = sdk.create_instance("app.PrefabController"):add_ref()
    controller._Item = run.candidate
    local info = sdk.create_instance("app.GenerateInfo.GenerateInfoContainer"):add_ref()
    local common = info._CommonInfo
    local position = universal(run.center)
    common._Category = 5
    common:setGimmickID(run.candidate_id)
    common:setInitialPosition(position)
    common:setContextPosition(position)
    common:setInitialAngle(IDENTITY)
    common:setContextAngle(IDENTITY)
    local instance = sdk.create_instance("app.InstanceInfo"):add_ref()
    -- Keep the request objects alive until the game finishes instantiating the platform.
    run.spawn = {controller = controller, info = info, instance = instance, expires = os.time() + 30}
    run.phase, run.deadline = "spawning", os.time() + 10
    local result = run.create:call(run.manager, controller, info, 0, instance, nil, nil)
    if result == false then
        run.spawn = nil
        return false
    end
    return true
end

local function belongs_to(hit, root)
    local transform = hit and hit:get_Transform()
    for _ = 1, 16 do
        if not transform then return false end
        if transform == root then return true end
        transform = transform:get_Parent()
    end
    return false
end

local function cast_floor(run, scene, x, z, layer)
    local center = run.center
    local top = scene:fromUniversalPosition(universal(point(x, center.y + 16, z)))
    local bottom = scene:fromUniversalPosition(universal(point(x, center.y - 6, z)))
    local highest, owner
    for _, hit in ipairs(run.cast_ray(top, bottom, layer, 0)) do
        if hit[2] and (not highest or hit[2].y > highest.y) then
            highest, owner = hit[2], hit[1]
        end
    end
    if highest and belongs_to(owner, run.platform:get_Transform()) then
        local world = scene:toUniversalPosition(highest)
        return point(x, world.y, z)
    end
end

local function landing(run, scene)
    local offset = SEARCH[run.probe_offset]
    local layer = run.probe_layer
    local x, z = run.center.x + offset[1], run.center.z + offset[2]
    local center = cast_floor(run, scene, x, z, layer)
    if center then
        local level = true
        for i = 2, #SAMPLE do
            local sample = SAMPLE[i]
            local floor = cast_floor(run, scene, x + sample[1], z + sample[2], layer)
            if not floor or math.abs(floor.y - center.y) > 0.45 then
                level = false
                break
            end
        end
        if level then return center, layer end
    end
    run.probe_layer = (layer + 1) % 16
    if run.probe_layer == 0 then run.probe_offset = run.probe_offset % #SEARCH + 1 end
end

local function warp(player, scene, target, rotation)
    local p = scene:fromUniversalPosition(universal(target))
    local position = Vector3f.new(p.x, p.y + 0.15, p.z)
    local field = sdk.find_type_definition("app.CharacterWarpOption"):get_field("ResetPosRotContext")
    local option = field and field:get_data(nil)
    if option ~= nil then
        player:call("warp(via.vec3, via.Quaternion, app.CharacterWarpOption)", position, rotation, option)
    else
        player:warp(position, rotation)
    end
    pcall(function() player:get_GameObject():get_Transform():set_Position(position) end)
    pcall(function() player:call("get_PosRotRecorder"):call("resetHistory()") end)
end

local function load_candidate(run)
    clear_platform(run)
    while run.next_id <= #PLATFORM_IDS do
        local id = PLATFORM_IDS[run.next_id]
        run.next_id = run.next_id + 1
        local prefab = run.prefabs[id]
        if prefab then
            prefab:set_Standby(true)
            run.candidate, run.candidate_id = prefab, id
            run.phase, run.deadline = "loading", os.time() + 10
            report(("Loading island platform #%d."):format(id))
            return
        end
    end
    cleanup()
    report("No platform provided verified footing. Try another outdoor location.")
end

local function start(player, scene, transform)
    if not player:get_IsGround() then
        report("Stand on solid ground before building the island.")
        return
    end
    local ok, shared = pcall(require, "_SharedCore/Functions")
    assert(ok and shared.cast_ray, "The installed _SharedCore raycast helper is required.")
    local origin = transform:get_UniversalPosition()
    local ground = point(origin.x, origin.y, origin.z)
    local local_ground = scene:fromUniversalPosition(universal(ground))
    local height = math.min(HEIGHT, LOCAL_Y_LIMIT - local_ground.y)
    if height < MIN_HEIGHT then
        report("This ground is near an origin boundary. Start from lower outdoor ground.")
        return
    end
    local prefabs, manager = catalog_prefabs()
    local manager_type = sdk.find_type_definition("app.GenerateManager")
    local create = assert(manager_type and manager_type:get_method(CREATE_GIMMICK),
        "DD2's native gimmick spawn method is unavailable.")
    state = {
        owner = player, scene = scene, ground = ground, rotation = transform:get_Rotation(),
        center = point(ground.x, ground.y + height, ground.z),
        prefabs = prefabs, manager = manager, create = create,
        props = {}, cast_ray = shared.cast_ray, next_id = 1,
    }
    load_candidate(state)
end

local function enter(run, player, scene, at, floor, layer)
    assert(player:get_IsGround() and distance_sq(at, run.ground) <= 4,
        "Stand within two meters of the original ground anchor.")
    local local_floor = scene:fromUniversalPosition(universal(floor))
    if local_floor.y > LOCAL_Y_LIMIT + 1 or floor.y < run.ground.y + MIN_HEIGHT - 1 then
        log.info(("[Highwind Court] Platform #%d lands too close to an origin boundary or the ground."):format(run.candidate_id))
        load_candidate(run)
        return
    end
    run.arrival, run.gate, run.layer = floor, floor, layer
    local gate_side
    for _, offset in ipairs({{0, 2.5}, {2.5, 0}, {0, -2.5}, {-2.5, 0}}) do
        local halfway = cast_floor(run, scene, floor.x + offset[1] / 2, floor.z + offset[2] / 2, layer)
        local gate = cast_floor(run, scene, floor.x + offset[1], floor.z + offset[2], layer)
        if halfway and gate and math.abs(halfway.y - floor.y) <= 0.45
            and math.abs(gate.y - halfway.y) <= 0.45 then
            run.gate = gate
            gate_side = offset
            break
        end
    end
    local pillar = run.prefabs[PILLAR_ID]
    if gate_side and pillar and pillar:get_Ready() then
        for _, side in ipairs({-0.8, 0.8}) do
            local pos = cast_floor(run, scene, run.gate.x + side * gate_side[2],
                run.gate.z - side * gate_side[1], layer)
            if pos then
                local object = pillar:call("instantiate(via.Position)", universal(pos))
                if object then run.props[#run.props + 1] = object end
            end
        end
    end
    local record = {ground = run.ground, sky = floor}
    json.dump_file(RECOVERY, record)
    local saved = json.load_file(RECOVERY)
    assert(saved and saved.ground and saved.sky
        and distance_sq(saved.ground, record.ground) < 0.01
        and distance_sq(saved.sky, record.sky) < 0.01, "Could not save the ground return point.")
    run.phase, run.deadline = "arriving", os.time() + 4
    run.landing_local = point(local_floor.x, local_floor.y, local_floor.z)
    run.grounded_updates, run.reached_island = 0, false
    warp(player, scene, floor, run.rotation)
    report(("Checking landing %.1f m above ground on platform #%d."):format(floor.y - run.ground.y, run.candidate_id))
end

local function return_to_ground(run, player, scene, reason, try_next)
    run.phase, run.deadline, run.return_message = "returning", os.time() + 5, reason
    run.try_next, run.return_updates = try_next, 0
    marker = nil
    warp(player, scene, run.ground, run.rotation)
    report("Returning to ground.")
end

local function hold_surface(run, player, scene, transform, floor)
    local native = scene:fromUniversalPosition(universal(floor))
    transform:set_Position(Vector3f.new(native.x, native.y + 0.08, native.z))

    -- Keep DD2's recorded fall height local to the deck while guided movement is active.
    local now = os.clock()
    if now < (run.next_fall_reset or 0) then return end
    run.next_fall_reset = now + 0.15
    local fall = player:get_field("<FallInfo>k__BackingField")
    if fall then
        local position = transform:get_UniversalPosition()
        fall:resetBaseHeight(position)
        fall:set_HighestPositionOnAir(position)
        fall:resetFallHeight()
    end
end

local function movement_input(player)
    if reframework:is_drawing_ui() then return 0, 0 end
    local input = player:get_Input()
    local stick = input and input:get_DirectionL()
    local x, z = stick and stick.x or 0, stick and stick.y or 0
    if x*x + z*z < 0.04 then
        local function held(key) return reframework:is_key_down(key) and 1 or 0 end
        x, z = held(0x44) - held(0x41), held(0x57) - held(0x53)
    end
    if x == 0 and z == 0 then return 0, 0 end
    local camera = sdk.get_primary_camera()
    if not camera then return 0, 0 end
    local matrix = camera:get_WorldMatrix()
    -- Camera-relative basis, flattened onto the deck.
    local dx = matrix[0].x * x - matrix[2].x * z
    local dz = matrix[0].z * x - matrix[2].z * z
    local length = math.sqrt(dx*dx + dz*dz)
    if length < 0.001 then return 0, 0 end
    local amount = math.min(1, math.sqrt(x*x + z*z))
    return dx / length * amount, dz / length * amount
end

local function start_surface(run, player, scene, transform)
    local floor = cast_floor(run, scene, run.arrival.x, run.arrival.z, run.layer)
    if not floor or math.abs(floor.y - run.arrival.y) > MAX_SURFACE_STEP then return false end
    run.surface = floor
    run.surface_clock = os.clock()
    hold_surface(run, player, scene, transform, floor)
    run.phase = "surface"
    report(("Native footing failed on platform #%d. Guided deck movement is active."):format(run.candidate_id))
    return true
end

local function move_on_surface()
    local run = state
    if not run or run.phase ~= "surface" then return end
    local player, scene, transform = context()
    if player ~= run.owner or scene ~= run.scene then return end
    local local_floor = scene:fromUniversalPosition(universal(run.arrival))
    if not run.platform:get_Valid() or distance_sq(local_floor, run.landing_local) > 4 then
        return_to_ground(run, player, scene, "Deck moved out of range. Returned to ground.")
        return
    end
    local now = os.clock()
    local dt = math.min(0.04, math.max(0, now - run.surface_clock))
    run.surface_clock = now
    local dx, dz = movement_input(player)
    local prior = run.surface
    local floor = cast_floor(run, scene, prior.x + dx * dt * SURFACE_SPEED,
        prior.z + dz * dt * SURFACE_SPEED, run.layer)
    if not floor or math.abs(floor.y - prior.y) > MAX_SURFACE_STEP then
        return_to_ground(run, player, scene, "You left the verified deck. Returned to ground.")
        return
    end
    run.surface = floor
    hold_surface(run, player, scene, transform, floor)
end

local function building(phase)
    return phase == "loading" or phase == "spawning" or phase == "probing"
end

local function recovery(at)
    local record = json.load_file(RECOVERY)
    if type(record) ~= "table" then return end
    for _, p in ipairs({record.ground or false, record.sky or false}) do
        if type(p) ~= "table" then return end
        for _, axis in ipairs({"x", "y", "z"}) do
            local n = p[axis]
            if type(n) ~= "number" or not (math.abs(n) < 100000) then return end
        end
    end
    if distance_sq(record.sky, at) <= 45^2 and at.y > record.ground.y + 5 then
        return record.ground
    end
end

local function tick()
    if #abandoned_spawns > 0 then reap_abandoned() end
    if not command and not state then return end
    local player, scene, transform = context()
    if not player then
        if command then report("Load a living Arisen and close the in-game pause menu.") end
        command = nil
        return
    end
    if state and (state.owner ~= player or state.scene ~= scene) then
        cleanup()
        report("The game scene changed. The ground return point is available under Recover.")
    end
    local at = transform:get_UniversalPosition()
    local action = command
    command = nil
    if not state then
        if action == "start" then
            if recovery(at) then
                report("Recover to ground before starting another island.")
            else
                start(player, scene, transform)
            end
        elseif action == "recover" then
            local ground = recovery(at)
            if not ground then report("No nearby test-island return point."); return end
            state = {owner = player, scene = scene, ground = ground, props = {}, rotation = transform:get_Rotation()}
            return_to_ground(state, player, scene, "Recovered to ground.")
        end
        return
    end
    local run = state
    local phase = run.phase
    if action == "return" then
        if building(phase) then
            cleanup()
            report("Island construction canceled.")
        else
            return_to_ground(run, player, scene, "Returned to ground.")
        end
        return
    end
    if phase == "loading" then
        if os.time() > run.deadline then load_candidate(run); return end
        if not run.candidate:get_Ready() then return end
        if not request_platform(run) then load_candidate(run) end
    elseif phase == "spawning" then
        local platform = run.spawn.instance["<Instance>k__BackingField"]
        if not platform or not platform:get_Valid() then
            if os.time() > run.deadline then load_candidate(run) end
            return
        end
        run.platform, run.spawn = platform, nil
        local pillar = run.prefabs[PILLAR_ID]
        if pillar then pillar:set_Standby(true) end
        run.phase, run.deadline = "probing", os.time() + 5
        run.probe_offset, run.probe_layer = 1, 0
        report("Checking the island's collision.")
    elseif phase == "probing" then
        if os.time() > run.deadline then load_candidate(run); return end
        for _ = 1, 4 do
            local floor, layer = landing(run, scene)
            if floor then enter(run, player, scene, at, floor, layer); return end
        end
    elseif phase == "arriving" then
        local local_floor = scene:fromUniversalPosition(universal(run.arrival))
        if distance_sq(local_floor, run.landing_local) > 4 then
            return_to_ground(run, player, scene, "The world origin shifted during landing. Returned to ground.")
            return
        end
        if at.y > run.ground.y + 3 then run.reached_island = true end
        if os.time() > run.deadline or (run.reached_island and at.y < run.arrival.y - 0.35) then
            if run.reached_island and start_surface(run, player, scene, transform) then return end
            log.info(("[Highwind Court] Landing missed on #%d at y=%.2f, target y=%.2f."):format(
                run.candidate_id, at.y, run.arrival.y))
            return_to_ground(run, player, scene, "Landing didn't hold. Returned to ground.",
                run.next_id <= #PLATFORM_IDS)
            return
        end
        if distance_sq(at, run.arrival) < 4 and player:get_IsGround() then
            run.grounded_updates = run.grounded_updates + 1
            if run.grounded_updates >= STABLE_GROUND_UPDATES then
                local floor = cast_floor(run, scene, at.x, at.z, run.layer)
                if floor and math.abs(at.y - floor.y) < 0.6 then
                    run.phase = "island"
                    report("Highwind Court. Use Interact at the return gate.")
                end
            end
        else
            run.grounded_updates = 0
        end
    elseif phase == "island" or phase == "surface" then
        if phase == "island" and (not run.platform:get_Valid() or at.y < run.arrival.y - 3
            or distance_sq(at, run.arrival) > 60^2) then
            return_to_ground(run, player, scene, "Fall recovery returned you to ground.")
            return
        end
        local nearby = distance_sq(run.surface or at, run.gate) <= 2.3^2
        marker = {
            position = scene:fromUniversalPosition(universal(point(run.gate.x, run.gate.y + 0.8, run.gate.z))),
            text = nearby and "Interact: Return to ground" or "Return gate",
        }
        if nearby and NickCore and NickCore.input and NickCore.input.input_triggered("Interact") then
            return_to_ground(run, player, scene, "Returned to ground.")
        end
    elseif phase == "returning" then
        if distance_sq(at, run.ground) <= 9 and player:get_IsGround() then
            run.return_updates = run.return_updates + 1
            if not run.try_next or run.return_updates >= 12 then
                json.dump_file(RECOVERY, {active = false})
                if run.try_next then
                    report("Back on ground. Trying another platform.")
                    load_candidate(run)
                else
                    local message = run.return_message
                    cleanup()
                    report(message)
                end
                return
            end
        else
            run.return_updates = 0
        end
        if os.time() > run.deadline then
            run.phase = "recover"
            report("Return could not be confirmed. Use Return to ground to retry.")
        end
    end
end

local function guarded(update)
    local ok, err = pcall(update)
    if ok then return end
    if state and not building(state.phase) then
        local retry = state.phase == "island" or state.phase == "arriving" or state.phase == "surface"
        state.phase = "recover"
        marker = nil
        if retry then command = "return" end
    else
        cleanup()
    end
    report(tostring(err))
end

re.on_application_entry("UpdateBehavior", function() guarded(tick) end)
re.on_application_entry("LateUpdateBehavior", function() guarded(move_on_surface) end)

re.on_script_reset(function()
    pcall(function()
        if state and not building(state.phase) then
            local player, scene = context()
            if player == state.owner and scene == state.scene then
                warp(player, scene, state.ground, state.rotation)
            end
        end
    end)
    cleanup()
    pcall(reap_abandoned)
end)

re.on_frame(function()
    if marker then draw.world_text(marker.text, marker.position, 0xFFFFEDD0) end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Highwind Court") then return end
    imgui.text(status)
    if not state then
        if imgui.button("Build island and enter") then command = "start" end
        imgui.same_line()
        if imgui.button("Recover to ground") then command = "recover" end
    else
        if imgui.button(building(state.phase) and "Cancel construction" or "Return to ground") then command = "return" end
    end
    imgui.tree_pop()
end)

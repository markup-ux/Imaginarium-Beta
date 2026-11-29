local manifest = json.load_file("concept_zones/manifest.json")
if not manifest then return end
local collision = require("ConceptZones/collision")
local RECOVERY = "concept_zones/return.json"
local PLACEMENT = "concept_zones/placement.json"
local WATER_SETTINGS = "concept_zones/water.json"
local water_has_variants = manifest.maps.Main and manifest.maps.Main.water_styles
local water_styles = {"concept", "dd2"}
local water_settings = water_has_variants and json.load_file(WATER_SETTINGS)
local water_style_index = water_settings and water_settings.style == "dd2" and 2 or 1
local POS = sdk.find_type_definition("via.Position")
local scene_type = sdk.find_type_definition("via.SceneManager")
local CARRIER_ID = 115
local MESH_COMPONENT = sdk.typeof("via.render.Mesh")
local COMPOSITE_COMPONENT = sdk.typeof("via.physics.CompositeColliderSet")
local IDENTITY = Quaternion.identity()
local CHUNK_TIMEOUT = 20
local WATER_ANIMATION_INTERVAL = 1 / 30
local water_atlases = {}
local FLOOR_LAYERS = {0, 21, 25, 31}
local MOTION_COMPONENT = sdk.typeof("via.motion.Motion")
local CHARACTER_MANIFEST = json.load_file("concept_zones/characters.json")
local preview_characters = CHARACTER_MANIFEST ~= nil
local project_placements = 0
for _, map in pairs(manifest.maps) do
    project_placements = project_placements + (map.source_mesh_placements or 0)
end
local status = "Stand on level outdoor ground before choosing a zone."
local run, request
local report_sequence = 0

local function point(x, y, z)
    return {x = x, y = y, z = z}
end

local function universal(position)
    local p = ValueType.new(POS)
    p.x, p.y, p.z = position.x, position.y, position.z
    return p
end

local function world(scene, position)
    return scene:fromUniversalPosition(universal(position))
end

local function announce(message)
    status = message
    log.info("[Concept Zones] " .. message)
end

local function context()
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    local player = cm and cm:get_ManualPlayer()
    if not player or not player:get_Valid() or player:get_IsDead() then return end
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), scene_type, "get_CurrentScene")
    local gui = sdk.get_managed_singleton("app.GuiManager")
    return player, scene, player:get_GameObject():get_Transform(), gui and gui:isPausedGUI()
end

local function save_load_report(force)
    if not run or not run.report_path then return end
    local now = os.time()
    if not force and (not run.report_dirty or now < (run.next_report or 0)) then return end
    run.next_report = now + 2
    local items = {}
    for _, model in ipairs(run.models) do
        items[#items + 1] = {
            part = model.part, mesh = model.geometry_path, material = model.material_path,
            actor_component = model.character and model.character.name,
            character_position = model.character and model.character.position,
            bounds = run.part_bounds[model.part], requested_near = model.requested_near,
            geometry = model.geometry_state, material_state = model.material_state,
            mesh_error = model.mesh_error, material_error = model.material_error,
            requested_water_material = model.requested_water_material,
            water_animation = model.water_animation, pillar_lighting = model.pillar_lighting,
            retry_mesh = model.replacement and model.replacement.geometry_path,
            retry_material = model.replacement and model.replacement.material_path,
        }
    end
    for _, part in ipairs(run.queue or {}) do
        items[#items + 1] = {
            part = part.path, bounds = part.bounds, geometry = "queued",
            actor_component = part.character and part.character.name,
            character_position = part.character and part.character.position,
        }
    end
    local foliage = run.map.foliage
    local report = {
        version = 1, time = now, map = run.entry.map, zone = run.entry.name, phase = run.phase,
        map_origin_dd2 = run.base, water_style = run.water_style, world_clearance = run.isolation,
        samples = run.placements, manual_samples = run.manual_samples,
        source_mesh_placements = run.map.source_mesh_placements,
        render_item_count = run.part_count, items = items, error = run.load_error,
        foliage = foliage and {
            placements = foliage.placements, zero_scale = run.foliage_layout and run.foliage_layout.zero_scale or 0,
            ready_nearby_chunks = run.foliage_ready, queued_nearby_chunks = run.stream_queue and #run.stream_queue,
            state = run.foliage_layout and "streaming" or "unavailable",
        },
    }
    local ok, err = pcall(function()
        json.dump_file(run.report_path, report)
        if not run.report_linked then
            json.dump_file("concept_zones/load_latest.json", {file = run.report_path})
            run.report_linked = true
        end
    end)
    if ok then
        run.report_dirty = false
    else
        log.error("[Concept Zones] Could not save mesh report: " .. tostring(err))
    end
end

local function draw_render_model(model, visible)
    model.object:set_DrawSelf(visible)
    if model.renderer_object and model.renderer_object ~= model.object then
        model.renderer_object:set_DrawSelf(visible)
    end
end

local function destroy_pillar_lights(model)
    for _, light in ipairs(model.pillar_lights or {}) do
        pcall(function()
            if light.object:get_Valid() then light.object:destroy(light.object) end
        end)
    end
    model.pillar_lights = nil
end

local function destroy_render_model(model)
    destroy_pillar_lights(model)
    if model.object and model.object:get_Valid() then
        draw_render_model(model, false)
        model.object:destroy(model.object)
    end
end

local function close()
    if not run then return end
    save_load_report(true)
    if run.floor_object and run.floor_object:get_Valid() then
        pcall(function() run.floor_object:destroy(run.floor_object) end)
    end
    for _, model in ipairs(run.models) do
        pcall(destroy_render_model, model)
        if model.replacement then pcall(destroy_render_model, model.replacement) end
    end
    if run.collider then run.collider.file:close() end
    run = nil
end

local function warp(player, transform, scene, destination)
    local local_position = world(scene, destination)
    local position = Vector3f.new(local_position.x, local_position.y + 0.12, local_position.z)
    local field = sdk.find_type_definition("app.CharacterWarpOption"):get_field("ResetPosRotContext")
    local option = assert(field and field:get_data(nil), "DD2's character warp option is unavailable.")
    player:call("warp(via.vec3, via.Quaternion, app.CharacterWarpOption)", position, transform:get_Rotation(), option)
    transform:set_Position(position)
end

local function return_ground(player, transform, scene, ground)
    warp(player, transform, scene, ground)
    close()
    json.dump_file(RECOVERY, {active = false})
    announce("Returned to ground.")
end

local function carrier_prefab()
    local manager = assert(sdk.get_managed_singleton("app.GenerateManager"), "Gimmick catalog unavailable.")
    local catalog = manager._CatalogCtrl._GimmickCatalog["<MergedCatalog>k__BackingField"]
    for _, entry in pairs(catalog._entries) do
        if entry.key == CARRIER_ID then
            local prefab = assert(entry.value._Item._Item, "Render carrier prefab unavailable.")
            prefab:set_Standby(true)
            return prefab
        end
    end
    error("DD2's rock platform prefab is unavailable.")
end

local function render_holder(resource_name, path, namespace)
    local name = (namespace or "via.render.") .. resource_name
    local resource = assert(sdk.create_resource(name, path), "Cannot open " .. path):add_ref()
    return assert(resource:create_holder(name .. "Holder")):add_ref()
end

local function open_render_resources(part, character, position)
    local bounds = run.part_bounds[part]
    local water_meshes = bounds and bounds.water_meshes
    local geometry_path = (water_meshes and water_meshes[run.water_style]) or (bounds and bounds.mesh_path) or part .. ".mesh"
    local variants = bounds and bounds.water_materials
    local water_path = variants and variants[run.water_style]
    local water_fallbacks = bounds and bounds.water_fallbacks
    local material_path = water_path
        or (bounds and bounds.material_path) or part .. ".mdf2"
    local model = {
        part = part, geometry_path = geometry_path, material_path = material_path, water_path = water_path,
        requested_water_material = water_path,
        water_fallback = water_fallbacks and water_fallbacks[run.water_style], character = character,
        geometry_state = "opening", material_state = "unrequested",
        requested_near = point(position.x - run.base.x, position.y - run.base.y, position.z - run.base.z),
    }
    run.models[#run.models + 1] = model
    run.report_dirty = true
    log.info("[Concept Zones] Opening mesh " .. geometry_path)
    model.geometry = render_holder("MeshResource", geometry_path)
    log.info("[Concept Zones] Opening material " .. material_path)
    model.material = render_holder("MeshMaterialResource", material_path)
    model.material_state = "pending"
    return model
end

local function model_position(model, scene)
    local origin = run.base
    local p = model.character and model.character.position
    if p then origin = point(origin.x + p[1], origin.y + p[2], origin.z + p[3]) end
    return world(scene, origin)
end

local function character_motion(model)
    local path = model.character.motion
    if not path then return end
    local renderer = model.renderer_object
    local motion = renderer:call("getComponent(System.Type)", MOTION_COMPONENT)
        or renderer:call("createComponent(System.Type)", MOTION_COMPONENT)
    assert(motion, "Could not create the character motion component.")
    local layer = motion:getLayer(0)
    assert(layer, "No motion layer is ready on the imported rig.")
    local resource = render_holder("MotionListResource", path, "via.motion.")
    local bank = assert(sdk.create_instance("via.motion.DynamicMotionBank")):add_ref()
    local index = motion:getDynamicMotionBankCount()
    local bank_id = 7800 + index
    bank:set_MotionList(resource)
    bank:set_OverwriteBankID(true)
    bank:set_BankID(bank_id)
    motion:setDynamicMotionBankCount(index + 1)
    motion:setDynamicMotionBank(index, bank)
    layer:call("changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)",
        bank_id, model.character.clip, 0.0, 0.0, 1, 1)
    model.motion_holder, model.motion_bank = resource, bank
    log.info("[Concept Zones] Requested character animation " .. model.character.name)
end

local function bind_carrier(model, scene)
    local transforms = {model.object:get_Transform()}
    local renderer
    for i = 1, 64 do
        local transform = transforms[i]
        if not transform then break end
        local object = transform:get_GameObject()
        -- Imported collision is queried separately. The original stock rock has no role in traversal.
        for _, name in ipairs({"via.physics.Colliders", "via.physics.ColliderSet",
            "via.physics.ColliderGroupSet", "via.dynamics.RigidBodySet"}) do
            local kind = sdk.typeof(name)
            if kind then
                local body = object:call("getComponent(System.Type)", kind)
                if body then body:set_Enabled(false) end
            end
        end
        local component = object:call("getComponent(System.Type)", MESH_COMPONENT)
        if component then
            if not renderer then
                renderer, model.transform = component, transform
                model.renderer_object = object
                object:set_DrawSelf(false)
            else
                object:set_DrawSelf(false)
            end
        end
        local child = transform:call("get_Child")
        while child and #transforms < 64 do
            transforms[#transforms + 1] = child
            child = child:call("get_Next")
        end
    end
    model.component = assert(renderer, "The DD2 prefab has no mesh renderer.")
    assert(model.geometry:get_ResourcePath() and model.material:get_ResourcePath(), "DD2 mesh resources did not open.")
    local anchor = model_position(model, scene)
    model.transform:set_Position(Vector3f.new(anchor.x, anchor.y, anchor.z))
    local rotation = model.character and model.character.rotation
    model.transform:set_Rotation(rotation and Quaternion.new(table.unpack(rotation)) or IDENTITY)
    local scale = model.character and model.character.scale
    model.transform:set_LocalScale(scale and Vector3f.new(table.unpack(scale)) or Vector3f.new(1, 1, 1))
    log.info("[Concept Zones] Attaching render part to stock prefab " .. model.part)
    model.component:call("setMesh", model.geometry)
    model.component:call("set_Material", model.material)
end

local function position_pillar_lights(model, origin)
    for _, light in ipairs(model.pillar_lights or {}) do
        local p = light.position
        light.object:get_Transform():set_Position(Vector3f.new(origin.x + p.x, origin.y + p.y, origin.z + p.z))
    end
end

local function position_models(scene)
    local p = world(scene, run.base)
    local prior = run.model_origin
    if prior and prior.x == p.x and prior.y == p.y and prior.z == p.z then return end
    local v = Vector3f.new(p.x, p.y, p.z)
    for _, model in ipairs(run.models) do
        if model.transform then
            if model.character then
                local position = model_position(model, scene)
                model.transform:set_Position(Vector3f.new(position.x, position.y, position.z))
            else
                model.transform:set_Position(v)
            end
        end
        if model.pillar_lights then position_pillar_lights(model, p) end
    end
    run.model_origin = point(p.x, p.y, p.z)
end

local function floor_contacts(scene, layer, owner)
    local contacts = 0
    for _, sample in ipairs(run.floor_samples) do
        local p = world(scene, sample)
        local top = Vector3f.new(p.x, p.y + 0.7, p.z)
        local bottom = Vector3f.new(p.x, p.y - 0.7, p.z)
        for _, hit in ipairs(run.cast_ray(top, bottom, layer, 0)) do
            if hit[2] and math.abs(hit[2].y - p.y) <= 0.2
                and (not owner or not hit[1] or hit[1] == owner) then
                contacts = contacts + 1
                break
            end
        end
    end
    return contacts
end

local function prefab_state(prefab)
    local path_ok, path = pcall(function() return prefab:get_ResourcePath() end)
    local exists_ok, exists = pcall(function() return prefab:get_Exist() end)
    return path_ok and type(path) == "string" and path or "", exists_ok and exists == true
end

local function load_native_prefab(path, kind)
    local prefab = assert(sdk.create_instance("via.Prefab"), "DD2 could not allocate a " .. kind .. " prefab."):add_ref()
    local setter = prefab:get_type_definition():get_method("set_Path(System.String)")
    local route = "prefab path setter"
    if setter then pcall(setter.call, setter, prefab, path) end
    local bound_path, exists = prefab_state(prefab)
    if bound_path == "" and not exists and MethodLibrary and MethodLibrary.prefab_set_path then
        route = "MethodLibrary"
        pcall(MethodLibrary.prefab_set_path, prefab, sdk.create_managed_string(path))
        bound_path, exists = prefab_state(prefab)
    end
    if bound_path == "" and not exists then
        local ok, resource = pcall(sdk.create_resource, "via.PrefabResource", path)
        if ok and resource then
            run[kind .. "_resource"] = resource:add_ref()
            local holder = run[kind .. "_resource"]:create_holder("via.Prefab")
            if holder and holder:get_type_definition():is_a("via.Prefab") then
                prefab = holder:add_ref()
                route = "prefab resource"
                bound_path, exists = prefab_state(prefab)
            end
        end
    end
    log.info(("[Concept Zones] Native %s requested via %s. Path=%s, exists=%s"):format(
        kind, route, bound_path ~= "" and bound_path or "(empty)", tostring(exists)))
    assert(bound_path ~= "" or exists,
        "DD2 could not resolve the " .. kind .. " prefab. The Concept Zones PAK mounts when DD2 starts.")
    prefab:set_Standby(true)
    return prefab
end

local function place_above_world(scene)
    local bounds = collision.bounds(run.collider)
    local highest, samples = run.ground.y, 0
    local function sample(x, z)
        local top = world(scene, point(run.base.x + x, run.ground.y + 900, run.base.z + z))
        local bottom = world(scene, point(run.base.x + x, run.ground.y - 60, run.base.z + z))
        for _, hit in ipairs(run.cast_ray(Vector3f.new(top.x, top.y, top.z),
            Vector3f.new(bottom.x, bottom.y, bottom.z), 0, 0)) do
            if hit[2] then
                local native = scene:toUniversalPosition(hit[2])
                highest = math.max(highest, native.y)
            end
        end
        samples = samples + 1
    end
    sample(run.foot.x, run.foot.z)
    for _, dx in ipairs({-96, 0, 96}) do
        for _, dz in ipairs({-96, 0, 96}) do
            if dx ~= 0 or dz ~= 0 then sample(run.foot.x + dx, run.foot.z + dz) end
        end
    end
    for column = 0, 4 do
        for row = 0, 4 do
            sample(bounds.min_x + (bounds.max_x - bounds.min_x) * column / 4,
                   bounds.min_z + (bounds.max_z - bounds.min_z) * row / 4)
        end
    end
    local floor_min = math.max(run.ground.y + 350, highest + 120)
    run.base.y = floor_min - bounds.min_y
    run.isolation = {world_columns = samples, highest_world_contact_y = highest, imported_collision_min_y = floor_min}
    run.report_dirty = true
    log.info(("[Concept Zones] World clearance checked at %d columns. Highest contact y=%.2f; imported collision starts at y=%.2f."):format(
        samples, highest, floor_min))
end

local function prepare_floor(scene)
    local shared = require("_SharedCore/Functions")
    run.cast_ray = assert(shared.cast_ray, "DD2's native floor query is unavailable.")
    place_above_world(scene)
    local path = assert(run.map.floor_prefab, "The native floor prefab is missing from the installed manifest.")
    run.floor_samples = {}
    for _, offset in ipairs({{0, 0}, {0.35, 0}, {-0.35, 0}, {0, 0.35}, {0, -0.35}}) do
        local x, z = run.foot.x + offset[1], run.foot.z + offset[2]
        local y = assert(collision.floor(run.collider, x, z, run.foot.y - 0.35, run.foot.y + 0.35),
            "The entry needs a flat area for the native footing check.")
        run.floor_samples[#run.floor_samples + 1] =
            point(run.base.x + x, run.base.y + y, run.base.z + z)
    end
    run.floor_layers = {}
    for _, layer in ipairs(FLOOR_LAYERS) do
        if floor_contacts(scene, layer) == 0 then run.floor_layers[#run.floor_layers + 1] = layer end
    end
    assert(#run.floor_layers > 0, "The preview overlaps existing DD2 collision. Choose a different starting spot.")

    run.floor_prefab, run.floor_deadline = load_native_prefab(path, "floor"), os.time() + CHUNK_TIMEOUT
end

local function poll_floor(scene)
    if not run.floor_object then
        if not run.floor_prefab:get_Ready() then
            if os.time() > run.floor_deadline then
                local path, exists = prefab_state(run.floor_prefab)
                error(("Native floor prefab timed out (path: %s, exists: %s)."):format(
                    path ~= "" and path or "unresolved", tostring(exists)), 0)
            end
            return false
        end
        run.floor_object = assert(run.floor_prefab:call("instantiate(via.Position)", universal(run.base)),
            "DD2 could not instantiate the floor prefab.")
        local component = COMPOSITE_COMPONENT and run.floor_object:call("getComponent(System.Type)", COMPOSITE_COMPONENT)
        assert(component, "The floor prefab lacks its native collision component.")
        assert(component:get_Enabled(), "The imported floor's native collision component is disabled.")
        run.floor_deadline = os.time() + 5
        return false
    end
    if os.clock() < (run.next_floor_query or 0) then return false end
    run.next_floor_query = os.clock() + 0.25
    for _, layer in ipairs(run.floor_layers) do
        if floor_contacts(scene, layer, run.floor_object) == #run.floor_samples then
            run.floor_layer = layer
            log.info("[Concept Zones] Verified five native floor contacts on layer " .. layer)
            return true
        end
    end
    if os.time() > run.floor_deadline then error("DD2 did not detect the imported floor. You stayed on the ground.", 0) end
    return false
end

local function begin(entry, player, scene, transform)
    assert(player:get_IsGround(), "Stand on solid ground before entering.")
    local map = manifest.maps[entry.map]
    local origin = transform:get_UniversalPosition()
    run = {
        entry = entry, map = map, player = player, scene = scene,
        water_style = water_styles[water_style_index],
        ground = point(origin.x, origin.y, origin.z), models = {},
        phase = "floor", placements = {}, manual_samples = {}, part_bounds = {},
        material_waiters = {}, geometry_count = 0,
        water_animation_models = {}, water_animation_time = 0,
    }
    run.collider = collision.open("$natives/stm/" .. map.collision)
    local floor = collision.floor(run.collider, entry.x, entry.z, entry.y - 0.2, entry.y + 0.2)
    assert(floor, "The selected zone entry has no verified footing.")
    run.foot = point(entry.x, floor, entry.z)
    run.base = point(origin.x - entry.x, origin.y, origin.z - entry.z)
    run.queue = {}
    for _, part in ipairs(map.parts) do
        if type(part) == "string" then
            run.queue[#run.queue + 1] = {path = part}
        elseif not part.water_style or part.water_style == run.water_style then
            run.queue[#run.queue + 1] = {path = part.path, bounds = part}
            run.part_bounds[part.path] = part
        end
    end
    local environment_parts = #run.queue
    assert(environment_parts > 0, "There are no render chunks for that entry.")
    if preview_characters and CHARACTER_MANIFEST and entry.map == "Main" then
        for _, model in ipairs(CHARACTER_MANIFEST.models) do
            run.queue[#run.queue + 1] = {path = model.path, character = model}
        end
    end
    run.part_count = #run.queue
    if map.foliage and map.foliage.stream_layout then
        run.foliage_layout = json.load_file(map.foliage.stream_layout)
        run.stream_queue, run.foliage_active, run.foliage_ready = {}, {}, 0
    end
    report_sequence = report_sequence + 1
    run.report_path = ("concept_zones/load_%s_%d_%d.json"):format(entry.map, os.time(), report_sequence)
    save_load_report(true)
    log.info(("[Concept Zones] %s scheduled all %d environment chunks and %d character components."):format(
        entry.name, environment_parts, run.part_count - environment_parts))
    prepare_floor(scene)
    announce("Checking native collision for " .. entry.name)
end

local function to_world(p)
    return point(run.base.x + p.x, run.base.y + p.y, run.base.z + p.z)
end

local function horizontal_distance_squared(p, bounds, character)
    if bounds then
        local dx = math.max(bounds.min_x - p.x, 0, p.x - bounds.max_x)
        local dz = math.max(bounds.min_z - p.z, 0, p.z - bounds.max_z)
        return dx * dx + dz * dz
    end
    if character and character.position then
        local dx, dz = character.position[1] - p.x, character.position[3] - p.z
        return dx * dx + dz * dz
    end
end

local function map_position(position)
    return point(position.x - run.base.x, position.y - run.base.y, position.z - run.base.z)
end

local function next_render_part(position)
    local p = map_position(position)
    local nearest, nearest_distance
    for index, part in ipairs(run.queue) do
        local distance = horizontal_distance_squared(p, part.bounds, part.character) or 0
        if not nearest or distance < nearest_distance then
            nearest, nearest_distance = index, distance
        end
    end
    if nearest then return table.remove(run.queue, nearest) end
end

local function nearest_render_items(p)
    local nearby = {}
    for _, part in ipairs(run.queue) do
        local distance = horizontal_distance_squared(p, part.bounds, part.character)
        if distance then
            nearby[#nearby + 1] = {
                part = part.path, actor_component = part.character and part.character.name,
                distance_m = math.sqrt(distance), geometry = "queued",
            }
        end
    end
    for _, model in ipairs(run.models) do
        local distance = horizontal_distance_squared(p, run.part_bounds[model.part], model.character)
        if distance then
            nearby[#nearby + 1] = {
                part = model.part, actor_component = model.character and model.character.name,
                distance_m = math.sqrt(distance), geometry = model.geometry_state,
                material_state = model.material_state, mesh = model.geometry_path, material = model.material_path,
                requested_water_material = model.requested_water_material,
                water_animation = model.water_animation,
            }
        end
    end
    table.sort(nearby, function(a, b)
        if a.distance_m == b.distance_m then return a.part < b.part end
        return a.distance_m < b.distance_m
    end)
    for index = #nearby, 16, -1 do nearby[index] = nil end
    return nearby
end

local function capture_placement(reason, scene, player, transform)
    local function coordinates(p)
        return {
            world = point(p.x, p.y, p.z),
            map = point(p.x - run.base.x, p.y - run.base.y, p.z - run.base.z),
        }
    end
    local ok, message = pcall(function()
        local player_position = transform:get_UniversalPosition()
        local report = {
            time = os.time(), phase = run.phase, origin = run.base, expected_entry = coordinates(to_world(run.foot)),
            player = coordinates(player_position), grounded = player:get_IsGround(), native_layer = run.floor_layer,
            collider = coordinates(run.floor_object:get_Transform():get_UniversalPosition()),
            native_hits = {}, nearby_meshes = {}, world_clearance = run.isolation,
        }
        local camera = sdk.get_primary_camera()
        if camera then
            local row = camera:get_WorldMatrix()[3]
            report.camera = coordinates(scene:toUniversalPosition(Vector3f.new(row.x, row.y, row.z)))
        end
        local p = world(scene, player_position)
        local top, bottom = Vector3f.new(p.x, p.y + 4, p.z), Vector3f.new(p.x, p.y - 8, p.z)
        for _, hit in ipairs(run.cast_ray(top, bottom, run.floor_layer, 0)) do
            if hit[2] then
                local sample = coordinates(scene:toUniversalPosition(hit[2]))
                if hit[1] then sample.belongs_to_floor = hit[1] == run.floor_object end
                report.native_hits[#report.native_hits + 1] = sample
            end
        end
        local x, y, z = report.player.map.x, report.player.map.y, report.player.map.z
        report.exported_floor_below = collision.floor(run.collider, x, z, y - 8, y + 0.15)
        report.exported_floor_above = collision.floor(run.collider, x, z, y + 0.15, y + 4)
        for _, model in ipairs(run.models) do
            local bounds = run.part_bounds[model.part]
            if model.transform and bounds and x >= bounds.min_x - 2 and x <= bounds.max_x + 2
                and z >= bounds.min_z - 2 and z <= bounds.max_z + 2 then
                local up = model.transform:get_WorldMatrix()[1]
                report.nearby_meshes[#report.nearby_meshes + 1] = {
                    part = model.part, origin = coordinates(model.transform:get_UniversalPosition()),
                    up = point(up.x, up.y, up.z),
                }
            end
        end
        report.nearest_render_items = nearest_render_items(report.player.map)
        run.placements[reason] = report
        if reason == "manual" then run.manual_samples[#run.manual_samples + 1] = report end
        json.dump_file(PLACEMENT, {zone = run.entry.name, map = run.entry.map, samples = run.placements})
        save_load_report(true)
        log.info("[Concept Zones] Captured placement at " .. reason)
    end)
    if not ok then log.info("[Concept Zones] Placement capture failed: " .. tostring(message)) end
end

local function enter(player, scene, transform)
    json.dump_file(RECOVERY, {active = true, ground = run.ground})
    local saved = json.load_file(RECOVERY)
    assert(saved and saved.active, "Could not save the return point.")
    run.entered, run.phase = true, "landing"
    run.ground_frames, run.arrival_deadline = 0, os.time() + 3
    warp(player, transform, scene, to_world(run.foot))
    announce("Checking DD2 footing in " .. run.entry.name)
end

local function walk(scene, player, transform)
    local actual = transform:get_UniversalPosition()
    local foot = run.foot
    if run.phase == "landing" then
        local height_delta = actual.y - (run.base.y + foot.y)
        local grounded = player:get_IsGround()
        local landed = math.abs(height_delta) < 0.45 and grounded
        run.ground_frames = landed and run.ground_frames + 1 or 0
        if run.ground_frames >= 4 then
            run.last_ground = point(actual.x, actual.y, actual.z)
            run.prefab = carrier_prefab()
            run.phase = "rendering"
            capture_placement("arrival", scene, player, transform)
            announce("DD2 confirmed native footing. Loading " .. run.entry.name)
        elseif os.time() > run.arrival_deadline or height_delta < -1.5 then
            log.info(("[Concept Zones] Landing rejected at %+.2f m relative to the floor. DD2 grounded=%s."):format(
                height_delta, tostring(grounded)))
            return_ground(player, transform, scene, run.ground)
            announce("DD2 could not stand on the imported floor. Returned to ground.")
        end
        return
    end
    local x, z = actual.x - run.base.x, actual.z - run.base.z
    local y = actual.y - run.base.y
    local now = os.clock()
    local safe = run.last_ground
    if player:get_IsGround() then
        run.fall_reported = false
        run.recovery_until = nil
        if now >= (run.next_checkpoint or 0) then
            run.next_checkpoint = now + 0.25
            if collision.floor(run.collider, x, z, y - 0.4, y + 0.2) then
                run.last_ground = point(actual.x, actual.y, actual.z)
            end
        end
    elseif actual.y < safe.y - 1.2 then
        if not run.fall_reported then
            run.fall_reported = true
            local floor = collision.floor(run.collider, x, z, y + 0.15, safe.y - run.base.y + 0.2)
            log.info(("[Concept Zones] Fall in %s at map coordinates x=%.2f y=%.2f z=%.2f. Floor above: %s."):format(
                run.entry.name, x, y, z, floor and ("%.2f"):format(floor) or "none"))
        end
        if actual.y < safe.y - 3.5 and not collision.floor(run.collider, x, z, y - 2, y + 0.12) then
            if run.recovery_until then
                if now < run.recovery_until then return end
                return_ground(player, transform, scene, run.ground)
                announce("The last solid spot could not be reached. Returned to ground.")
                return
            end
            run.recovery_until = now + 1
            warp(player, transform, scene, safe)
            announce("Returned to the last solid spot in " .. run.entry.name .. ".")
        end
    end
end

local function render_status()
    local details = ("DD2 render items ready: %d/%d"):format(run.geometry_count, run.part_count)
    if run.failed_geometry then
        details = details .. (" | %d render items failed"):format(run.failed_geometry)
    end
    if #run.material_waiters > 0 then
        details = details .. (" | %d materials pending"):format(#run.material_waiters)
    end
    if run.foliage_layout then
        details = details .. (" | %d nearby foliage chunks ready"):format(run.foliage_ready)
        if #run.stream_queue > 0 then details = details .. (" (%d queued)"):format(#run.stream_queue) end
    elseif run.map.foliage then
        details = details .. " | foliage not available"
    end
    local title = run.phase == "walking" and (run.entry.name .. " | DD2 footing confirmed")
        or ("Loading " .. run.entry.name)
    return title .. "\n" .. details
end

local function water_atlas(name)
    if not water_atlases[name] then
        local atlas = json.load_file("concept_zones/" .. name .. ".json")
        assert(atlas and atlas.fps > 0 and #atlas.offsets >= 2 and #atlas.scale == 2,
            "Missing or invalid water atlas " .. name)
        if atlas.offset_parameters then
            assert(#atlas.offset_parameters == 2, "Water atlas offset parameters missing")
            atlas.frames = atlas.offsets
        else
            atlas.frames = {}
            for index, offset in ipairs(atlas.offsets) do
                atlas.frames[index] = Vector4f.new(atlas.scale[1], atlas.scale[2], offset[1], offset[2])
            end
        end
        water_atlases[name] = atlas
    end
    return water_atlases[name]
end

local function bind_water_animation(model, expected_slots)
    local component = model.component
    local bindings, bound_slots = {}, {}
    for slot = 0, component:get_MaterialNum() - 1 do
        local name = component:getMaterialName(slot)
        local atlas_name = expected_slots[name]
        if atlas_name then
            local atlas = water_atlas(atlas_name)
            local variables, found = {}, {}
            local required = {}
            if atlas.offset_parameters then
                for axis, parameter in ipairs(atlas.offset_parameters) do
                    required[parameter] = axis
                end
            else
                required.UvScaleOffset_Map1 = true
                if atlas.channels.emissive then required.EmissionMap_ScaleOffset = true end
            end
            for variable = 0, component:getMaterialVariableNum(slot) - 1 do
                local parameter = component:getMaterialVariableName(slot, variable)
                if required[parameter] then
                    variables[#variables + 1] = {index = variable, axis = required[parameter]}
                    found[parameter] = true
                end
            end
            for parameter in pairs(required) do
                assert(found[parameter], "Missing " .. parameter .. " on " .. name)
            end
            bindings[#bindings + 1] = {slot = slot, variables = variables, atlas = atlas, frame = 1}
            bound_slots[name] = atlas_name
        end
    end
    for name in pairs(expected_slots) do
        assert(bound_slots[name], "Missing water material slot " .. name)
    end
    model.water_animation = {state = "bound", slots = bound_slots}
    model.water_animation_bindings = bindings
    run.water_animation_models[#run.water_animation_models + 1] = model
end

local function add_pillar_lighting(model, glow)
    local point_light = assert(sdk.typeof("via.render.PointLight"), "DD2 point light type unavailable")
    local create_object = assert(sdk.find_type_definition("via.GameObject"):get_method(
        "create(System.String, via.Folder)"), "DD2 light object factory unavailable")
    local color = Vector3f.new(table.unpack(glow.color))
    local origin = world(run.scene, run.base)
    model.pillar_lights = {}
    for index, position in ipairs(glow.lights) do
        local object = assert(create_object:call(nil, "Concept " .. glow.actor .. " glow " .. index, 0),
            "DD2 could not create a glow object"):add_ref()
        model.pillar_lights[#model.pillar_lights + 1] = {object = object, position = position}
        object:call(".ctor")
        object:get_Transform():set_Position(Vector3f.new(origin.x + position.x, origin.y + position.y, origin.z + position.z))
        local light = assert(object:call("createComponent(System.Type)", point_light), "DD2 could not create a glow light")
        light:call("set_ShadowEnable", false)
        light:call("set_BlackBodyRadiation", false)
        light:call("set_VolumetricScatteringIntensity", 0.0)
        light:call("set_ReferenceEffectiveRange", glow.range_m)
        light:call("set_Color", color)
        light:call("set_Intensity", glow.intensity)
    end
end

local function enable_pillar_lighting(model)
    local part = run.part_bounds[model.part]
    local glow = part and part.pillar_glow
    if not glow or not model.water_animation.slots[glow.slot] then return end
    local ok, err = pcall(add_pillar_lighting, model, glow)
    if ok then
        model.pillar_lighting = {state = "ready", actor = glow.actor, lights = #model.pillar_lights}
        log.info("[Concept Zones] Local glow lighting ready for " .. glow.actor)
    else
        destroy_pillar_lights(model)
        model.pillar_lighting = {state = "failed", actor = glow.actor, error = tostring(err)}
        log.error("[Concept Zones] Local glow lighting failed for " .. glow.actor .. " | " .. tostring(err))
    end
end

local function fail_water_animation(model, err)
    if model.pillar_lights then
        destroy_pillar_lights(model)
        model.pillar_lighting.state = "stopped"
    end
    local animation = model.water_animation or {}
    animation.state, animation.error = "failed", tostring(err)
    model.water_animation = animation
    run.report_dirty = true
    log.error("[Concept Zones] Water animation failed: " .. model.part .. " | " .. animation.error)
end

local function apply_water_frames(model, elapsed)
    local changed = false
    for _, binding in ipairs(model.water_animation_bindings) do
        local atlas = binding.atlas
        local index = math.floor(elapsed * atlas.fps) % #atlas.frames + 1
        if binding.frame ~= index then
            for _, variable in ipairs(binding.variables) do
                local frame = atlas.frames[index]
                local applied
                if atlas.offset_parameters then
                    applied = model.component:setMaterialFloat(binding.slot, variable.index, frame[variable.axis])
                else
                    applied = model.component:setMaterialFloat4(binding.slot, variable.index, frame)
                end
                assert(applied ~= false, "DD2 rejected water atlas UVs for slot " .. binding.slot)
            end
            binding.frame = index
            changed = true
        end
    end
    return changed
end

local function update_water_animation()
    local models = run.water_animation_models
    if #models == 0 then return end
    local now = os.clock()
    local elapsed = now - (run.water_animation_tick or now)
    if run.water_animation_tick and elapsed < WATER_ANIMATION_INTERVAL then return end
    run.water_animation_tick = now
    run.water_animation_time = run.water_animation_time + math.min(elapsed, 0.1)
    for i = #models, 1, -1 do
        local model = models[i]
        local ok, changed = pcall(apply_water_frames, model, run.water_animation_time)
        if not ok then
            fail_water_animation(model, changed)
            table.remove(models, i)
        elseif changed and model.water_animation.state == "bound" then
            model.water_animation.state = "running"
            run.report_dirty = true
            log.info("[Concept Zones] Water atlas animation running: " .. model.part .. " | " .. model.material_path)
            enable_pillar_lighting(model)
        end
    end
end

local function finish_material(model)
    model.material_state = "ready"
    run.report_dirty = true
    if model.character then
        local ok, err = pcall(character_motion, model)
        if not ok then
            log.error("[Concept Zones] Character animation unavailable: " .. model.character.name .. " | " .. tostring(err))
        end
    end
    local bounds = run.part_bounds[model.part]
    if bounds and bounds.water_animations then
        local expected_slots = bounds.water_animations[model.material_path]
        if expected_slots then
            local ok, err = pcall(bind_water_animation, model, expected_slots)
            if not ok then fail_water_animation(model, err) end
        elseif (bounds.water_fallbacks and bounds.water_fallbacks[run.water_style] == model.material_path)
            or (bounds.base_water_materials and bounds.base_water_materials[run.water_style] == model.material_path) then
            model.water_animation = {state = "fallback"}
            log.info("[Concept Zones] Using water animation fallback: " .. model.material_path)
        elseif run.water_style == "concept" then
            fail_water_animation(model, "Active material has no water atlas binding: " .. model.material_path)
        end
    end
    log.info("[Concept Zones] Ready " .. model.part)
end

local function base_render_pair(model)
    local bounds = run.part_bounds[model.part]
    local base_meshes = bounds and bounds.base_water_meshes
    local mesh = (base_meshes and base_meshes[run.water_style]) or model.part .. ".mesh"
    local base_water = bounds and bounds.base_water_materials
    local material = (base_water and base_water[run.water_style]) or (bounds and bounds.base_material_path)
    if not material and bounds and not bounds.mesh_path then material = bounds.material_path end
    return mesh, material or model.part .. ".mdf2"
end

local function retry_material(model, now)
    if now < model.material_deadline or model.reported_timeout then return end
    local bounds = run.part_bounds[model.part]
    local path = model.water_fallback or (model.water_path and bounds.material_path)
    model.water_path, model.water_fallback = nil, nil
    if path and path ~= model.material_path then
        local material = render_holder("MeshMaterialResource", path)
        model.component:call("set_Material", material)
        model.material, model.material_path = material, path
        model.material_deadline = now + 8
        run.report_dirty = true
        log.info("[Concept Zones] Trying water fallback " .. path)
        return
    end
    local mesh, material = base_render_pair(model)
    local replacement = {
        part = model.part, character = model.character, geometry_path = mesh, material_path = material,
        geometry = render_holder("MeshResource", mesh), material = render_holder("MeshMaterialResource", material),
        deadline = now + CHUNK_TIMEOUT,
    }
    model.replacement = replacement
    replacement.object = assert(run.prefab:call("instantiate(via.Position)", universal(run.base)),
        "Could not create the replacement renderer.")
    replacement.object:set_DrawSelf(false)
    model.material_state = "retrying"
    run.report_dirty = true
    log.info("[Concept Zones] Retrying with a fresh renderer: " .. mesh .. " + " .. material)
end

local function poll_material_model(model, scene, now)
    local replacement = model.replacement
    if replacement then
        if not replacement.component then
            bind_carrier(replacement, scene)
            draw_render_model(model, false)
            draw_render_model(replacement, true)
        elseif replacement.component:get_MeshReady() and replacement.component:get_MaterialReady() then
            destroy_render_model(model)
            for _, field in ipairs({"object", "renderer_object", "transform", "component", "geometry", "material",
                                    "geometry_path", "material_path"}) do
                model[field] = replacement[field]
            end
            model.replacement = nil
            return true
        elseif now > replacement.deadline then
            error("Replacement mesh or material did not become ready.", 0)
        end
    elseif model.component:get_MaterialReady() then
        return true
    else
        retry_material(model, now)
    end
    return false
end

local function poll_materials(scene)
    local now = os.time()
    if now == run.last_material_poll then return end
    run.last_material_poll = now
    for i = #run.material_waiters, 1, -1 do
        local model = run.material_waiters[i]
        local ok, result = pcall(poll_material_model, model, scene, now)
        if not ok then
            if model.replacement then
                pcall(destroy_render_model, model.replacement)
                model.replacement = nil
                pcall(draw_render_model, model, true)
            end
            model.reported_timeout = true
            model.material_error, model.material_state = tostring(result), "still_pending"
            run.report_dirty = true
            log.info("[Concept Zones] Material still pending in background: " .. model.part .. " | " .. tostring(result))
        elseif result then
            finish_material(model)
            table.remove(run.material_waiters, i)
        end
    end
    status = render_status()
end

local function poll_pending_render(scene)
    local model = run.pending
    local expired = os.time() > model.deadline
    if not model.object then
        if not run.prefab:get_Ready() then
            if expired then error("Stock renderer prefab timed out for " .. model.part, 0) end
            return
        end
        log.info("[Concept Zones] Instantiating stock prefab for " .. model.part)
        local carrier = assert(run.prefab:call("instantiate(via.Position)", universal(run.base)),
            "Failed to instantiate the stock DD2 render carrier.")
        model.object = carrier
        carrier:set_DrawSelf(false)
        model.settle = 2
        return
    end
    if not model.component then
        model.settle = model.settle - 1
        if model.settle > 0 then return end
        bind_carrier(model, scene)
        draw_render_model(model, true)
        model.material_deadline = os.time() + 5
        return
    end
    if not model.component:get_MeshReady() then
        if not expired then return end
        if not model.retried_geometry then
            local base_geometry, base_material = base_render_pair(model)
            local geometry = render_holder("MeshResource", base_geometry)
            local material = render_holder("MeshMaterialResource", base_material)
            destroy_render_model(model)
            model.object, model.renderer_object, model.transform, model.component = nil, nil, nil, nil
            model.geometry, model.material = geometry, material
            model.geometry_path, model.material_path = base_geometry, base_material
            local bounds = run.part_bounds[model.part]
            local base_water_fallbacks = bounds and bounds.base_water_fallbacks
            model.water_path = nil
            model.water_fallback = base_water_fallbacks and base_water_fallbacks[run.water_style]
            model.retried_geometry = true
            model.deadline = os.time() + CHUNK_TIMEOUT
            run.report_dirty = true
            log.info("[Concept Zones] Retrying timed-out geometry with a fresh renderer: " .. base_geometry)
            return
        end
        log.error("[Concept Zones] Render mesh timed out: " .. model.part)
        if not model.streamed then run.failed_geometry = (run.failed_geometry or 0) + 1 end
        model.geometry_state = "failed"
        model.mesh_error = "DD2 did not report the mesh ready before timeout."
        run.report_dirty = true
        draw_render_model(model, false)
        run.pending = nil
        return
    end
    if not model.character then
        local up = model.transform:get_WorldMatrix()[1]
        assert(up.y > 0 and (up.x * up.x + up.z * up.z) < up.y * up.y * 0.04,
            "Render chunk is tilted or inverted: " .. model.part)
    end
    if model.streamed then
        run.foliage_ready = run.foliage_ready + 1
    else
        run.geometry_count = run.geometry_count + 1
    end
    model.geometry_state = "ready"
    run.report_dirty = true
    if model.component:get_MaterialReady() then
        finish_material(model)
    else
        local bounds = run.part_bounds[model.part]
        local wait = bounds and bounds.water_material_wait_seconds
        if model.water_path and wait and wait[run.water_style] then
            model.material_deadline = os.time() + wait[run.water_style]
        end
        run.material_waiters[#run.material_waiters + 1] = model
        log.info("[Concept Zones] Mesh ready; material waiting in background: " .. model.part)
    end
    status = render_status()
    run.pending = nil
    return
end

local function refresh_foliage(position)
    local p = map_position(position)
    local needed = {}
    for _, cell in ipairs(run.foliage_layout.cells) do
        local tile = run.foliage_layout.tile_size
        local dx = math.max(cell.x * tile - p.x, 0, p.x - (cell.x + 1) * tile)
        local dz = math.max(cell.z * tile - p.z, 0, p.z - (cell.z + 1) * tile)
        local distance = dx * dx + dz * dz
        if distance <= 22 * 22 then
            for _, part in ipairs(cell.parts or {}) do
                if not run.foliage_active[part.path] then
                    needed[#needed + 1] = {part = part, distance = horizontal_distance_squared(p, part) or distance}
                end
            end
        elseif distance > 38 * 38 then
            for _, part in ipairs(cell.parts or {}) do
                local model = run.foliage_active[part.path]
                if model then
                    if run.pending == model then run.pending = nil end
                    for index = #run.material_waiters, 1, -1 do
                        if run.material_waiters[index] == model then table.remove(run.material_waiters, index) end
                    end
                    for index = #run.models, 1, -1 do
                        if run.models[index] == model then table.remove(run.models, index) end
                    end
                    if model.geometry_state == "ready" then run.foliage_ready = run.foliage_ready - 1 end
                    pcall(destroy_render_model, model)
                    if model.replacement then pcall(destroy_render_model, model.replacement) end
                    run.foliage_active[part.path], run.part_bounds[part.path] = nil, nil
                    run.report_dirty = true
                end
            end
        end
    end
    table.sort(needed, function(a,b)
        if a.distance == b.distance then return a.part.path > b.part.path end
        return a.distance > b.distance
    end)
    run.stream_queue = needed
end

local function stream_foliage(scene, transform)
    if not run.foliage_layout then return end
    local position = transform:get_UniversalPosition()
    if os.clock() >= (run.next_foliage_refresh or 0) then
        run.next_foliage_refresh = os.clock() + 0.5
        refresh_foliage(position)
    end
    if run.pending then
        local model = run.pending
        local ok, message = pcall(poll_pending_render, scene)
        if not ok then
            model.geometry_state, model.mesh_error = "failed", tostring(message)
            pcall(destroy_render_model, model)
            run.pending = nil
            run.report_dirty = true
            log.error("[Concept Zones] Foliage mesh failed: " .. model.part .. " | " .. tostring(message))
        end
        return
    end
    local request = table.remove(run.stream_queue)
    if not request then return end
    local part = request.part
    run.part_bounds[part.path] = part
    local ok, model = pcall(open_render_resources, part.path, nil, position)
    if not ok then
        local message = model
        model = run.models[#run.models]
        model.geometry_state, model.mesh_error = "failed", tostring(message)
        log.error("[Concept Zones] Foliage mesh failed: " .. part.path .. " | " .. tostring(message))
    else
        run.pending = model
        model.deadline = os.time() + CHUNK_TIMEOUT
    end
    model.streamed = true
    run.foliage_active[part.path] = model
    run.report_dirty = true
end

local function tick()
    if not run and not request then return end
    local player, scene, transform, paused = context()
    if not player or not scene or paused then return end
    if run and (run.player ~= player or run.scene ~= scene) then
        close()
        announce("Game scene changed. Use Recover to ground if needed.")
    end
    local action = request
    request = nil
    if action == "leave" and run then
        if run.entered then
            capture_placement("exit", scene, player, transform)
            return_ground(player, transform, scene, run.ground)
        else
            close()
            announce("Zone load canceled.")
        end
        return
    end
    if action == "recover" and not run then
        local record = json.load_file(RECOVERY)
        if record and record.active and record.ground then
            return_ground(player, transform, scene, record.ground)
        else
            announce("There is no saved return point.")
        end
        return
    end
    if type(action) == "table" and not run then begin(action, player, scene, transform) end
    if not run then return end
    if run.entered then update_water_animation() end
    if run.entered and os.clock() >= (run.next_nearby or 0) then
        run.next_nearby = os.clock() + 0.5
        run.nearby_position = map_position(transform:get_UniversalPosition())
        run.nearest_items = nearest_render_items(run.nearby_position)
    end
    if run.entered and os.time() >= (run.next_live_view or 0) then
        run.next_live_view = os.time() + 2
        pcall(function()
            local camera_position
            local camera = sdk.get_primary_camera()
            if camera then
                local row = camera:get_WorldMatrix()[3]
                camera_position = map_position(scene:toUniversalPosition(Vector3f.new(row.x, row.y, row.z)))
            end
            json.dump_file("concept_zones/live_view.json", {
                time = os.time(), map = run.entry.map, zone = run.entry.name, visit = run.report_path,
                player = {map = map_position(transform:get_UniversalPosition())},
                camera = camera_position and {map = camera_position},
            })
        end)
    end
    save_load_report(false)
    if action == "capture" and run.entered then capture_placement("manual", scene, player, transform) end
    if run.phase == "landing" or run.phase == "walking" then
        if run.phase == "walking" then
            position_models(scene)
            poll_materials(scene)
            stream_foliage(scene, transform)
            status = render_status()
        end
        walk(scene, player, transform)
        return
    end
    if run.phase == "floor" then
        if poll_floor(scene) then enter(player, scene, transform) end
        return
    end
    walk(scene, player, transform)
    if not run then return end
    poll_materials(scene)
    if run.pending then
        poll_pending_render(scene)
        return
    end
    local position = transform:get_UniversalPosition()
    local part = next_render_part(position)
    if part then
        run.pending = open_render_resources(part.path, part.character, position)
        run.pending.deadline = os.time() + CHUNK_TIMEOUT
        return
    end
    position_models(scene)
    run.phase = "walking"
    capture_placement("rendered", scene, player, transform)
    log.info("[Concept Zones] " .. run.entry.name .. " loaded. DD2 confirmed native footing.")
    status = render_status()
end

local function guard(callback)
    local ok, err = pcall(callback)
    if ok then return end
    if run then
        run.load_error = tostring(err)
        local model = run.models[#run.models]
        if model and model.geometry_state == "opening" then
            model.geometry_state, model.mesh_error = "failed", run.load_error
        end
    end
    if run and run.entered then
        pcall(function()
            local player, scene, transform = context()
            if player == run.player and scene == run.scene then return_ground(player, transform, scene, run.ground) end
        end)
    end
    close()
    announce(tostring(err))
end

re.on_application_entry("UpdateBehavior", function() guard(tick) end)
re.on_script_reset(function()
    if run and run.entered then
        pcall(function()
            local player, scene, transform = context()
            if player == run.player and scene == run.scene then return_ground(player, transform, scene, run.ground) end
        end)
    end
    close()
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Concept Zones") then return end
    if project_placements > 0 then
        imgui.text(("Project mesh placements: %d"):format(project_placements))
        if run and run.map.source_mesh_placements then
            imgui.text(("%s: %d source mesh placements"):format(run.entry.map, run.map.source_mesh_placements))
        end
    end
    imgui.text(status)
    if run then
        if imgui.button(run.entered and "Return to ground" or "Cancel load") then request = "leave" end
        if run.entered and imgui.button("Capture missing-mesh location") then request = "capture" end
        if run.nearest_items and imgui.tree_node("Nearest render items") then
            local p = run.nearby_position
            imgui.text(("Map position (m): %.1f, %.1f, %.1f"):format(p.x, p.y, p.z))
            imgui.text("Horizontal distance to chunk bounds or character position")
            for _, item in ipairs(run.nearest_items) do
                local name = item.actor_component or item.part:match("[^/]+$")
                local state = item.geometry
                if state == "ready" and item.material_state ~= "ready" then state = "material pending" end
                imgui.text(("%.1f m | %s | %s"):format(item.distance_m, name, state))
            end
            imgui.tree_pop()
        end
        if run.nearby_position and imgui.tree_node("Nearby water materials") then
            for _, model in ipairs(run.models) do
                local distance = horizontal_distance_squared(run.nearby_position, run.part_bounds[model.part], model.character)
                if model.requested_water_material and distance and distance <= 50 * 50 then
                    local state = model.material_path == model.requested_water_material and "requested" or "fallback"
                    imgui.text(("%.1f m | %s | %s"):format(math.sqrt(distance), state, model.material_state))
                    imgui.text(model.material_path)
                    if state == "fallback" then imgui.text("Requested: " .. model.requested_water_material) end
                    if model.water_animation then imgui.text("Water animation: " .. model.water_animation.state) end
                    if model.pillar_lighting then
                        imgui.text(model.pillar_lighting.actor .. " lighting: " .. model.pillar_lighting.state)
                    end
                end
            end
            imgui.tree_pop()
        end
        if imgui.tree_node("Failed and pending items") then
            for _, model in ipairs(run.models) do
                local label = (model.character and model.character.name) or model.part
                if model.mesh_error then
                    imgui.text("Mesh failed: " .. label)
                    imgui.text(model.geometry_path)
                elseif model.geometry_state == "ready" and model.material_state ~= "ready" then
                    imgui.text("Material pending: " .. label)
                    imgui.text(model.material_path)
                    if model.material_error then imgui.text(model.material_error) end
                elseif model.water_animation and model.water_animation.error then
                    imgui.text("Water animation failed: " .. label)
                    imgui.text(model.water_animation.error)
                elseif model.pillar_lighting and model.pillar_lighting.error then
                    imgui.text("Local glow lighting failed: " .. model.pillar_lighting.actor)
                    imgui.text(model.pillar_lighting.error)
                end
            end
            imgui.text(run.report_path or "No report yet")
            imgui.tree_pop()
        end
    else
        if CHARACTER_MANIFEST then
            local _, enabled = imgui.checkbox("Preview characters", preview_characters)
            preview_characters = enabled
        end
        if water_has_variants then
            local changed, index = imgui.combo("Water style", water_style_index, {"Concept", "DD2"})
            if changed then
                water_style_index = index
                json.dump_file(WATER_SETTINGS, {style = water_styles[index]})
            end
        end
        for _, entry in ipairs(manifest.entries) do
            if imgui.button(entry.name) then request = entry end
        end
        if preview_characters and CHARACTER_MANIFEST then
            for _, entry in ipairs(CHARACTER_MANIFEST.entries or {}) do
                if imgui.button(entry.name) then request = entry end
            end
        end
        if imgui.button("Recover to ground") then request = "recover" end
    end
    imgui.tree_pop()
end)

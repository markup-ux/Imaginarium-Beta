local manifest = json.load_file("concept_zones/manifest.json")
if not manifest then return end
local collision = require("ConceptZones/collision")
local spaceship_arena = require("ConceptZones/spaceship_arena")
local spaceship_traversal = require("ConceptZones/spaceship_traversal")
local spaceship_deck = require("ConceptZones/spaceship_deck_boundary")
local spaceship_rex
local foliage_brush = require("ConceptZones/spaceship_foliage_brush")
local spaceship_stairs = require("ConceptZones/spaceship_stair_lighting")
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
local QUATERNION_W_FIRST = math.abs(Quaternion.new(1, 0, 0, 0).w) > 0.5
local function rotation_xyzw(x, y, z, w)
    if QUATERNION_W_FIRST then return Quaternion.new(w, x, y, z) end
    return Quaternion.new(x, y, z, w)
end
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
        samples = run.placements, manual_samples = run.manual_samples, local_lighting = run.local_lighting,
        planter_water = run.planter_water and {ripple_count = run.planter_water.ripple_count,
            contacts = run.planter_water.contacts, active_pool = run.planter_water.active_pool,
            pools = #run.planter_water.pools},
        upper_arena = run.arena and {boss_active = run.arena.boss ~= nil,
            floor_y = run.arena.layout.floor_y, ceiling = run.arena.ceiling,
            protected_landings = run.traversal.prevented_fall_damage or 0},
        rex_orbs = run.rex_status,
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
    local bounds = run and run.part_bounds[model.part]
    if bounds and bounds.ripple_slot then visible = visible and model.ripple_active == true end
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
    for _, lights in ipairs(run.local_lights or {}) do destroy_pillar_lights(lights) end
    if run.rune_lights then destroy_pillar_lights(run.rune_lights) end
    spaceship_stairs.clear(run.stair_lighting, destroy_pillar_lights)
    for _, orb in ipairs(run.rex_orbs) do
        pcall(spaceship_rex.stop, orb)
        destroy_pillar_lights(orb)
    end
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

local WARP_LIFT = 0.12

local function warp(player, transform, scene, destination)
    local local_position = world(scene, destination)
    local position = Vector3f.new(local_position.x, local_position.y + WARP_LIFT, local_position.z)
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

local function model_origin(model)
    local bounds = run.part_bounds[model.part]
    local p = (model.character and model.character.position)
        or (bounds and bounds.palm_canopy and bounds.palm_canopy.position)
        or (bounds and (bounds.planter_anchor or bounds.render_anchor))
    local origin = run.base
    return p and point(origin.x + p[1], origin.y + p[2], origin.z + p[3]) or origin
end

local function model_position(model, scene)
    return world(scene, model_origin(model))
end

local function carrier_position(model)
    local bounds = run.part_bounds[model.part]
    local anchored = bounds and (bounds.planter_anchor or bounds.palm_canopy or bounds.render_anchor)
    return universal(anchored and model_origin(model) or run.base)
end

local function character_motion(model)
    if model.character.track then
        model.portal_track = assert(run.portal_tracks and run.portal_tracks[model.character.track],
            "Missing source portal motion track.")
        run.loop_models[#run.loop_models + 1] = model
        return
    end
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
    if model.character.loop then
        model.loop_layer, model.loop_bank = layer, bank_id
        run.loop_models[#run.loop_models + 1] = model
    end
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
    model.transform:set_Rotation(rotation and rotation_xyzw(table.unpack(rotation)) or IDENTITY)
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
        local bounds = run.part_bounds[model.part]
        if model.transform and not model.portal_track and not (bounds and bounds.ripple_slot) then
            if model.character or (bounds and (bounds.planter_anchor or bounds.palm_canopy or bounds.render_anchor)) then
                local position = model_position(model, scene)
                model.transform:set_Position(Vector3f.new(position.x, position.y, position.z))
            else
                model.transform:set_Position(v)
            end
        end
        if model.pillar_lights and not model.portal_track then position_pillar_lights(model, p) end
    end
    for _, lights in ipairs(run.local_lights or {}) do position_pillar_lights(lights, p) end
    if run.rune_lights then position_pillar_lights(run.rune_lights, p) end
    spaceship_stairs.reposition(run.stair_lighting, p, position_pillar_lights)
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
        loop_models = {}, rex_orbs = {}, rex_status = {},
    }
    run.collider = collision.open("$natives/stm/" .. map.collision)
    local floor = collision.floor(run.collider, entry.x, entry.z, entry.y - 0.2, entry.y + 0.2)
    assert(floor, "The selected zone entry has no verified footing.")
    run.foot = point(entry.x, floor, entry.z)
    run.base = point(origin.x - entry.x, origin.y, origin.z - entry.z)
    if entry.map == "myproject2_spaceship" then
        local layout = assert(json.load_file("concept_zones/spaceship_upper_arena.json"), "Missing Upper Floor arena geometry")
        run.arena = spaceship_arena.new(layout)
        run.traversal = spaceship_traversal.new(player)
        if map.deck_boundary then
            run.deck_boundary = spaceship_deck.validate(json.load_file(map.deck_boundary))
        end
    end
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
    for _, portal in ipairs(map.portal_models or {}) do
        run.queue[#run.queue + 1] = {path = portal.path, character = portal}
    end
    if map.portal_tracks then
        run.portal_tracks = assert(json.load_file(map.portal_tracks), "Missing Spaceship portal motion tracks")
    end
    if map.portal_lighting then
        run.portal_lighting = json.load_file(map.portal_lighting)
    end
    if map.planter_water then
        local water = require("ConceptZones/spaceship_ocean")
        local layout = assert(json.load_file(map.planter_water), "Missing Spaceship planter water layout")
        run.planter_water_api, run.planter_water = water, water.new(layout.pools, layout.ripple_slots)
        run.water_contacts = require("ConceptZones/spaceship_water_contacts")
        run.planter_models, run.palm_motion, run.ripple_renderers = {}, {}, {}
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
    if run.deck_boundary then
        -- Native edge faces stop ordinary movement. Direct position changes can skip that sweep.
        local px, py, pz = spaceship_deck.correction(run.deck_boundary, x, y, z, WARP_LIFT)
        if px then
            warp(player, transform, scene, to_world(point(px, py, pz)))
            return
        end
    end
    local now = os.clock()
    local safe = run.last_ground
    local grounded = player:get_IsGround()
    local protected_drop = false
    if run.traversal then
        local eligible = grounded and spaceship_arena.can_launch(run.arena, x, y, z)
            and collision.floor(run.collider, x, z, y - 0.35, y + 0.25) ~= nil
        protected_drop = spaceship_traversal.update(run.traversal, now, grounded, eligible)
    end
    if grounded then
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
        if actual.y < safe.y - 3.5 then
            if collision.floor(run.collider, x, z, y - 2, y + 0.12) then return end
            if protected_drop then
                local lower_deck, tolerance = run.foot.y, 0.45
                local ceiling = math.min(y + 0.12, lower_deck + tolerance)
                if ceiling >= lower_deck - tolerance
                    and collision.floor(run.collider, x, z, lower_deck - tolerance, ceiling) then return end
            end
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
            if atlas.crest_offsets then
                assert(#atlas.crest_offsets == #atlas.offsets, "Water crest animation is out of sync")
                atlas.crest_frames = {}
                for index, offset in ipairs(atlas.crest_offsets) do
                    atlas.crest_frames[index] = Vector4f.new(atlas.scale[1], atlas.scale[2], offset[1], offset[2])
                end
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
            local variables, found, rune_rate = {}, {}, nil
            local required = {}
            if atlas.offset_parameters then
                for axis, parameter in ipairs(atlas.offset_parameters) do
                    required[parameter] = axis
                end
            elseif atlas.vector_parameter then
                required[atlas.vector_parameter] = true
            else
                required.UvScaleOffset_Map1 = true
                if atlas.channels.emissive then
                    required.EmissionMap_ScaleOffset = atlas.crest_frames and "crest" or true
                end
            end
            for variable = 0, component:getMaterialVariableNum(slot) - 1 do
                local parameter = component:getMaterialVariableName(slot, variable)
                if atlas.kind == "runes" and parameter == "Emission_Rate" then rune_rate = variable end
                if required[parameter] then
                    variables[#variables + 1] = {index = variable, axis = required[parameter]}
                    found[parameter] = true
                end
            end
            for parameter in pairs(required) do
                assert(found[parameter], "Missing " .. parameter .. " on " .. name)
            end
            bindings[#bindings + 1] = {slot = slot, variables = variables, atlas = atlas, frame = 1,
                rune_rate = rune_rate}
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
    model.light_color = glow.color
    model.light_day_color = glow.day_color
    model.light_day_multiplier = glow.day_multiplier
    model.light_night_multiplier = glow.night_multiplier
    for index, position in ipairs(glow.lights) do
        local object = assert(create_object:call(nil, "Concept " .. glow.actor .. " glow " .. index, 0),
            "DD2 could not create a glow object"):add_ref()
        local record = {object = object, position = position}
        model.pillar_lights[#model.pillar_lights + 1] = record
        object:call(".ctor")
        object:get_Transform():set_Position(Vector3f.new(origin.x + position.x, origin.y + position.y, origin.z + position.z))
        local light = assert(object:call("createComponent(System.Type)", point_light), "DD2 could not create a glow light")
        light:call("set_ShadowEnable", false)
        light:call("set_BlackBodyRadiation", false)
        light:call("set_VolumetricScatteringIntensity", 0.0)
        light:call("set_ReferenceEffectiveRange", glow.range_m)
        light:call("set_Color", color)
        light:call("set_Intensity", glow.intensity)
        record.component, record.intensity = light, glow.intensity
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

local function enable_zone_lighting()
    local path = run.map.local_lighting
    if not path then return end
    local groups = json.load_file(path)
    if not groups then
        run.local_lighting = {state = "failed", error = "Lighting layout could not be loaded."}
        log.error("[Concept Zones] Could not load " .. path)
        return
    end
    run.local_lights = {}
    local count = 0
    local ok, err = pcall(function()
        for _, group in ipairs(groups) do
            local holder = {}
            run.local_lights[#run.local_lights + 1] = holder
            add_pillar_lighting(holder, group)
            count = count + #holder.pillar_lights
        end
    end)
    if ok then
        run.local_lighting = {state = "ready", lights = count}
        log.info(("[Concept Zones] %s lighting ready (%d point lights)"):format(run.entry.name, count))
    else
        for _, lights in ipairs(run.local_lights) do destroy_pillar_lights(lights) end
        run.local_lights = nil
        run.local_lighting = {state = "failed", error = tostring(err)}
        log.error("[Concept Zones] Zone lighting failed: " .. tostring(err))
    end
end

local function spaceship_light_profile(hour)
    local dusk = math.max(0, math.min(1, (hour - 18) / 2))
    local dawn = math.max(0, math.min(1, (7 - hour) / 2))
    local night = math.max(dusk, dawn)
    local transition = night * night * (3 - 2 * night)
    return 0.20 + 1.20 * transition, transition
end

local function update_spaceship_lighting()
    if run.entry.map ~= "myproject2_spaceship" or not run.local_lights or run.lighting_clock_failed then return end
    local now = os.clock()
    if now < (run.next_lighting_update or 0) then return end
    run.next_lighting_update = now + 0.5
    local clock = sdk.get_managed_singleton("app.TimeManager")
    if not clock then return end
    local ok, err = pcall(function()
        local hour, minute = clock:get_InGameHour(), clock:get_InGameMinute()
        if type(hour) ~= "number" or type(minute) ~= "number" then return end
        local time = (hour + minute / 60) % 24
        local multiplier, night_mix = spaceship_light_profile(time)
        local previous = run.local_lighting.multiplier
        if previous == multiplier then return end
        for _, holder in ipairs(run.local_lights) do
            local rgb = holder.light_color
            local day = holder.light_day_color
            local red, green, blue = rgb[1] * 0.78, rgb[2] * 0.92, rgb[3]
            if day then red, green, blue = day[1], day[2], day[3] end
            local color = Vector3f.new(red + (rgb[1] - red) * night_mix,
                green + (rgb[2] - green) * night_mix, blue + (rgb[3] - blue) * night_mix)
            local strength = multiplier
            if holder.light_day_multiplier and holder.light_night_multiplier then
                strength = holder.light_day_multiplier
                    + (holder.light_night_multiplier - holder.light_day_multiplier) * night_mix
            end
            for _, light in ipairs(holder.pillar_lights) do
                light.component:call("set_Color", color)
                light.component:call("set_Intensity", light.intensity * strength)
            end
        end
        run.local_lighting.game_time = time
        run.local_lighting.multiplier = multiplier
        run.report_dirty = true
    end)
    if not ok then
        run.lighting_clock_failed = true
        run.local_lighting.clock_error = tostring(err)
        run.report_dirty = true
        log.error("[Concept Zones] Spaceship time-of-day lighting failed: " .. tostring(err))
    end
end

local function update_stair_lighting(position)
    if not run.stair_lighting then return end
    local hour = run.local_lighting and run.local_lighting.game_time or 12
    local _, night = spaceship_light_profile(hour)
    local ok, reason = pcall(spaceship_stairs.update, run.stair_lighting, position, os.clock(), night,
        add_pillar_lighting, destroy_pillar_lights)
    if not ok then
        spaceship_stairs.clear(run.stair_lighting, destroy_pillar_lights)
        run.stair_lighting = nil
        log.error("[Concept Zones] Spaceship stair lighting unavailable: " .. tostring(reason))
    end
end

local function update_rex_orbs(scene)
    if #run.rex_orbs == 0 then return end
    local now = os.clock()
    if now < (run.next_rex_update or 0) then return end
    run.next_rex_update = now + 1 / 30
    local hour = run.local_lighting and run.local_lighting.game_time or 12
    local _, darkness = spaceship_light_profile(hour)
    for i, orb in ipairs(run.rex_orbs) do
        local ok, reason = pcall(function()
            local x, y, z, w, r, g, b, hover, alpha, light_gain, scale = spaceship_rex.sample(orb, now, darkness)
            local ax, ay, az = table.unpack(orb.spec.position)
            local anchor = world(scene, to_world(point(ax, ay + hover, az)))
            local position = Vector3f.new(anchor.x, anchor.y, anchor.z)
            spaceship_rex.pose(orb, now, position, rotation_xyzw(x, y, z, w), scale, r, g, b, alpha)
            local lamp = orb.pillar_lights and orb.pillar_lights[1]
            if lamp then
                lamp.object:get_Transform():set_Position(position)
                lamp.component:call("set_Color", Vector3f.new(r, g, b))
                lamp.component:call("set_Intensity", orb.handle and lamp.intensity * light_gain or 0)
            end
        end)
        local status = ok and (orb.running and "running" or orb.handle and "opening" or "waiting") or "failed"
        local error_message = (not ok and tostring(reason)) or orb.error
        local previous = run.rex_status[i]
        if not previous or previous.state ~= status or previous.error ~= error_message then
            run.rex_status[i] = {actor = orb.spec.name, state = status, effect = orb.effect_path, error = error_message}
            run.report_dirty = true
            if error_message then log.error("[Concept Zones] " .. orb.spec.name .. " | " .. error_message) end
        end
    end
end

local function enable_rex_orbs()
    local specs = run.map.rex_orbs
    if not specs or #specs == 0 then return end
    local ok, result = pcall(require, "ConceptZones/spaceship_rex_orbs")
    if not ok then
        local reason = tostring(result)
        for i, spec in ipairs(specs) do
            run.rex_status[i] = {actor = spec.name, state = "failed", error = reason}
        end
        log.error("[Concept Zones] Placed Rex orbs unavailable: " .. reason)
        return
    end
    spaceship_rex = result
    for _, spec in ipairs(specs) do
        local orb = spaceship_rex.new(spec, os.clock(), os.time())
        run.rex_orbs[#run.rex_orbs + 1] = orb
        local lit, reason = pcall(add_pillar_lighting, orb, {actor = spec.name, color = {0.88, 0.65, 0.30},
            intensity = spec.intensity, range_m = spec.range_m, lights = {point(table.unpack(spec.position))}})
        if not lit then
            destroy_pillar_lights(orb)
            log.error("[Concept Zones] Rex orb lighting unavailable: " .. tostring(reason))
        end
    end
end

local function enable_rune_lighting()
    local layout = run.map.rune_lighting
    if not layout then return end
    run.rune_lights = {}
    local ok, reason = pcall(add_pillar_lighting, run.rune_lights, layout)
    if not ok then
        destroy_pillar_lights(run.rune_lights)
        log.error("[Concept Zones] Rune lighting unavailable: " .. tostring(reason))
    end
end

local function update_rune_lighting(player_position)
    if not run.rune_lights then return end
    local now = os.clock()
    if now < (run.next_rune_light or 0) then return end
    run.next_rune_light = now + 1 / 12
    local hour = run.local_lighting and run.local_lighting.game_time or 12
    local _, night = spaceship_light_profile(hour)
    run.rune_strength = 3.1 - 0.8 * night
    local t = run.water_animation_time * 2 * math.pi / 12.8
    for _, lamp in ipairs(run.rune_lights.pillar_lights or {}) do
        local position = lamp.position
        local dx, dy, dz = player_position.x - position.x, player_position.y - position.y, player_position.z - position.z
        local distance = math.sqrt(dx*dx + dy*dy + dz*dz)
        local proximity = 1 - math.min(1, distance / 8)
        local wave = 0.92 + 0.08 * math.cos(position.phase - 2 * t)
        local color = 0.5 + 0.5 * math.cos(position.phase - t)
        lamp.component:call("set_Color", Vector3f.new(0.78 + 0.22 * color, 0.86 - 0.12 * color, 0.47 + 0.10 * color))
        lamp.component:call("set_Intensity", lamp.intensity * (0.61 + 0.39 * night) * wave * (0.80 + 0.20 * proximity))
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
        if binding.rune_rate and run.rune_strength
            and math.abs(run.rune_strength - (binding.last_rune_rate or 0)) >= 0.02 then
            model.component:setMaterialFloat(binding.slot, binding.rune_rate, run.rune_strength)
            binding.last_rune_rate = run.rune_strength
        end
        local index = math.floor(elapsed * atlas.fps) % #atlas.frames + 1
        if binding.frame ~= index then
            for _, variable in ipairs(binding.variables) do
                local frame = atlas.frames[index]
                local applied
                if atlas.offset_parameters then
                    applied = model.component:setMaterialFloat(binding.slot, variable.index, frame[variable.axis])
                else
                    if variable.axis == "crest" then frame = atlas.crest_frames[index] end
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
            local kind = model.water_animation_bindings[1].atlas.kind == "runes" and "Rune" or "Water"
            log.info("[Concept Zones] " .. kind .. " atlas animation running: " .. model.part .. " | " .. model.material_path)
            enable_pillar_lighting(model)
        end
    end
end

local function apply_wake_material(model, pulse, elapsed)
    local binding = model.wake_material
    if not binding then return end
    local repeat_m = 3.5
    local atlas = binding.atlas or water_atlas("spaceship_planter_current")
    local index = math.floor(elapsed * atlas.fps) % #atlas.offsets + 1
    local phase = atlas.offsets[index]
    local u, v = pulse.width * 2 / repeat_m, pulse.length * 2 / repeat_m
    local origin_u, origin_v = (pulse.x - pulse.width) / repeat_m, (pulse.z - pulse.length) / repeat_m
    local offset_u, offset_v = (origin_u + phase[1]) % 1, (origin_v + phase[2]) % 1
    local component, slot, variables = model.component, binding.slot, binding.variables
    local ok, reason = pcall(function()
        if binding.pbr then
            local uv = Vector4f.new(u, v, offset_u, offset_v)
            assert(component:setMaterialFloat4(slot, variables.UvScaleOffset_Map1, uv) ~= false)
            local crest = uv
            if atlas.crest_offsets then
                local shift = atlas.crest_offsets[index]
                crest = Vector4f.new(u, v, (origin_u + shift[1]) % 1, (origin_v + shift[2]) % 1)
            end
            assert(component:setMaterialFloat4(slot, variables.EmissionMap_ScaleOffset, crest) ~= false)
            local reflection = atlas.wake_reflection
            local emission = atlas.emissive_scale or 0.13
            local glint = reflection and reflection.emission or 0.30
            assert(component:setMaterialFloat(slot, variables.Emission_Rate, emission + glint * pulse.opacity) ~= false)
            if reflection then
                local specular = reflection.specular + reflection.boost * pulse.opacity
                local alpha = 0.55 + 0.45 * math.min(1, pulse.opacity / 0.55)
                assert(component:setMaterialFloat(slot, variables.SpecularReflectance, specular) ~= false)
                assert(component:setMaterialFloat4(slot, variables.LevelPow_AlphaMap,
                    Vector4f.new(0, alpha, 1, 0)) ~= false)
            end
        else
            local values = {UVScale_U = u, UVScale_V = v, UVOfs_U = offset_u, UVOfs_V = offset_v,
                Transparent = 0.64 * pulse.opacity}
            for name, index in pairs(variables) do
                assert(component:setMaterialFloat(slot, index, values[name]) ~= false)
            end
        end
    end)
    if not ok then
        model.wake_material = nil
        log.info("[Concept Zones] Wake material update failed for " .. model.part .. ": " .. tostring(reason))
    end
end

local function planter_pivot_offset(x, z, pivot)
    local dx, dz = pivot[1], pivot[2]
    local cross = -2 * x * z
    local w = math.sqrt(1 - x*x - z*z)
    return 2*z*z*dx + cross*dz, 2*w*(x*dz - z*dx), 2*x*x*dz + cross*dx
end

local function update_planter_water(scene, player, transform)
    local pond = run.planter_water
    if not pond then return end
    local now = os.clock()
    if now < (run.next_planter_update or 0) then return end
    run.next_planter_update = now + 1 / 24
    local water = run.planter_water_api
    local prior_pool, prior_count, prior_contacts = pond.active_pool, pond.ripple_count, pond.contacts
    water.update(pond, now)
    run.water_contacts.update(pond, water, scene, player, transform, now, map_position)
    water.reflect(pond, now)
    run.foliage_trace = foliage_brush.trace(run.foliage_trace, map_position(transform:get_UniversalPosition()), now)
    for _, model in ipairs(run.planter_models) do
        local plant = model.water_plant
        local wave_x, wave_z = water.plant_motion(pond, plant, now, run.water_animation_time)
        local offset_x, offset_y, offset_z = 0, 0, 0
        if plant.float_pivot then
            -- Keep lily pads at the waterline when the planting bed sways.
            local scale = math.min(1, plant.float_max_tilt / math.max(math.abs(wave_x), math.abs(wave_z), 1e-9))
            wave_x, wave_z = wave_x * scale, wave_z * scale
            offset_x, offset_y, offset_z = planter_pivot_offset(wave_x, wave_z, plant.float_pivot)
        end
        local x, z = wave_x, wave_z
        if plant.brush then
            local bx, bz = foliage_brush.bend(plant.brush, run.foliage_trace, now, plant.hanging)
            x, z = x + bx, z + bz
            if plant.pivot and (bx ~= 0 or bz ~= 0 or plant.brushed) then
                local dx, dy, dz = planter_pivot_offset(x, z, plant.pivot)
                local wx, wy, wz = planter_pivot_offset(wave_x, wave_z, plant.pivot)
                offset_x, offset_y, offset_z = offset_x + dx - wx, offset_y + dy - wy, offset_z + dz - wz
                plant.brushed = true
            end
        end
        if plant.float_pivot or plant.brushed then
            local anchor = model_position(model, scene)
            model.transform:set_Position(Vector3f.new(anchor.x + offset_x, anchor.y + offset_y, anchor.z + offset_z))
            plant.brushed = x ~= wave_x or z ~= wave_z
        end
        model.transform:set_Rotation(rotation_xyzw(x, 0, z, math.sqrt(1 - x*x - z*z)))
    end
    if prior_pool ~= pond.active_pool or prior_count ~= pond.ripple_count or prior_contacts ~= pond.contacts then
        run.report_dirty = true
    end
    for slot, model in pairs(run.ripple_renderers) do
        local pulse = water.ripple(pond, slot, now)
        if pulse then
            local position = world(scene, to_world(pulse))
            model.transform:set_Position(Vector3f.new(position.x, position.y, position.z))
            model.transform:set_LocalScale(Vector3f.new(pulse.width, 1, pulse.length))
            local half = pulse.yaw / 2
            model.transform:set_Rotation(rotation_xyzw(0, math.sin(half), 0, math.cos(half)))
            apply_wake_material(model, pulse, run.water_animation_time)
        end
        local active = pulse ~= nil
        if model.ripple_active ~= active then
            model.ripple_active = active
            draw_render_model(model, active)
        end
    end
end

local function pose_portal_lights(model, origin, qx, qy, qz, qw)
    if not model.pillar_lights then return end
    local sx, sy, sz = table.unpack(model.character.scale)
    for _, light in ipairs(model.pillar_lights) do
        local p = light.position
        local x, y, z = p.x * sx, p.y * sy, p.z * sz
        -- Rotate the fixture's local position with the same quaternion as the portal mesh.
        local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
        light.object:get_Transform():set_Position(Vector3f.new(
            origin.x + x + qw * tx + qy * tz - qz * ty,
            origin.y + y + qw * ty + qz * tx - qx * tz,
            origin.z + z + qw * tz + qx * ty - qy * tx))
    end
    local hour = run.local_lighting and run.local_lighting.game_time or 12
    local _, night = spaceship_light_profile(hour)
    if model.portal_night == night then return end
    model.portal_night = night
    for _, light in ipairs(model.pillar_lights) do
        light.component:call("set_Intensity", light.intensity * (0.28 + 0.72 * night))
    end
    if model.portal_emission then
        local bind = model.portal_emission
        local day, dark = table.unpack(run.portal_lighting.emission)
        local ok, applied = pcall(function()
            return model.component:setMaterialFloat(bind.slot, bind.index, day + (dark - day) * night)
        end)
        if not ok or applied == false then model.portal_emission = nil end
    end
end

local function portal_pose(track, elapsed)
    if track.pivot then
        local angle = (elapsed % (2 * track.duration)) / track.duration * (2 * math.pi * track.direction)
        local sine, cosine = math.sin(angle), math.cos(angle)
        local cy, cz = table.unpack(track.pivot)
        local x, y, z, qx, qy, qz, qw = table.unpack(track.start)
        local sy, sz = y - cy, z - cz
        local s, c = math.sin(angle * 0.5), math.cos(angle * 0.5)
        return x, cy + cosine * sy - sine * sz, cz + sine * sy + cosine * sz,
            c*qx + s*qw, c*qy - s*qz, c*qz + s*qy, c*qw - s*qx
    end
    local frame = (elapsed % track.duration) / track.duration * (#track.poses - 1)
    local index = math.floor(frame) + 1
    local mix = frame - math.floor(frame)
    local a, b = track.poses[index], track.poses[index + 1]
    local x = a[1] + (b[1] - a[1]) * mix
    local y = a[2] + (b[2] - a[2]) * mix
    local z = a[3] + (b[3] - a[3]) * mix
    local qx = a[4] + (b[4] - a[4]) * mix
    local qy = a[5] + (b[5] - a[5]) * mix
    local qz = a[6] + (b[6] - a[6]) * mix
    local qw = a[7] + (b[7] - a[7]) * mix
    local length = math.sqrt(qx*qx + qy*qy + qz*qz + qw*qw)
    return x, y, z, qx / length, qy / length, qz / length, qw / length
end

local function pose_portal(model, scene, elapsed)
    local x, y, z, qx, qy, qz, qw = portal_pose(model.portal_track, elapsed)
    local position = world(scene, to_world(point(x, y, z)))
    model.transform:set_Position(Vector3f.new(position.x, position.y, position.z))
    model.transform:set_Rotation(rotation_xyzw(qx, qy, qz, qw))
    if model.pillar_lights then
        local ok, reason = pcall(pose_portal_lights, model, position, qx, qy, qz, qw)
        if not ok then
            if not model.pillar_lighting then error(reason) end
            destroy_pillar_lights(model)
            model.pillar_lighting = {state = "failed", actor = model.character.name, error = tostring(reason)}
            run.report_dirty = true
            log.error("[Concept Zones] Moving ring lighting failed: " .. tostring(reason))
        end
    end
end

local function update_portal_loops(scene)
    if #run.loop_models == 0 then return end
    local now = os.clock()
    run.portal_clock = run.portal_clock or now
    local check_motion = now >= (run.next_motion_loop_check or 0)
    if check_motion then run.next_motion_loop_check = now + 1 / 30 end
    for i = #run.loop_models, 1, -1 do
        local model = run.loop_models[i]
        local ok, err = pcall(function()
            if model.portal_track then
                pose_portal(model, scene, now - run.portal_clock)
                return
            end
            if not check_motion then return end
            local layer = model.loop_layer
            local finish = layer:get_EndFrame()
            if finish > 1 and layer:get_Frame() >= finish - 0.2 then
                layer:call("changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)",
                    model.loop_bank, model.character.clip, 0.0, 0.0, 1, 1)
            end
        end)
        if not ok then
            table.remove(run.loop_models, i)
            log.error("[Concept Zones] Portal loop failed: " .. tostring(err))
        end
    end
end

local function attach_planter_water(model, bounds)
    local pond = run.planter_water
    local water = run.planter_water_api
    if bounds.palm_canopy then
        local canopy = bounds.palm_canopy
        local x, _, z = table.unpack(canopy.position)
        local pool, clearance
        for _, candidate in ipairs(pond.pools) do
            if candidate.name == canopy.pool then
                pool, clearance = water.locate(pond, point(x, candidate.y, z))
                break
            end
        end
        model.water_plant = {pool = pool, clearance = clearance, x = x, z = z, reach = 1.0, phase = x + z,
            brush = foliage_brush.new(canopy.contacts, canopy.position, 0.071), hanging = true}
        run.planter_models[#run.planter_models + 1] = model
    elseif bounds.planter_anchor then
        local x, y, z = table.unpack(bounds.planter_anchor)
        local px, pz = (bounds.min_x + bounds.max_x) * 0.5, (bounds.min_z + bounds.max_z) * 0.5
        local palm_group = bounds.name:match("^(spaceship_palms_%d+)_")
        local pool, clearance
        if not palm_group then
            pool, clearance = water.locate(pond, point(px, y, pz))
            if pool then x, z = px, pz end
        end
        if not pool then pool, clearance = water.locate(pond, point(x, y, z)) end
        local plant = {pool = pool, clearance = clearance, x = x, z = z,
            reach = palm_group and 2.25 or 0.7, phase = bounds.planter_phase or 0}
        if palm_group then
            run.palm_motion[palm_group] = run.palm_motion[palm_group] or plant
            plant = run.palm_motion[palm_group]
        end
        if bounds.foliage_brush and #bounds.foliage_brush > 0 then
            plant.brush = foliage_brush.new(bounds.foliage_brush, {0, 0, 0}, 0.048)
            local sum_x, sum_z = 0, 0
            for _, contact in ipairs(plant.brush.points) do
                sum_x, sum_z = sum_x + contact.x, sum_z + contact.z
            end
            local count = #plant.brush.points
            plant.pivot = {sum_x / count - bounds.planter_anchor[1], sum_z / count - bounds.planter_anchor[3]}
        end
        if bounds.lily_pad_bounds then
            local lily = bounds.lily_pad_bounds
            plant.float_pivot = {(lily.min_x + lily.max_x) * 0.5 - bounds.planter_anchor[1],
                (lily.min_z + lily.max_z) * 0.5 - bounds.planter_anchor[3]}
            plant.float_max_tilt = 0.016 / math.max(1, lily.max_x - lily.min_x + lily.max_z - lily.min_z)
        end
        model.water_plant = plant
        run.planter_models[#run.planter_models + 1] = model
    end
    if bounds.ripple_slot then
        run.ripple_renderers[bounds.ripple_slot] = model
        local pbr = bounds.wake_atlas ~= nil or model.material_path:match("_ocean_visible%.mdf2$") ~= nil
        if not pbr and not model.material_path:match("_ocean%.mdf2$") then return end
        local names = pbr and {UvScaleOffset_Map1 = true, EmissionMap_ScaleOffset = true, Emission_Rate = true}
            or {UVScale_U = true, UVScale_V = true, UVOfs_U = true, UVOfs_V = true, Transparent = true}
        local expected = pbr and 3 or 5
        local atlas = bounds.wake_atlas and water_atlas(bounds.wake_atlas)
        if atlas and atlas.wake_reflection then
            names.SpecularReflectance, names.LevelPow_AlphaMap = true, true
            expected = expected + 2
        end
        local component = model.component
        for slot = 0, component:get_MaterialNum() - 1 do
            local variables, count = {}, 0
            for index = 0, component:getMaterialVariableNum(slot) - 1 do
                local name = component:getMaterialVariableName(slot, index)
                if names[name] and not variables[name] then variables[name], count = index, count + 1 end
            end
            if count == expected then
                model.wake_material = {slot = slot, variables = variables, pbr = pbr, atlas = atlas}
                return
            end
        end
        log.info("[Concept Zones] Wake UV or fade parameters unavailable for " .. model.part)
    end
end

local function attach_portal_lighting(model)
    local settings = run.portal_lighting
    if not model.portal_track or not settings then return end
    add_pillar_lighting(model, settings)
    local component = model.component
    for slot = 0, component:get_MaterialNum() - 1 do
        if component:getMaterialName(slot) == settings.slot then
            for index = 0, component:getMaterialVariableNum(slot) - 1 do
                if component:getMaterialVariableName(slot, index) == "Emission_Rate" then
                    model.portal_emission = {slot = slot, index = index}
                    break
                end
            end
        end
    end
    pose_portal(model, run.scene, os.clock() - (run.portal_clock or os.clock()))
    model.pillar_lighting = {state = "ready", actor = model.character.name, lights = #model.pillar_lights}
    log.info("[Concept Zones] Moving ring lighting ready: " .. model.character.name)
end

local function finish_material(model)
    model.material_state = "ready"
    run.report_dirty = true
    if model.character then
        local ok, err = pcall(character_motion, model)
        if not ok then
            log.error("[Concept Zones] Character animation unavailable: " .. model.character.name .. " | " .. tostring(err))
        end
        if model.portal_track and run.portal_lighting then
            local lit, reason = pcall(attach_portal_lighting, model)
            if not lit then
                destroy_pillar_lights(model)
                model.pillar_lighting = {state = "failed", actor = model.character.name, error = tostring(reason)}
                log.error("[Concept Zones] Moving ring lighting unavailable: " .. tostring(reason))
            end
        end
    end
    local bounds = run.part_bounds[model.part]
    if run.planter_water and bounds then attach_planter_water(model, bounds) end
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
    replacement.object = assert(run.prefab:call("instantiate(via.Position)", carrier_position(replacement)),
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
        local carrier = assert(run.prefab:call("instantiate(via.Position)", carrier_position(model)),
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
            update_spaceship_lighting()
            local position = map_position(transform:get_UniversalPosition())
            update_rune_lighting(position)
            update_stair_lighting(position)
            update_rex_orbs(scene)
            update_planter_water(scene, player, transform)
            update_portal_loops(scene)
            if run.arena then
                local ok, err = pcall(spaceship_arena.update_boss, run.arena, os.clock(),
                    map_position(transform:get_UniversalPosition()), map_position, function(boss, boss_transform, destination)
                        warp(boss, boss_transform, scene, to_world(destination))
                    end, action == "assign_arena_boss")
                if not ok and err ~= run.arena.last_error then
                    log.error("[Concept Zones] Spaceship boss boundary: " .. tostring(err))
                    run.arena.last_error = err
                end
            end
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
    enable_zone_lighting()
    enable_rune_lighting()
    enable_rex_orbs()
    if run.entry.map == "myproject2_spaceship" then
        local layout = json.load_file("concept_zones/spaceship-stair-lighting.json")
        if layout then
            run.stair_lighting = spaceship_stairs.new(layout)
            log.info(("[Concept Zones] Responsive lighting prepared for %d stair flights."):format(#layout))
        end
    end
    update_spaceship_lighting()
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

if not spaceship_traversal.install_hook(function()
    if run and run.entered then return run.traversal end
end) then log.error("[Concept Zones] The Spaceship fall damage hook is unavailable.") end
spaceship_arena.install_combat_hook(function()
    if run and run.phase == "walking" then return run.arena, map_position end
end)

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
        if run.arena and run.phase == "walking" and run.nearby_position
            and spaceship_arena.can_fight(run.arena, run.nearby_position) then
            if run.arena.boss then
                imgui.text("Upper Floor boss bound to the arena")
            elseif imgui.button("Bind nearest enemy on Upper Floor as boss") then
                request = "assign_arena_boss"
            end
        end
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

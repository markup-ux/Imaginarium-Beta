--[[
  Undead Cave Dungeon
  Repurposes Ancient Ruins (and optional cave areas) into an undead den:
  zombies/skeletons, bosses (Wight/Lich/Skeleton Lord), and treasure caches.
  Requires REFramework. Install via Fluffy Mod Manager.
]]

local MOD_NAME = "UndeadCave"

local AREAS = {
    {
        name = "Ancient Ruins (Undead Cave)",
        position = "-1433.19, 94.7102, -1304.27",
        center = { x = -1433.19, y = 94.7102, z = -1304.27 },
        radius = 14.0,
    },
    {
        -- East of Borderwatch; near Waterfall Cave approach
        name = "Waterfall Cave Approach",
        position = "550.372, 219.236, -2504.253",
        center = { x = 550.372, y = 219.236, z = -2504.253 },
        radius = 12.0,
    },
    {
        name = "Seafloor Shrine Crypt",
        position = "-483.634, -16.333, -255.672",
        center = { x = -483.634, y = -16.333, z = -255.672 },
        radius = 12.0,
    },
}

-- "Zombies" = Undead + Stout Undead + Skeletons
local ZOMBIE_ROSTER = {
    { cid = "ch228000_00", label = "Undead" },
    { cid = "ch228002_00", label = "Stout Undead" },
    { cid = "ch228000_01", label = "Undead B" },
    { cid = "ch228001_00", label = "Undead C" },
    { cid = "ch226000_00", label = "Skeleton" },
    { cid = "ch226000_01", label = "Skeleton Fighter" },
    { cid = "ch226001_01", label = "Skeleton Fighter 2" },
    { cid = "ch226001_03", label = "Skeleton Mage" },
    { cid = "ch226001_05", label = "Skeleton Warrior" },
    { cid = "ch226002_01", label = "Skeleton Fighter 3" },
}

local BOSS_ROSTER = {
    { cid = "ch227001_00", label = "Wight" },
    { cid = "ch227000_00", label = "Lich" },
    { cid = "ch226003_00", label = "Skeleton Lord" },
    { cid = "ch229000_00", label = "Dullahan" },
}

-- Common useful item IDs (best-effort; invalid IDs are skipped)
local TREASURE_POOLS = {
    common = {
        { id = 80, qty = 1, name = "Ferrystone" },       -- confirmed via teleport mod
        { id = 1, qty = 5, name = "Gold Pouch?" },
        { id = 35, qty = 3, name = "Potion?" },
        { id = 36, qty = 2, name = "Panacea?" },
        { id = 50, qty = 2, name = "Throwblast?" },
    },
    rare = {
        { id = 80, qty = 2, name = "Ferrystone x2" },
        { id = 2, qty = 1, name = "Wakestone Shard?" },
        { id = 3, qty = 1, name = "Wakestone?" },
        { id = 100, qty = 1, name = "Rare Material?" },
    },
}

local default_config = {
    area_index = 1,
    zombie_count = 18,
    boss_count = 3,
    chest_count = 5,
    spawn_radius = 14.0,
    clear_monsters = true,
    auto_hostile = true,
    include_dullahan = false,
    show_chest_markers = true,
}

local config = json.load_file(MOD_NAME .. ".json") or default_config
for k, v in pairs(default_config) do
    if config[k] == nil then config[k] = v end
end

local function save_config()
    json.dump_file(MOD_NAME .. ".json", config)
end

local CharacterManager = nil
local GenerateManager = nil
local FerrystoneController = nil
local ItemManager = nil
local scene = nil
local enemy_catalog = nil

local chara_id_enum = {}
local pending = {}
local spawned = {}
local chests = {}
local status_msg = ""
local prevent_ferry_consume = false
local repopulate_at = nil
local area_names = {}
for _, a in ipairs(AREAS) do table.insert(area_names, a.name) end

local function refresh_singletons()
    CharacterManager = CharacterManager or sdk.get_managed_singleton("app.CharacterManager")
    GenerateManager = GenerateManager or sdk.get_managed_singleton("app.GenerateManager")
    FerrystoneController = FerrystoneController or sdk.get_managed_singleton("app.FerrystoneFlowController")
    ItemManager = ItemManager or sdk.get_managed_singleton("app.ItemManager")
    if not scene then
        scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    end
    if GenerateManager and not enemy_catalog then
        pcall(function()
            enemy_catalog = GenerateManager._CatalogCtrl._EnemyCatalog:get_field("<MergedCatalog>k__BackingField")
        end)
    end
end

local function get_player()
    refresh_singletons()
    if not CharacterManager then return nil end
    return CharacterManager:get_ManualPlayer()
end

local function resolve_chara_id(cid_name)
    if chara_id_enum[cid_name] then return chara_id_enum[cid_name] end
    local t = sdk.find_type_definition("app.CharacterID")
    if not t then return nil end
    local field = t:get_field(cid_name)
    if field then
        local val = field:get_data(nil)
        chara_id_enum[cid_name] = val
        return val
    end
    return nil
end

local function write_valuetype(parent_obj, offset, value)
    local value_type = value.type or (value.get_type_definition and value:get_type_definition())
    for i = 0, value_type:get_valuetype_size() - 1 do
        parent_obj:write_byte(offset + i, value:read_byte(i))
    end
end

local function teleport_to(position_str)
    refresh_singletons()
    local player = get_player()
    if not player or not FerrystoneController then
        status_msg = "Cannot teleport (player/ferrystone unavailable)"
        return false
    end
    local x, y, z = tostring(position_str):match("([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)")
    if not x then
        status_msg = "Could not parse teleport position"
        return false
    end
    local transform = player:get_GameObject():get_Transform()
    local destination = ValueType.new(sdk.find_type_definition("via.vec3"))
    destination.x, destination.y, destination.z = tonumber(x), tonumber(y), tonumber(z)
    local setter = transform:get_type_definition():get_method("set_UniversalPosition(via.vec3)")
    if not setter then
        status_msg = "set_UniversalPosition is missing"
        return false
    end
    setter:call(transform, destination)
    status_msg = "Teleported to undead cave"
    return true
end

local function clear_ambient_monsters()
    refresh_singletons()
    if not GenerateManager then return end
    pcall(function()
        GenerateManager._InstanceInfoManager:requestDestroyAllInstance(3)
    end)
end

local function destroy_spawned()
    refresh_singletons()
    for i = #spawned, 1, -1 do
        local entry = spawned[i]
        pcall(function()
            if entry.g_info and GenerateManager then
                GenerateManager:call(
                    "requestDestroy(app.GenerateInfo.GenerateInfoContainer, System.Boolean, System.Boolean, System.Boolean, System.Boolean)",
                    entry.g_info, false, false, false, false
                )
            end
            if entry.enemy and entry.enemy:get_Valid() then
                entry.enemy:destroy(entry.enemy)
            end
        end)
        table.remove(spawned, i)
    end
    pending = {}
    chests = {}
    status_msg = "Cleared undead cave spawns"
end

local function get_component(go, typename)
    if not go then return nil end
    local t = sdk.find_type_definition(typename)
    if not t then return nil end
    return go:call("getComponent(System.Type)", t:get_runtime_type())
end

local function make_hostile(chara, enemy)
    if not chara or not enemy then return end
    pcall(function()
        enemy:set_FolderSelf(scene:call("findFolder(System.String)", "Enemy"))
    end)
    pcall(function()
        local ui_xform = enemy:get_Transform():find("ui020601")
        if ui_xform then
            local em_ui = get_component(ui_xform:get_GameObject(), "app.ui020601")
            if em_ui then
                em_ui.IsHostile = true
                em_ui.IsReqDisp = true
                em_ui:get_GameObject():set_DrawSelf(true)
                em_ui:get_GameObject():set_UpdateSelf(true)
            end
        end
    end)
    pcall(function()
        chara:get_AIDecisionMaker():get_DecisionModule():requestSkipThink()
    end)
end

local function get_pfb_ctrl(chara_id)
    refresh_singletons()
    if not enemy_catalog or not chara_id then return nil end
    local ok, ctrl = pcall(function()
        local item = enemy_catalog:get_Item(chara_id)
        if item then return item:get_Item() end
        return nil
    end)
    if ok then return ctrl end
    return nil
end

local function prefab_path_for(cid_name)
    local family = cid_name:match("^(ch%d%d%d)")
    if not family then return nil end
    return string.format("AppSystem/ch/%s/prefab/%s.pfb", family, cid_name)
end

local function queue_spawn(cid_name, pos, yaw)
    refresh_singletons()
    if not GenerateManager or not scene then
        status_msg = "GenerateManager/scene not ready"
        return false
    end

    local chara_id = resolve_chara_id(cid_name)
    if not chara_id then
        status_msg = "Unknown CharacterID: " .. tostring(cid_name)
        return false
    end

    local path = prefab_path_for(cid_name)
    if not path then return false end

    local uni_pos = nil
    pcall(function()
        uni_pos = scene:toUniversalPosition(Vector3f.new(pos.x, pos.y, pos.z))
    end)
    if uni_pos == nil then
        status_msg = "Failed to convert spawn position"
        return false
    end

    local rot = nil
    pcall(function()
        local player = CharacterManager and CharacterManager:get_ManualPlayer()
        if player then
            local ctx = player:get_field("<PosRotContext>k__BackingField")
            if ctx and ctx.get_Rot then rot = ctx:get_Rot() end
            if rot == nil then rot = player:get_Transform():get_Rotation() end
        end
    end)
    if rot == nil then
        status_msg = "No spawn rotation"
        return false
    end

    local pfb = nil
    local i_info = nil
    local g_info = nil
    local ok_all, err_all = pcall(function()
        pfb = sdk.create_instance("via.Prefab"):add_ref()
        pfb:set_Path(path)
        pfb:set_Standby(true)

        i_info = sdk.create_instance("app.InstanceInfo"):add_ref()
        g_info = i_info:get_Container()
        if not g_info then error("get_Container nil") end

        local common = g_info._CommonInfo
        -- SkillMaker path: quaternion only — never assign float yaw to _ContextAngle
        common._ContextPosition = uni_pos
        common._ContextAngle = rot
        common._Category = 3
        g_info._StatusInfo["<ScaleRate>k__BackingField"] = 1.0
        g_info._StatusInfo._CustomCharaStatusID = 0
        g_info._CharaInfo._IsWanderMode = true
        g_info._CharaInfo._IsThinkStop = false
        common._ObjectID._SelectedCharacterID = chara_id
        if common._RequestID and common._RequestID.setCharacterID then
            common._RequestID:setCharacterID(chara_id)
        end
    end)
    if not ok_all then
        status_msg = "queue_spawn: " .. tostring(err_all)
        return false
    end

    table.insert(pending, {
        cid = cid_name,
        pfb = pfb,
        pfb_ctrl = nil,
        i_info = i_info,
        g_info = g_info,
        started = os.clock(),
    })
    return true
end

local function ring_position(center, index, total, radius, y_jitter)
    local angle = (index / math.max(total, 1)) * math.pi * 2.0
    local r = radius * (0.65 + (index % 3) * 0.15)
    return {
        x = center.x + math.cos(angle) * r,
        y = center.y + (y_jitter or 0),
        z = center.z + math.sin(angle) * r,
    }, angle + math.pi
end

local function try_give_item(item_id, qty)
    refresh_singletons()
    if not ItemManager or not item_id then return false end
    qty = qty or 1

    local attempts = {
        function() return ItemManager:call("addItem(System.Int32, System.Int32)", item_id, qty) end,
        function() return ItemManager:call("addItem(System.UInt32, System.Int32)", item_id, qty) end,
        function()
            local player = get_player()
            return ItemManager:call("addItem(System.Int32, System.Int32, app.Character)", item_id, qty, player)
        end,
        function()
            local player = get_player()
            return ItemManager:call("pickupItem(System.Int32, System.Int32, app.Character)", item_id, qty, player)
        end,
    }
    for _, fn in ipairs(attempts) do
        local ok = pcall(fn)
        if ok then return true end
    end
    return false
end

local function build_chest_loot(rare)
    local pool = rare and TREASURE_POOLS.rare or TREASURE_POOLS.common
    local picks = {}
    local count = rare and 3 or 2
    for i = 1, count do
        local entry = pool[((i + math.floor(os.clock() * 100) + i * 3) % #pool) + 1]
        table.insert(picks, { id = entry.id, qty = entry.qty, name = entry.name })
    end
    -- Always include a ferrystone on rare chests
    if rare then
        table.insert(picks, { id = 80, qty = 1, name = "Ferrystone" })
    end
    return picks
end

local function place_chests(center, radius, count)
    chests = {}
    for i = 1, count do
        local pos = select(1, ring_position(center, i - 1, count, radius * 0.85, 0.2))
        local rare = (i % 3 == 0)
        table.insert(chests, {
            pos = pos,
            rare = rare,
            looted = false,
            loot = build_chest_loot(rare),
            label = rare and "Ornate Chest" or "Treasure Chest",
        })
    end
end

local function open_chest(chest)
    if chest.looted then return end
    local given = 0
    for _, loot in ipairs(chest.loot) do
        if try_give_item(loot.id, loot.qty) then
            given = given + 1
        end
    end
    chest.looted = true
    if given > 0 then
        status_msg = string.format("Looted %s (%d item stacks)", chest.label, given)
    else
        -- Still mark looted so it doesn't spam; inventory API may vary by game version
        status_msg = string.format("Opened %s (loot API unavailable — use existing cave chests too)", chest.label)
    end
end

local function get_player_pos()
    local player = get_player()
    if not player then return nil end
    local ok, pos = pcall(function()
        return player:get_Transform():get_Position()
    end)
    if ok then return pos end
    return nil
end

local function update_chests()
    if #chests == 0 then return end
    local ppos = get_player_pos()
    if not ppos then return end

    for _, chest in ipairs(chests) do
        if not chest.looted then
            local dx = ppos.x - chest.pos.x
            local dy = ppos.y - chest.pos.y
            local dz = ppos.z - chest.pos.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist < 2.2 then
                open_chest(chest)
            end
        end
    end
end

local function draw_chest_markers()
    if not config.show_chest_markers then return end
    for _, chest in ipairs(chests) do
        if not chest.looted then
            local color = chest.rare and 0xFF22CCFF or 0xFF44FF88
            pcall(function()
                draw.world_text(chest.label .. " [walk near]", Vector3f.new(chest.pos.x, chest.pos.y + 1.2, chest.pos.z), color)
            end)
        end
    end
end

local function populate_cave()
    refresh_singletons()
    local area = AREAS[config.area_index] or AREAS[1]
    local center = area.center
    local radius = config.spawn_radius or area.radius

    destroy_spawned()
    if config.clear_monsters then
        clear_ambient_monsters()
    end

    local zombies = math.max(0, math.floor(config.zombie_count))
    local bosses = math.max(0, math.floor(config.boss_count))
    local chest_count = math.max(0, math.floor(config.chest_count))

    local boss_list = {}
    for _, b in ipairs(BOSS_ROSTER) do
        if b.cid ~= "ch229000_00" or config.include_dullahan then
            table.insert(boss_list, b)
        end
    end

    local queued = 0
    for i = 1, zombies do
        local roster = ZOMBIE_ROSTER[((i - 1) % #ZOMBIE_ROSTER) + 1]
        local pos, yaw = ring_position(center, i - 1, zombies, radius)
        if queue_spawn(roster.cid, pos, yaw) then queued = queued + 1 end
    end

    for i = 1, bosses do
        local roster = boss_list[((i - 1) % #boss_list) + 1]
        local pos, yaw = ring_position(center, i - 1, math.max(bosses, 1), radius * 0.35)
        if queue_spawn(roster.cid, pos, yaw) then queued = queued + 1 end
    end

    place_chests(center, radius, chest_count)
    status_msg = string.format("Spawning %d undead + %d bosses + %d chests at %s", zombies, bosses, chest_count, area.name)
end

local function go_dungeon()
    local area = AREAS[config.area_index] or AREAS[1]
    if teleport_to(area.position) then
        repopulate_at = os.clock() + 2.8
    end
end

local function ensure_teleport_location()
    -- Keep custom teleport entry available without duplicating built-ins
    local cfg_path = "rthomasv3\\teleportation_config.json"
    local cfg = json.load_file(cfg_path)
    if not cfg or not cfg.CustomTeleportLocations then return end
    for _, loc in ipairs(cfg.CustomTeleportLocations) do
        if loc.name == "Undead Cave Dungeon" then return end
    end
    table.insert(cfg.CustomTeleportLocations, {
        name = "Undead Cave Dungeon",
        position = "(-1433.19, 94.7102, -1304.27)",
    })
    json.dump_file(cfg_path, cfg)
end

sdk.hook(
    sdk.find_type_definition("app.ItemManager"):get_method("deleteItem"),
    function(args)
        if prevent_ferry_consume then
            prevent_ferry_consume = false
            local itemDeleted = sdk.to_int64(args[3])
            if itemDeleted == 80 then
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end
    end,
    nil
)

re.on_frame(function()
    refresh_singletons()

    if repopulate_at and os.clock() >= repopulate_at then
        repopulate_at = nil
        populate_cave()
    end

    update_chests()
    draw_chest_markers()

    for i = #pending, 1, -1 do
        local req = pending[i]
        if os.clock() - req.started > 20 then
            table.remove(pending, i)
        elseif not req.requested then
            local ready = false
            if req.pfb_ctrl then
                ready = true
            elseif req.pfb and req.pfb:get_Ready() then
                ready = true
            end
            if ready then
                local ok = pcall(function()
                    local ctrl = req.pfb_ctrl
                    if not ctrl then
                        ctrl = sdk.create_instance("app.PrefabController"):add_ref()
                        ctrl._Item = req.pfb
                    end
                    GenerateManager:call(
                        "requestCreateInstance(app.PrefabController, app.GenerateInfo.GenerateInfoContainer, System.Int32, app.InstanceInfo, System.Action`2<app.PrefabInstantiateResults,app.DummyArg>, System.Action`2<app.PrefabInstantiateResults,app.DummyArg>)",
                        ctrl, req.g_info, 0, req.i_info, 0, 0
                    )
                end)
                req.requested = ok
                if not ok then table.remove(pending, i) end
            end
        else
            local enemy = req.i_info["<Instance>k__BackingField"]
            local chara = req.i_info["<Chara>k__BackingField"]
            if enemy and chara then
                if config.auto_hostile then
                    make_hostile(chara, enemy)
                end
                pcall(function()
                    GenerateManager:call("app.GenerateManager.prepareSound(app.Character)", chara)
                end)
                table.insert(spawned, {
                    cid = req.cid,
                    enemy = enemy,
                    chara = chara,
                    g_info = req.g_info,
                    i_info = req.i_info,
                })
                table.remove(pending, i)
            end
        end
    end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Undead Cave Dungeon") then return end

    imgui.text("Repurposes a cave/ruins into an undead dungeon.")
    imgui.text_colored(status_msg ~= "" and status_msg or "Ready", 0xFFAAD4FF)

    local changed = false
    changed, config.area_index = imgui.combo("##UndeadArea", config.area_index, area_names)
    imgui.same_line()
    imgui.text("Cave Area")

    changed, config.zombie_count = imgui.slider_int("Zombies / Skeletons##ZCount", config.zombie_count, 0, 40)
    changed, config.boss_count = imgui.slider_int("Bosses##BCount", config.boss_count, 0, 6)
    changed, config.chest_count = imgui.slider_int("Treasure Chests##CCount", config.chest_count, 0, 12)
    changed, config.spawn_radius = imgui.slider_float("Spawn Radius##URadius", config.spawn_radius, 6.0, 30.0)
    changed, config.clear_monsters = imgui.checkbox("Clear ambient monsters##UClear", config.clear_monsters)
    changed, config.auto_hostile = imgui.checkbox("Force hostile on spawn##UHostile", config.auto_hostile)
    changed, config.include_dullahan = imgui.checkbox("Include Dullahan boss##UDull", config.include_dullahan)
    changed, config.show_chest_markers = imgui.checkbox("Show chest markers##UMarkers", config.show_chest_markers)

    if changed then save_config() end

    imgui.spacing()
    if imgui.button("Enter Dungeon (Teleport + Populate)##UGo") then
        ensure_teleport_location()
        go_dungeon()
        save_config()
    end
    imgui.same_line()
    if imgui.button("Populate Cave##UPop") then
        populate_cave()
        save_config()
    end

    if imgui.button("Teleport Only##UTel") then
        ensure_teleport_location()
        local area = AREAS[config.area_index] or AREAS[1]
        teleport_to(area.position)
    end
    imgui.same_line()
    if imgui.button("Clear Spawns##UClr") then
        destroy_spawned()
    end

    imgui.spacing()
    local unlooted = 0
    for _, c in ipairs(chests) do if not c.looted then unlooted = unlooted + 1 end end
    imgui.text(string.format("Active undead: %d | Chests left: %d", #spawned, unlooted))
    imgui.text("Default: Ancient Ruins — zombies, bosses, treasure caches.")
    imgui.text("Walk into glowing chest markers to loot.")

    imgui.tree_pop()
end)

pcall(ensure_teleport_location)
log.info("[" .. MOD_NAME .. "] loaded — REFramework UI > Script Generated UI > Undead Cave Dungeon")

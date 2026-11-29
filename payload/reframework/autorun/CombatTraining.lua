--[[
  Combat Training Arena
  Repurposes Borderwatch Outpost as a combat training ground.
  Spawns hostile Lost Mercenary "guards" and Rogue human NPCs for combat practice.
  Requires REFramework. Install via Fluffy Mod Manager.
]]

local MOD_NAME = "CombatTraining"

local AREAS = {
    {
        name = "Borderwatch Outpost",
        position = "360.551, 202.090, -2523.438",
        center = { x = 360.551, y = 202.090, z = -2523.438 },
        radius = 10.0,
    },
    {
        name = "Checkpoint Rest Town",
        position = "-1925.309, 236.477, -917.067",
        center = { x = -1925.309, y = 236.477, z = -917.067 },
        radius = 12.0,
    },
    {
        name = "Melve Square",
        position = "140.602, 153.463, -2121.792",
        center = { x = 140.602, y = 153.463, z = -2121.792 },
        radius = 10.0,
    },
}

-- Lost Mercenaries read as armored soldiers / "guards"; Rogues as hostile human NPCs.
local GUARD_ROSTER = {
    { cid = "ch230001_01", label = "Guard (Fighter)" },
    { cid = "ch230001_05", label = "Guard (Warrior)" },
    { cid = "ch230002_01", label = "Guard (Fighter B)" },
    { cid = "ch230002_05", label = "Guard (Warrior B)" },
}

local HUMAN_NPC_ROSTER = {
    { cid = "ch230000_01", label = "Human NPC (Fighter)" },
    { cid = "ch230000_02", label = "Human NPC (Archer)" },
    { cid = "ch230000_03", label = "Human NPC (Mage)" },
    { cid = "ch230000_04", label = "Human NPC (Thief)" },
    { cid = "ch230001_02", label = "Mercenary (Archer)" },
    { cid = "ch230001_03", label = "Mercenary (Mage)" },
    { cid = "ch230001_04", label = "Mercenary (Thief)" },
    { cid = "ch230001_06", label = "Mercenary (Sorcerer)" },
}

local default_config = {
    area_index = 1,
    guard_count = 6,
    human_count = 8,
    spawn_radius = 10.0,
    clear_monsters = true,
    auto_hostile = true,
}

local config = json.load_file(MOD_NAME .. ".json") or default_config
for k, v in pairs(default_config) do
    if config[k] == nil then config[k] = v end
end

local function save_config()
    json.dump_file(MOD_NAME .. ".json", config)
end

local CharacterManager = sdk.get_managed_singleton("app.CharacterManager")
local GenerateManager = sdk.get_managed_singleton("app.GenerateManager")
local FerrystoneController = sdk.get_managed_singleton("app.FerrystoneFlowController")
local scene = nil

local chara_id_enum = {}
local pending = {}
local spawned = {}
local status_msg = ""
local prevent_ferry_consume = false
local repopulate_at = nil
local area_names = {}
for _, a in ipairs(AREAS) do table.insert(area_names, a.name) end

local function refresh_singletons()
    CharacterManager = CharacterManager or sdk.get_managed_singleton("app.CharacterManager")
    GenerateManager = GenerateManager or sdk.get_managed_singleton("app.GenerateManager")
    FerrystoneController = FerrystoneController or sdk.get_managed_singleton("app.FerrystoneFlowController")
    if not scene then
        scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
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

local function parse_position_string(position, type_def)
    local x, y, z = tostring(position):match("([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)")
    if not x then return nil end
    local vec = ValueType.new(type_def or sdk.find_type_definition("via.vec3"))
    vec.x, vec.y, vec.z = tonumber(x), tonumber(y), tonumber(z)
    return vec
end

local function teleport_to(position_str)
    refresh_singletons()
    local player = get_player()
    if not player or not FerrystoneController then
        status_msg = "Cannot teleport (player/ferrystone unavailable)"
        return false
    end
    local teleportPosition = parse_position_string(position_str, sdk.find_type_definition("via.vec3"))
    if not teleportPosition then
        status_msg = "Could not parse teleport position"
        return false
    end
    local transform = player:get_GameObject():get_Transform()
    local setter = transform:get_type_definition():get_method("set_UniversalPosition(via.vec3)")
    if not setter then
        status_msg = "set_UniversalPosition is missing"
        return false
    end
    setter:call(transform, teleportPosition)
    status_msg = "Teleported to training area"
    return true
end

local function clear_ambient_monsters()
    refresh_singletons()
    if not GenerateManager then return end
    -- Category indices used by Enemy Spawner: 2 StrayPawn, 3 Monster, 4 NPC, 5 Gimmick, 6 Other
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
    status_msg = "Cleared training enemies"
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
        local human = chara:get_Human()
        if human and human.HumanEnemyController then
            -- ensure AI is thinking / combat-capable
            chara:get_AIDecisionMaker():get_DecisionModule():requestSkipThink()
        end
    end)
    pcall(function()
        local warp = chara.CharaEditWarpCtrl
        if warp then
            warp:call("buildPartsFromCh230(System.Byte, System.Byte)", math.random(1, 255), math.random(1, 255))
        end
    end)
end

local function queue_spawn(cid_name, pos, yaw)
    refresh_singletons()
    if not GenerateManager or not scene then
        status_msg = "GenerateManager/scene not ready"
        return
    end

    local chara_id = resolve_chara_id(cid_name)
    if not chara_id then
        status_msg = "Unknown CharacterID: " .. tostring(cid_name)
        return
    end

    local pfb_path = string.format("AppSystem/ch/ch230/prefab/%s.pfb", cid_name)
    local pfb = sdk.create_instance("via.Prefab"):add_ref()
    pfb:set_Path(pfb_path)
    pfb:set_Standby(true)

    local i_info = sdk.create_instance("app.InstanceInfo"):add_ref()
    local g_info = sdk.create_instance("app.GenerateInfo.GenerateInfoContainer"):add_ref()

    local uni_pos = scene:toUniversalPosition(Vector3f.new(pos.x, pos.y, pos.z))
    g_info._CommonInfo._ContextPosition = uni_pos
    g_info._CommonInfo._ContextAngle = yaw or 0.0
    g_info._CommonInfo._Category = 3 -- Monster/Enemy category
    g_info._StatusInfo["<ScaleRate>k__BackingField"] = 1.0
    g_info._StatusInfo._CustomCharaStatusID = 0
    g_info._CharaInfo._IsWanderMode = true
    g_info._CharaInfo._IsThinkStop = false
    g_info._CommonInfo._ObjectID._SelectedCharacterID = chara_id
    g_info._CommonInfo._RequestID:setCharacterID(chara_id)

    table.insert(pending, {
        cid = cid_name,
        pfb = pfb,
        i_info = i_info,
        g_info = g_info,
        started = os.clock(),
    })
end

local function ring_position(center, index, total, radius)
    local angle = (index / total) * math.pi * 2.0
    return {
        x = center.x + math.cos(angle) * radius,
        y = center.y,
        z = center.z + math.sin(angle) * radius,
    }, angle + math.pi -- face inward
end

local function populate_training_ground()
    refresh_singletons()
    local area = AREAS[config.area_index] or AREAS[1]
    local center = area.center
    local radius = config.spawn_radius or area.radius

    destroy_spawned()

    if config.clear_monsters then
        clear_ambient_monsters()
    end

    local guards = math.max(0, math.floor(config.guard_count))
    local humans = math.max(0, math.floor(config.human_count))
    local total = guards + humans
    if total <= 0 then
        status_msg = "Nothing to spawn (counts are 0)"
        return
    end

    local idx = 0
    for i = 1, guards do
        idx = idx + 1
        local roster = GUARD_ROSTER[((i - 1) % #GUARD_ROSTER) + 1]
        local pos, yaw = ring_position(center, idx - 1, total, radius)
        queue_spawn(roster.cid, pos, yaw)
    end
    for i = 1, humans do
        idx = idx + 1
        local roster = HUMAN_NPC_ROSTER[((i - 1) % #HUMAN_NPC_ROSTER) + 1]
        local pos, yaw = ring_position(center, idx - 1, total, radius * 0.7)
        queue_spawn(roster.cid, pos, yaw)
    end

    status_msg = string.format("Spawning %d guards + %d humans at %s", guards, humans, area.name)
end

local function go_train()
    local area = AREAS[config.area_index] or AREAS[1]
    if teleport_to(area.position) then
        -- delay populate slightly so the player lands first
        repopulate_at = os.clock() + 2.5
    end
end

-- Don't consume a ferrystone when we teleport for training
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
        populate_training_ground()
    end

    for i = #pending, 1, -1 do
        local req = pending[i]
        if os.clock() - req.started > 15 then
            table.remove(pending, i)
        elseif not req.requested and req.pfb:get_Ready() then
            local ok = pcall(function()
                local pfb_ctrl = sdk.create_instance("app.PrefabController"):add_ref()
                pfb_ctrl._Item = req.pfb
                GenerateManager:call(
                    "requestCreateInstance(app.PrefabController, app.GenerateInfo.GenerateInfoContainer, System.Int32, app.InstanceInfo, System.Action`2<app.PrefabInstantiateResults,app.DummyArg>, System.Action`2<app.PrefabInstantiateResults,app.DummyArg>)",
                    pfb_ctrl, req.g_info, 0, req.i_info, 0, 0
                )
            end)
            req.requested = ok
            if not ok then table.remove(pending, i) end
        elseif req.requested then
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
    if not imgui.tree_node("Combat Training Arena") then return end

    imgui.text("Repurposes an existing area into a human combat training ground.")
    imgui.text_colored(status_msg ~= "" and status_msg or "Ready", 0xFFAAFFAA)

    local changed = false
    changed, config.area_index = imgui.combo("Training Area", config.area_index, area_names)
    changed, config.guard_count = imgui.slider_int("Guards (Lost Mercenary)", config.guard_count, 0, 20)
    changed, config.human_count = imgui.slider_int("Human NPCs (Rogues/Mercs)", config.human_count, 0, 24)
    changed, config.spawn_radius = imgui.slider_float("Spawn Radius", config.spawn_radius, 4.0, 25.0)
    changed, config.clear_monsters = imgui.checkbox("Clear ambient monsters on populate", config.clear_monsters)
    changed, config.auto_hostile = imgui.checkbox("Force hostile on spawn", config.auto_hostile)

    if changed then save_config() end

    imgui.spacing()
    if imgui.button("Go Train (Teleport + Populate)") then
        go_train()
        save_config()
    end
    imgui.same_line()
    if imgui.button("Populate Here / Area") then
        populate_training_ground()
        save_config()
    end

    if imgui.button("Teleport Only") then
        local area = AREAS[config.area_index] or AREAS[1]
        teleport_to(area.position)
    end
    imgui.same_line()
    if imgui.button("Clear Training Enemies") then
        destroy_spawned()
    end

    imgui.spacing()
    imgui.text(string.format("Active training spawns: %d", #spawned))
    imgui.text("Default area: Borderwatch Outpost (military yard).")
    imgui.text("Guards = Lost Mercenary Fighter/Warrior.")
    imgui.text("Human NPCs = Rogues + mixed mercenary vocations.")

    imgui.tree_pop()
end)

log.info("[" .. MOD_NAME .. "] loaded — open REFramework UI > Script Generated UI > Combat Training Arena")

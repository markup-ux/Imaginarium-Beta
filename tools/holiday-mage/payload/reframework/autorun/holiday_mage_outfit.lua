-- Optional per-character material add-on for the Holiday Mage Transmogify preset.
local materials = json.load_file("Transmogify/holiday_mage_materials.json")
if type(materials) ~= "table" then return end

local preset = "Holiday Mage"
local settings_path = "Transmogify/settings_v4.json"
local mesh_type = sdk.find_type_definition("via.render.Mesh")
local set_texture = mesh_type and mesh_type:get_method(
    "setMaterialTexture(System.UInt32, System.UInt32, via.render.TextureResourceHolder)")
if not set_texture then
    log.warn("[Holiday Mage] The game does not expose per-mesh texture replacement.")
    return
end

local getters = {"get_HelmObj()", "get_HelmSubObj()", "get_FacewearObj()",
    "get_TopsBdObj()", "get_TopsBdSubObj()", "get_TopsAmObj()", "get_TopsAmSubObj()",
    "get_TopsWbObj()", "get_TopsWbSubObj()", "get_PantsLgObj()", "get_PantsLgSubObj()"}
local slots = {"playerSetName", "pawnSetName", "pawnSetName2", "pawnSetName3"}
local palette = {{1, .036, .089}, {.051, 1, .224}, {1, .307, .020}, {.187, .107, 1}}
local holders, running = {}, {}
local original, next_update, last_error, installed = false, 0, nil, nil
local settings, next_settings = nil, 0
local utils

local function resource(path)
    if holders[path] == nil then
        local native = sdk.create_resource("via.render.TextureResource", path)
        holders[path] = native and native:create_holder("via.render.TextureResourceHolder"):add_ref() or false
    end
    return holders[path]
end

local function material_path(mesh)
    local holder = mesh:get_Material()
    local path = holder and holder:get_ResourcePath()
    return path and path:lower()
end

local function ready(mesh)
    return mesh and mesh:get_Valid() and mesh:get_MeshReady() and mesh:get_MaterialReady()
end

local function write(row, mesh, value)
    if row.texture then
        set_texture:call(mesh, row.material, row.index, value)
    elseif row.scalar then
        mesh:setMaterialFloat(row.material, row.index, value)
    else
        mesh:setMaterialFloat4(row.material, row.index, value)
    end
end

local function release(keep)
    for address, entry in pairs(running) do
        if not keep[address] then
            local mesh = entry.mesh
            if not mesh:get_Valid() then
                running[address] = nil
            elseif ready(mesh) then
                if material_path(mesh) == entry.path then
                    for _, row in ipairs(entry.rows) do write(row, mesh, row.original) end
                end
                running[address] = nil
            end
        end
    end
end

local function collect(mesh, path, variants)
    local entry = {mesh = mesh, path = path, rows = {}}
    for material = 0, mesh:get_MaterialNum() - 1 do
        local name = mesh:getMaterialName(material)
        local variant = variants[name]
        if variant then
            for ordinal = 0, mesh:getMaterialTextureNum(material) - 1 do
                local slot = mesh:getMaterialTextureName(material, ordinal)
                local target = variant.textures[slot]
                if target then
                    local replacement = resource(target)
                    local old = mesh:getMaterialTexture(material, ordinal)
                    if replacement and old then
                        local index = mesh:getMaterialVariableIndex(material, utils.MurmurHash(slot))
                        entry.rows[#entry.rows + 1] = {texture = true, material = material,
                            index = (index and index ~= 255) and index or ordinal, original = old:add_ref(), value = replacement}
                    end
                end
            end
            for index = 0, mesh:getMaterialVariableNum(material) - 1 do
                local field = mesh:getMaterialVariableName(material, index)
                local value = variant.parameters[field]
                if value then
                    local kind = mesh:getMaterialVariableType(material, index)
                    local scalar = #value == 1
                    if kind == (scalar and 1 or 4) then
                        local old = scalar and mesh:getMaterialFloat(material, index) or mesh:getMaterialFloat4(material, index)
                        local animated = name == "wp07_015_0_1_mat" and field:find("^EmissiveColor[12]$")
                        entry.rows[#entry.rows + 1] = {material = material, index = index,
                            scalar = scalar, original = old, pulse = animated,
                            value = scalar and value[1] or Vector4f.new(table.unpack(value))}
                    end
                end
            end
        end
    end
    return entry
end

local function outfit(object, wanted, now)
    if not object or not object:get_Valid() then return end
    local mesh = utils.GetObjectComponent(object, "via.render.Mesh")
    if not ready(mesh) then return end
    local path = material_path(mesh)
    local variants = path and materials[path]
    if not variants then return end
    local address = mesh:get_address()
    if wanted[address] then return end
    wanted[address] = true
    local entry = running[address]
    if not entry or entry.path ~= path then
        entry = collect(mesh, path, variants)
        running[address] = entry
        for _, row in ipairs(entry.rows) do write(row, mesh, row.value) end
    end
    if path:find("/wp07_017.mdf2", 1, true) then
        local position = now / 1.8
        local step = math.floor(position)
        local blend = math.max(0, (position - step - .68) / .32)
        blend = blend * blend * (3 - 2 * blend)
        local a, b = palette[step % #palette + 1], palette[(step + 1) % #palette + 1]
        local color = Vector4f.new(a[1] + (b[1] - a[1]) * blend, a[2] + (b[2] - a[2]) * blend,
            a[3] + (b[3] - a[3]) * blend, 1)
        for _, row in ipairs(entry.rows) do
            if row.pulse then write(row, mesh, color) end
        end
    end
end

local function update(now)
    if now >= next_settings then
        settings = json.load_file(settings_path)
        next_settings = now + .5
    end
    installed = settings and settings.enabled and settings.playerSetName == preset
    if not installed then original = false end
    local wanted = {}
    if settings and settings.enabled then
        utils = utils or require("_TransmogifyUtils/utils")
        for i, slot in ipairs(slots) do
            if settings[slot] == preset and (i ~= 1 or not original) then
                local character
                if utils.GetPartyMember then
                    character = utils.GetPartyMember(i - 1)
                elseif i == 1 and utils.GetPlayer then
                    character = utils.GetPlayer()
                elseif i == 2 and utils.GetMainPawn then
                    character = utils.GetMainPawn()
                end
                if character and character:get_Valid() then
                    local swapper = character:get_HumanPartSwapper()
                    if swapper and not swapper:get_PartBeingSwapping() then
                        for _, getter in ipairs(getters) do outfit(swapper:call(getter), wanted, now) end
                        for _, getter in ipairs({"get_RightWeapon", "get_LeftWeapon"}) do
                            local weapon = character:call(getter)
                            if weapon and weapon:get_Valid() then outfit(weapon:get_GameObject(), wanted, now) end
                        end
                    end
                end
            end
        end
    end
    release(wanted)
end

HolidayMageOutfit = {
    GetHolidayComparisonState = function() return original, installed == true end,
    RequestHolidayComparison = function(value)
        original = value == true
        next_update = 0
    end,
}

re.on_frame(function()
    local now = os.clock()
    if now < next_update then return end
    next_update = now + .15
    local ok, reason = pcall(update, now)
    if not ok and reason ~= last_error then log.warn("[Holiday Mage] " .. tostring(reason)) end
    last_error = not ok and reason or nil
end)

re.on_script_reset(function()
    pcall(release, {})
    HolidayMageOutfit = nil
end)

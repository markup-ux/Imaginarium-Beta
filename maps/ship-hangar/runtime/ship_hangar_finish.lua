local api = {}

local groups = {"Floors", "Ships", "Walls", "All"}
local state = {
    index = 1,
    touched = {},
    values = {
        Floors = {rough = 0.38, metal = 0.36, specular = 0.16, fresnel = 0.00},
        Ships = {rough = 0.07, metal = 0.00, specular = 0.64, fresnel = 0.72},
        Walls = {rough = 0.90, metal = 0.00, specular = 0.03, fresnel = 0.00},
        All = {rough = 0.38, metal = 0.36, specular = 0.16, fresnel = 0.00},
    },
    authored = {},
}

local function role_of(part)
    local leaf = part:match("([^/]+)$") or part
    return leaf:match("^(.-)_detail_%d+$") or leaf
end

local function group_of(role)
    if role:find("floor", 1, true) or role == "deck" or role == "deck_dark" then return "Floors" end
    if role:find("hull_", 1, true) == 1 or role == "glass" or role == "lance_paint"
        or role == "seat" or role == "interior" then
        return "Ships"
    end
    return "Walls"
end

local function bindings(model)
    if model.finish_bindings or not model.component then return model.finish_bindings end
    local found = {}
    local ok = pcall(function()
        local component = model.component
        for slot = 0, component:get_MaterialNum() - 1 do
            local vars = {}
            for index = 0, component:getMaterialVariableNum(slot) - 1 do
                local name = component:getMaterialVariableName(slot, index)
                if name == "Roughness" then vars.rough = index
                elseif name == "Metallic" then vars.metal = index
                elseif name == "SpecularReflectance" then vars.specular = index
                elseif name == "BlendRate_BaseColor_Fresnel" then vars.fresnel = index end
            end
            if vars.rough or vars.metal or vars.specular then
                found[#found + 1] = {slot = slot, vars = vars}
            end
        end
    end)
    if ok and #found > 0 then model.finish_bindings = found end
    return model.finish_bindings
end

local function write_values(model, values)
    local slots = bindings(model)
    if not slots then return false end
    local ok = pcall(function()
        for _, binding in ipairs(slots) do
            local vars = binding.vars
            if vars.rough then
                assert(model.component:setMaterialFloat(binding.slot, vars.rough, values.rough) ~= false)
            end
            if vars.metal then
                assert(model.component:setMaterialFloat(binding.slot, vars.metal, values.metal) ~= false)
            end
            if vars.specular then
                assert(model.component:setMaterialFloat(binding.slot, vars.specular, values.specular) ~= false)
            end
            if vars.fresnel and values.fresnel ~= nil then
                assert(model.component:setMaterialFloat(binding.slot, vars.fresnel, values.fresnel) ~= false)
            end
        end
    end)
    return ok
end

local function read_values(model)
    local slots = bindings(model)
    local binding = slots and slots[1]
    if not binding then return nil end
    local values = {}
    local ok = pcall(function()
        local vars = binding.vars
        if vars.rough then values.rough = model.component:getMaterialFloat(binding.slot, vars.rough) end
        if vars.metal then values.metal = model.component:getMaterialFloat(binding.slot, vars.metal) end
        if vars.specular then values.specular = model.component:getMaterialFloat(binding.slot, vars.specular) end
        if vars.fresnel then values.fresnel = model.component:getMaterialFloat(binding.slot, vars.fresnel) end
    end)
    if not ok or values.rough == nil then return nil end
    return values
end

local function each_model(run, group, visit)
    local count = 0
    for _, model in ipairs(run.models or {}) do
        if model.material_state == "ready" then
            local kind = group_of(role_of(model.part or ""))
            if group == "All" or kind == group then
                if visit(model, kind) then count = count + 1 end
            end
        end
    end
    return count
end

local function remember(group, values)
    state.authored[group] = state.authored[group] or {
        rough = values.rough, metal = values.metal, specular = values.specular, fresnel = values.fresnel,
    }
end

local function seed(run, group)
    local row = state.values[group]
    if row.seeded then return end
    each_model(run, group, function(model)
        if row.seeded then return false end
        local live = read_values(model)
        if not live then return false end
        row.rough, row.metal, row.specular = live.rough, live.metal, live.specular
        if live.fresnel ~= nil then row.fresnel = live.fresnel end
        row.seeded = true
        remember(group, row)
        return true
    end)
end

local function chosen_group(kind)
    if state.touched[kind] and (not state.touched.All or state.touched[kind] >= state.touched.All) then
        return kind
    end
    if state.touched.All then return "All" end
    return nil
end

function api.follow(run, model)
    if not run or not run.entry or run.entry.map ~= "ship_hangar" or not model then return end
    local group = chosen_group(group_of(role_of(model.part or "")))
    if group then write_values(model, state.values[group]) end
end

function api.draw(run)
    if not run or not run.entered or not run.entry or run.entry.map ~= "ship_hangar" then return end
    if not imgui.tree_node("Surface finish") then return end
    local changed, index = imgui.combo("Surface", state.index, groups)
    if changed then state.index = index end
    local group = groups[state.index] or "Floors"
    seed(run, group)
    local row = state.values[group]
    imgui.text("Finish for every " .. group:lower() .. " surface. Reflectivity is how strongly it mirrors the room.")
    local rough_changed, rough = imgui.slider_float("Roughness##yard", row.rough, 0, 1, "%.2f")
    local metal_changed, metal = imgui.slider_float("Metallic##yard", row.metal, 0, 1, "%.2f")
    local specular_changed, specular = imgui.slider_float("Specular##yard", row.specular, 0, 1, "%.2f")
    local fresnel_changed, fresnel = imgui.slider_float("Reflectivity##yard", row.fresnel or 0, 0, 1, "%.2f")
    if rough_changed then row.rough = rough end
    if metal_changed then row.metal = metal end
    if specular_changed then row.specular = specular end
    if fresnel_changed then row.fresnel = fresnel end
    if rough_changed or metal_changed or specular_changed or fresnel_changed then
        state.touched[group] = os.clock()
        local count = each_model(run, group, function(model)
            return write_values(model, row)
        end)
        imgui.text(("Applied to %d surfaces"):format(count))
    end
    if imgui.button("Reset " .. group:lower()) then
        local authored = state.authored[group] or row
        row.rough, row.metal, row.specular, row.fresnel = authored.rough, authored.metal, authored.specular, authored.fresnel or 0
        state.touched[group] = os.clock()
        each_model(run, group, function(model)
            return write_values(model, row)
        end)
    end
    imgui.tree_pop()
end

return api

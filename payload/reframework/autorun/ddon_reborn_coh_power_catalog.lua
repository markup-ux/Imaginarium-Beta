local actions = require("coh_power_actions")
local FILE = "coh-powers/powers.json"
local PAGE_SIZE = 30
local scopes = {"Player categories", "All compiled records", "Playable tests"}
local source_types = {[0] = "Active", "Automatic", "Toggle", "Enhancement", "Inspiration", "Global enhancement"}
local scope, category, archetype, sort, page = 1, 1, 1, 1, 1
local search = ""
local selected, data, issue, feedback
local category_ids, category_labels, archetypes
local matches, generation

local function load()
    local ok, result = pcall(json.load_file, FILE)
    if not ok or type(result) ~= "table" or result.schema ~= 1 or type(result.powers) ~= "table"
        or result.power_count ~= #result.powers or type(result.categories) ~= "table" or type(result.sets) ~= "table" then
        issue = "The Homecoming power catalog data could not be loaded."
        return
    end
    data, issue, matches, selected = result, nil, nil, nil
    category_ids, category_labels, archetypes = {false}, {"All categories"}, {"All archetypes"}
    local ids, names = {}, {}
    for id, info in pairs(data.categories) do
        ids[#ids + 1] = id
        for _, role in ipairs(info.archetypes) do names[role] = true end
    end
    table.sort(ids, function(a, b)
        local x, y = data.categories[a].label:lower(), data.categories[b].label:lower()
        return x == y and a < b or x < y
    end)
    for _, id in ipairs(ids) do
        category_ids[#category_ids + 1] = id
        category_labels[#category_labels + 1] = data.categories[id].label .. " (" .. id .. ")"
    end
    local ordered = {}
    for name in pairs(names) do ordered[#ordered + 1] = name end
    table.sort(ordered)
    for _, name in ipairs(ordered) do archetypes[#archetypes + 1] = name end
    category, archetype, page = 1, 1, 1
end

local function update_matches()
    generation = actions.revision()
    local tokens = {}
    for token in search:lower():gmatch("%S+") do tokens[#tokens + 1] = token end
    local role = archetype > 1 and archetypes[archetype]
    local allowed_categories = {}
    for id, info in pairs(data.categories) do
        if (not category_ids[category] or category_ids[category] == id) and (scope ~= 1 or info.player) then
            if not role then
                allowed_categories[id] = true
            else
                for _, name in ipairs(info.archetypes) do
                    if name == role then allowed_categories[id] = true end
                end
            end
        end
    end
    matches = {}
    for _, power in ipairs(data.powers) do
        local id, label, _, cat, set = table.unpack(power)
        if allowed_categories[cat] and (scope ~= 3 or actions.available(id)) then
            local matched = true
            if #tokens > 0 then
                local haystack = (id .. " " .. label .. " " .. data.categories[cat].label .. " " .. data.sets[set]):lower()
                for _, token in ipairs(tokens) do
                    if not haystack:find(token, 1, true) then matched = false; break end
                end
            end
            if matched then matches[#matches + 1] = power end
        end
    end
    if sort == 2 then table.sort(matches, function(a, b) return a[1]:lower() < b[1]:lower() end) end
    selected, feedback, page = nil, nil, 1
end

local function detail(power)
    local id, label, kind, category_id, set_id = table.unpack(power)
    imgui.text(label)
    imgui.text(data.categories[category_id].label .. " / " .. data.sets[set_id])
    imgui.text(id)
    imgui.text("Homecoming type  " .. (source_types[kind] or "Unknown"))
    if actions.available(id) then
        if imgui.button("Activate DD2 test##coh_power_activate") then
            local ok, accepted, reason = pcall(actions.activate, id)
            if ok then feedback = reason or (accepted and "DD2 test requested." or "The DD2 test could not start.")
            else
                if log then log.error("[CoH Power Catalog] " .. tostring(accepted)) end
                feedback = "The DD2 test returned an error."
            end
        end
    else
        imgui.text("DD2 test unavailable")
    end
    if feedback then imgui.text(feedback) end
end

re.on_draw_ui(function()
    if not imgui.tree_node("CoH Power Catalog") then return end
    if not data and not issue then load() end
    if issue then
        imgui.text(issue)
        if imgui.button("Reload catalog") then load() end
        imgui.tree_pop()
        return
    end

    local scope_changed, category_changed, class_changed, search_changed, sort_changed
    scope_changed, scope = imgui.combo("Scope", scope, scopes)
    category_changed, category = imgui.combo("Category", category, category_labels)
    class_changed, archetype = imgui.combo("Archetype", archetype, archetypes)
    search_changed, search = imgui.input_text("Search powers and sets", search)
    sort_changed, sort = imgui.combo("Sort", sort, {"Name", "Source ID"})
    if not matches or generation ~= actions.revision() or scope_changed or category_changed
        or class_changed or search_changed or sort_changed then update_matches() end

    imgui.text(("%d matches / %d Homecoming records"):format(#matches, data.power_count))
    if selected then detail(selected) end
    if #matches > 0 then
        local last = math.ceil(#matches / PAGE_SIZE)
        if last > 1 then
            local _, chosen = imgui.slider_int("Page", page, 1, last)
            page = chosen
        end
        for index = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, #matches) do
            local power = matches[index]
            local label = power[2] .. " / " .. data.sets[power[5]]
            if imgui.button(label .. "##coh_power_" .. power[1]) then
                selected, feedback = power, nil
            end
        end
    else
        imgui.text("No powers match these filters.")
    end
    imgui.tree_pop()
end)

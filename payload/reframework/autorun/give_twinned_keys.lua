-- Manually grant two Beorcan's Twinned Keys from the debug menu.
-- The stronghold depository door consumes two of them.
-- REFramework UI > Script Generated UI > Twinned Keys

local status = "Manual only. The button adds two keys to the current inventory."

local function note(msg)
    status = tostring(msg)
    pcall(function() log.info("[TwinnedKeys] " .. status) end)
end

local function player()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    if not manager then return nil end
    local who = nil
    pcall(function() who = manager:get_ManualPlayer() end)
    if not who then
        pcall(function() who = manager:get_field("<ManualPlayer>k__BackingField") end)
    end
    return who
end

local function item_name(param)
    local name = ""
    pcall(function() name = tostring(param:get_Name() or "") end)
    return name
end

local function give_two()
    local items = sdk.get_managed_singleton("app.ItemManager")
    local who = player()
    if not items or not who or not items._ItemDataDict then
        note("Load a character and wait for the item list before granting keys.")
        return
    end

    local give = sdk.find_type_definition("app.ItemManager"):get_method("getItem(System.Int32, System.Int32, app.Character)")
    if not give then
        note("Item grant method is missing.")
        return
    end

    local match_id, match_name = nil, nil
    local keys = {}
    local entries = items._ItemDataDict._entries
    if not entries then return end

    for _, slot in pairs(entries) do
        local param = slot and slot.value
        if param then
            local name = item_name(param)
            local lower = name:lower()
            if lower:find("twinn", 1, true) or (lower:find("beorcan", 1, true) and lower:find("key", 1, true)) then
                match_id = slot.key
                match_name = name
                break
            end
            if lower:find("key", 1, true) and #keys < 40 then
                keys[#keys + 1] = tostring(slot.key) .. " " .. name
            end
        end
    end

    if not match_id then
        note("Beorcan's Twinned Key was not in the item list.")
        pcall(function() json.dump_file("twinned_key.json", { status = status, keys = keys }) end)
        return
    end

    local ok, err = pcall(function()
        give:call(items, match_id, 2, who)
    end)
    if ok then
        note("Added 2 " .. match_name .. ". Close this door and open it again.")
    else
        note("Could not add the key: " .. tostring(err))
    end
    pcall(function()
        json.dump_file("twinned_key.json", { status = status, id = match_id, name = match_name })
    end)
end

re.on_draw_ui(function()
    if imgui.tree_node("Twinned Keys") then
        imgui.text(status)
        if imgui.button("Give two keys to current character") then
            local ok, err = pcall(give_two)
            if not ok then note("Could not add keys: " .. tostring(err)) end
        end
        imgui.tree_pop()
    end
end)

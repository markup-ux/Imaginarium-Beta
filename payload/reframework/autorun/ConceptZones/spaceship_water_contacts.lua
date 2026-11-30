local contacts = {}

local function read_component(component, character, to_map)
    if character then
        if not component:get_Valid() or component:get_IsDead() then return end
    elseif not component:get_Enabled() then
        return
    end
    local object = component:get_GameObject()
    if not object then return end
    local position = to_map(object:get_Transform():get_UniversalPosition())
    return position, (not character or component:get_IsGround()), object:get_address()
end

local function each_item(list, visit)
    if not list then return end
    local ok, count = pcall(function() return list:get_Count() end)
    if not ok or not count then
        ok, count = pcall(function() return list:get_Length() end)
    end
    if ok and count then
        for index = 0, count - 1 do
            local item = list:get_Item(index)
            if item then visit(item) end
        end
    end
end

local function scan(scene, near, to_map, player_id)
    local found, seen = {}, {[player_id] = true}
    local function consider(body, character)
        local ok, position, _, id = pcall(read_component, body, character, to_map)
        if ok and position and id and not seen[id] and near(position) then
            seen[id] = true
            found[#found + 1] = {component = body, character = character}
        end
    end
    pcall(function()
        local manager = sdk.get_managed_singleton("app.PawnManager")
        if not manager then return end
        local function pawn(item)
            local actor = item:call("get_CachedCharacter")
            if actor then consider(actor, true) end
        end
        local main = manager:get_field("_MainPawn")
        if main then pawn(main) end
        each_item(manager:get_field("_PartyPawnList"), pawn)
    end)
    for _, name in ipairs({"app.Character", "via.dynamics.RigidBodySet"}) do
        pcall(function()
            local kind = sdk.typeof(name)
            if not kind then return end
            local list = scene:call("findComponents(System.Type)", kind)
            each_item(list, function(body) consider(body, name == "app.Character") end)
        end)
    end
    return found
end

function contacts.update(state, water, scene, player, transform, now, to_map)
    local player_id = player:get_GameObject():get_address()
    water.track(state, player_id, to_map(transform:get_UniversalPosition()), player:get_IsGround(), now, true, false)
    if now >= (state.next_discovery or 0) then
        state.next_discovery = now + 0.75
        state.bodies = scan(scene, function(position) return water.near(state, position, 2) end, to_map, player_id)
    end
    for _, body in ipairs(state.bodies) do
        local ok, position, grounded, id = pcall(read_component, body.component, body.character, to_map)
        if ok and position and id and water.near(state, position, 1) then
            water.track(state, id, position, grounded, now, false, not body.character)
        end
    end
end

return contacts

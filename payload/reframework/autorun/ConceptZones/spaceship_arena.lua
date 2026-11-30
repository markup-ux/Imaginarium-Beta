local arena = {}

-- The outline comes from the walkable mesh, including the angled perimeter.
local function contains(outline, x, z)
    local inside = false
    local previous = outline[#outline]
    for _, vertex in ipairs(outline) do
        local ax, az = previous[1], previous[2]
        local bx, bz = vertex[1], vertex[2]
        local cross = (x - ax) * (bz - az) - (z - az) * (bx - ax)
        if math.abs(cross) < 1e-6 and x >= math.min(ax, bx) - 1e-6 and x <= math.max(ax, bx) + 1e-6
            and z >= math.min(az, bz) - 1e-6 and z <= math.max(az, bz) + 1e-6 then return true end
        if (az > z) ~= (bz > z) and x < ax + (bx - ax) * (z - az) / (bz - az) then
            inside = not inside
        end
        previous = vertex
    end
    return inside
end

function arena.new(layout)
    local cx, cz = 0, 0
    for _, p in ipairs(layout.outline) do cx, cz = cx + p[1], cz + p[2] end
    return {layout = layout, cx = cx / #layout.outline, cz = cz / #layout.outline,
        ceiling = layout.floor_y + (layout.flight_height or 28)}
end

function arena.can_launch(state, x, y, z)
    local layout = state.layout
    if math.abs(y - layout.floor_y) <= 0.65 and contains(layout.outline, x, z) then return true end
    for _, stair in ipairs(layout.stairs) do
        if y >= stair.min_y and y <= stair.max_y and contains(stair.outline, x, z) then return true end
    end
    return false
end

function arena.can_fight(state, p)
    return p.y >= state.layout.floor_y - 0.35 and p.y <= state.ceiling + 0.50
        and contains(state.layout.outline, p.x, p.z)
end

function arena.boundary_correction(state, p)
    local x, y, z = p.x, p.y, p.z
    if not contains(state.layout.outline, x, z) then
        local best = math.huge
        local previous = state.layout.outline[#state.layout.outline]
        for _, vertex in ipairs(state.layout.outline) do
            local ax, az = previous[1], previous[2]
            local dx, dz = vertex[1] - ax, vertex[2] - az
            local t = math.max(0, math.min(1, ((p.x - ax) * dx + (p.z - az) * dz) / (dx * dx + dz * dz)))
            local px, pz = ax + t * dx, az + t * dz
            local distance = (p.x - px)^2 + (p.z - pz)^2
            if distance < best then best, x, z = distance, px, pz end
            previous = vertex
        end
        -- A small inward margin avoids correcting several times at the same edge.
        x, z = x * 0.92 + state.cx * 0.08, z * 0.92 + state.cz * 0.08
    end
    if y < state.layout.floor_y - 0.18 then y = state.layout.floor_y end
    if y > state.ceiling then y = state.ceiling - 0.35 end
    if x ~= p.x or y ~= p.y or z ~= p.z then return {x = x, y = y, z = z} end
end

local function actor_transform(actor)
    return actor:get_GameObject():get_Transform()
end

local function find_boss(state, map_position, player_position, include_custom)
    local manager = sdk.get_managed_singleton("app.EnemyManager")
    local enemies = manager and manager:call("getAllEnemies()")
    if not enemies then return end
    local nearest, distance = nil, math.huge
    local entries = enemies.get_elements and enemies:get_elements()
    local count = entries and #entries or (enemies:call("get_Length") or 0)
    for i = 1, count do
        local enemy
        if entries then enemy = entries[i] else enemy = enemies:call("GetValue(System.Int32)", i - 1) end
        local actor = enemy and enemy:call("get_Chara")
        if actor and actor:get_Valid() and not actor:get_IsDead()
            and (include_custom or actor:call("get_IsBoss")) then
            local p = map_position(actor_transform(actor):get_UniversalPosition())
            local d = (p.x - player_position.x)^2 + (p.y - player_position.y)^2 + (p.z - player_position.z)^2
            if d < distance and arena.can_fight(state, p) then nearest, distance = actor, d end
        end
    end
    return nearest
end

local function interrupt_attack(actor)
    local enemy_controller = actor.EnemyCtrl
    local ch2 = enemy_controller and enemy_controller.Ch2
    local behavior = ch2 and ch2:get_ActInter()
    local executor = behavior and behavior:get_Executor()
    if executor then executor:setBBActInterEnd() end
end

function arena.update_boss(state, now, player_position, map_position, move_boss, assign_custom)
    local actor = state.boss
    if actor and (not actor:get_Valid() or actor:get_IsDead()) then
        actor, state.boss, state.blackboard, state.holding = nil, nil, nil, nil
    end
    assign_custom = assign_custom and arena.can_fight(state, player_position)
    local player_near = (player_position.x - state.cx)^2 + (player_position.z - state.cz)^2 <= 45^2
    if not actor and (assign_custom or player_near and now >= (state.next_search or 0)) then
        state.next_search = now + 0.6
        actor = find_boss(state, map_position, player_position, assign_custom)
        if actor then
            local blackboard = actor:get_AIBlackBoardController()
            state.boss = actor
            state.blackboard = blackboard and blackboard:get_address()
            log.info("[Concept Zones] Boss registered in the Spaceship Upper Floor arena.")
        end
    end
    if not actor then return end
    local transform = actor_transform(actor)
    local current = map_position(transform:get_UniversalPosition())
    local correction = arena.boundary_correction(state, current)
    if correction then move_boss(actor, transform, correction) end
    local previous = state.holding
    state.holding = not arena.can_fight(state, player_position)
    if state.holding and not previous then pcall(interrupt_attack, actor) end
end

function arena.install_combat_hook(active_arena)
    local type_def = sdk.find_type_definition("app.AIBlackBoardExtensions")
    local execute = type_def and type_def:get_method(
        "setBBValuesToExecuteActInter(app.AIBlackBoardController, app.ActInterPackData, app.AITarget)")
    if not execute then
        log.error("[Concept Zones] The Spaceship boss action hook is unavailable.")
        return false
    end
    local character_type = sdk.typeof("app.Character")
    sdk.hook(execute, function(args)
        local state, map_position = active_arena()
        if not state or not state.blackboard or sdk.to_int64(args[2]) ~= state.blackboard then return end
        if state.holding then return sdk.PreHookResult.SKIP_ORIGINAL end
        local ok, outside = pcall(function()
            local target = sdk.to_managed_object(args[4])
            local object = target and target:get_GameObject()
            local transform = object and object:get_Transform()
            local parent = transform and transform:get_Parent()
            if not parent then return false end
            local target_actor = parent:get_GameObject():call("getComponent(System.Type)", character_type)
            return target_actor and not arena.can_fight(state, map_position(actor_transform(target_actor):get_UniversalPosition()))
        end)
        if ok and outside then return sdk.PreHookResult.SKIP_ORIGINAL end
    end)
    return true
end

return arena

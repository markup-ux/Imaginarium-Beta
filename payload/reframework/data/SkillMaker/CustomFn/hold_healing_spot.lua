-- Uses Callbacks
-- Healing spot plays a ground circle, then the same effect runs on into a burst.
-- Let the circle appear, then hold every effect on this shell so that burst never starts.

local WAIT = 0.6

if not Shell then return end
Node._spot_t = Node._spot_t or GameTime
if GameTime - Node._spot_t < WAIT then return end

if Node.smnode then
    Node.smnode.speed = 0
end

local function hold_player(go)
    if not go then return end
    local player = nil
    pcall(function()
        player = go:call("getComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer"))
    end)
    if not player then return end
    pcall(function() player:call("set_Speed(System.Single)", 0.0) end)
    pcall(function() player:call("set_Pause(System.Boolean)", true) end)
end

local function component_go(comp)
    if not comp or not comp.get_Valid then return nil end
    local valid = false
    local ok = pcall(function() valid = comp:get_Valid() end)
    if not ok or valid ~= true then return nil end
    local go = nil
    ok = pcall(function() go = comp:get_GameObject() end)
    if not ok then return nil end
    return go
end

local function walk(xform)
    local child = nil
    pcall(function() child = xform:get_Child() end)
    while child do
        local go = component_go(child)
        hold_player(go)
        walk(child)
        local nxt = nil
        pcall(function() nxt = child:get_Next() end)
        child = nxt
    end
end

local shell_go = component_go(Shell)
if shell_go then
    hold_player(shell_go)
    pcall(function() walk(shell_go:get_Transform()) end)
end

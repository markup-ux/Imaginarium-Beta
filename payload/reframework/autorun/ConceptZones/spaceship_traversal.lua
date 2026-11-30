local traversal = {}

local LAUNCH_GRACE = 0.25
local LANDING_GRACE = 0.25
local FLIGHT_LIMIT = 6.0

function traversal.new(player)
    local human = player:get_Human()
    return {human_address = human and human:get_address()}
end

function traversal.update(state, now, grounded, eligible)
    if grounded then
        if state.flight_until and now <= state.flight_until then
            state.landing_until = now + LANDING_GRACE
        end
        state.flight_until = nil
        state.launch_until = eligible and now + LAUNCH_GRACE or nil
        return false
    end

    if state.launch_until then
        if now <= state.launch_until then
            state.flight_until = now + FLIGHT_LIMIT
            state.landing_until = nil
        end
        state.launch_until = nil
    end
    return state.flight_until ~= nil and now <= state.flight_until
end

function traversal.install_hook(get_active_traversal)
    local human = sdk.find_type_definition("app.Human")
    local handler = human and human:get_method("Chara_DamageFromFallHandler(System.Single)")
    if not handler then return false end

    sdk.hook(handler, function(args)
        local state = get_active_traversal()
        if not state or not state.human_address then return end
        if sdk.to_int64(args[2]) ~= state.human_address then return end

        local now = os.clock()
        if now <= (state.flight_until or state.launch_until or state.landing_until or -math.huge) then
            state.prevented_fall_damage = (state.prevented_fall_damage or 0) + 1
            return sdk.PreHookResult.SKIP_ORIGINAL
        end
    end)
    return true
end

return traversal

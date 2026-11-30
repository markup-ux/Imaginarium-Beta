local stairs = {}

local UPDATE_INTERVAL = 1 / 24
local WAKE_DISTANCE, RELEASE_DISTANCE = 5.8, 6.8
local LIGHT_HEIGHT = 0.58

local function smooth(value)
    local x = math.max(0, math.min(1, value))
    return x * x * (3 - 2 * x)
end

local function approach_position(position, previous, elapsed)
    if not previous or elapsed <= 0 or elapsed > 0.3 then return position end
    local dx, dy, dz = position.x - previous.x, position.y - previous.y, position.z - previous.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    if distance < 0.001 or distance > elapsed * 12 then return position end
    local lead = math.min(0.23 / elapsed, 0.95 / distance)
    return {x = position.x + dx * lead, y = position.y + dy * lead, z = position.z + dz * lead}
end

local function distance_to_light(position, light)
    local dx = position.x - light.x
    local dz = position.z - light.z
    -- Favor the current flight over a staircase that passes overhead.
    local dy = (position.y + LIGHT_HEIGHT - light.y) * 1.65
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function stairs.new(layout)
    local flights = {}
    for _, spec in ipairs(layout) do
        spec.color = {0.93, 0.94, 1.0}
        spec.intensity = 0.0
        flights[#flights + 1] = {spec = spec}
    end
    return {flights = flights}
end

function stairs.reposition(state, origin, move)
    if not state then return end
    for _, flight in ipairs(state.flights) do
        if flight.holder then move(flight.holder, origin) end
    end
end

function stairs.clear(state, destroy)
    if not state then return end
    for _, flight in ipairs(state.flights) do
        if flight.holder then
            destroy(flight.holder)
            flight.holder = nil
        end
    end
end

function stairs.update(state, position, now, night, create, destroy)
    if now < (state.next_update or 0) then return end
    state.next_update = now + UPDATE_INTERVAL
    local elapsed = now - (state.last_update or now - UPDATE_INTERVAL)
    local ahead = approach_position(position, state.previous, elapsed)
    state.previous, state.last_update = position, now
    local dt = math.min(elapsed, 0.12)
    local color
    for _, flight in ipairs(state.flights) do
        local nearest = math.huge
        for _, anchor in ipairs(flight.spec.lights) do
            nearest = math.min(nearest, distance_to_light(ahead, anchor))
        end
        if nearest < WAKE_DISTANCE and not flight.holder then
            flight.holder = {}
            create(flight.holder, flight.spec)
            flight.night = nil
        end
        if flight.holder then
            local lit = false
            for _, light in ipairs(flight.holder.pillar_lights) do
                if flight.night ~= night then
                    color = color or Vector3f.new(0.93 + 0.07 * night, 0.94 - 0.10 * night, 1 - 0.32 * night)
                    light.component:call("set_Color", color)
                end
                local distance = distance_to_light(ahead, light.position)
                local nearby = smooth(1 - distance / 5.5)
                local target = (0.25 + 0.42 * night) * nearby + (1.65 + 3.1 * night) * nearby * nearby
                local prior = light.level or 0
                local response = target > prior and 0.14 or 0.35
                local level = target + (prior - target) * math.exp(-dt / response)
                if level < 0.008 and target == 0 then level = 0 end
                light.level = level
                local applied = light.applied_level or 0
                if math.abs(level - applied) >= 0.007 or level == 0 and applied > 0 then
                    light.component:call("set_Intensity", level)
                    light.applied_level = level
                end
                lit = lit or level > 0
            end
            flight.night = night
            if nearest > RELEASE_DISTANCE and not lit then
                destroy(flight.holder)
                flight.holder = nil
            end
        end
    end
end

return stairs

local brush = {}

function brush.trace(prior, position, now)
    local trace = {position = position, time = now, start = position, speed = 0}
    if not prior then return trace end
    local dt = now - prior.time
    local dx, dz = position.x - prior.position.x, position.z - prior.position.z
    local distance = math.sqrt(dx*dx + dz*dz)
    if dt > 0 and dt < 0.3 and distance > 0.005 and distance < 2 then
        trace.speed, trace.start = distance / dt, prior.position
        trace.dx, trace.dz = dx / distance, dz / distance
    end
    return trace
end

function brush.new(contacts, origin, strength)
    local points = {}
    local min_x, max_x, min_z, max_z = math.huge, -math.huge, math.huge, -math.huge
    for _, sample in ipairs(contacts) do
        local x, y, z = table.unpack(sample.position)
        x, y, z = x + origin[1], y + origin[2], z + origin[3]
        points[#points + 1] = {x = x, y = y, z = z, radius = sample.radius}
        local reach = sample.radius + 0.36
        min_x, max_x = math.min(min_x, x - reach), math.max(max_x, x + reach)
        min_z, max_z = math.min(min_z, z - reach), math.max(max_z, z + reach)
    end
    return {points = points, strength = strength, x = 0, z = 0,
        min_x = min_x, max_x = max_x, min_z = min_z, max_z = max_z}
end

local function contact(state, trace)
    if trace.speed < 0.1 then return 0, 0 end
    local ax, az = trace.start.x, trace.start.z
    local x, y, z = trace.position.x, trace.position.y, trace.position.z
    if math.max(x, ax) < state.min_x or math.min(x, ax) > state.max_x
        or math.max(z, az) < state.min_z or math.min(z, az) > state.max_z then return 0, 0 end
    local dx, dz = x - ax, z - az
    local length2 = dx*dx + dz*dz
    local best, away_x, away_z = 0, 0, 0
    for _, sample in ipairs(state.points) do
        if sample.y >= y + 0.25 and sample.y <= y + 2.05 then
            local t = math.max(0, math.min(1, ((sample.x - ax)*dx + (sample.z - az)*dz) / length2))
            local sx, sz = sample.x - ax - t*dx, sample.z - az - t*dz
            local distance = math.sqrt(sx*sx + sz*sz)
            local amount = 1 - distance / (sample.radius + 0.36)
            if amount > best then
                best = amount
                local divisor = math.max(distance, 0.05)
                away_x, away_z = sx / divisor, sz / divisor
            end
        end
    end
    local speed = math.min(1, trace.speed / 2.2)
    local gain = state.strength * best * best * speed
    return gain * (0.62 * trace.dx + 0.38 * away_x), gain * (0.62 * trace.dz + 0.38 * away_z)
end

function brush.bend(state, trace, now, hanging)
    local dt = math.min(now - (state.time or now - 1 / 24), 0.1)
    state.time = now
    local target_x, target_z = contact(state, trace)
    local responding = target_x ~= 0 or target_z ~= 0
    local weight = 1 - math.exp(-dt * (responding and 15 or 3.7))
    state.x = state.x + (target_x - state.x) * weight
    state.z = state.z + (target_z - state.z) * weight
    if not responding and math.abs(state.x) + math.abs(state.z) < 0.0001 then state.x, state.z = 0, 0 end
    -- Fronds hang below their pivot. Upright plants bend in the opposite direction.
    local sign = hanging and -1 or 1
    return sign * state.z, -sign * state.x
end

return brush

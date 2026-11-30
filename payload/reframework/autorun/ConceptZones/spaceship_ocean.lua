local ocean = {}
local TAU = 2 * math.pi

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

function ocean.new(pools, slots)
    local state = {pools = pools, slots = slots, ripples = {}, tracks = {}, ripple_count = 0}
    for _, pool in ipairs(pools) do
        local area = 0
        pool.edges = {}
        pool.min_x, pool.max_x, pool.min_z, pool.max_z = math.huge, -math.huge, math.huge, -math.huge
        for i, a in ipairs(pool.outline) do
            local b = pool.outline[i % #pool.outline + 1]
            local dx, dz = b[1] - a[1], b[2] - a[2]
            local length = math.sqrt(dx * dx + dz * dz)
            if length > 0 then
                pool.edges[#pool.edges + 1] = {x = a[1], z = a[2], nx = -dz / length, nz = dx / length}
            end
            area = area + a[1] * b[2] - a[2] * b[1]
            pool.min_x, pool.max_x = math.min(pool.min_x, a[1]), math.max(pool.max_x, a[1])
            pool.min_z, pool.max_z = math.min(pool.min_z, a[2]), math.max(pool.max_z, a[2])
        end
        assert(#pool.edges >= 3 and math.abs(area) > 1e-5, "Planter pool requires a closed outline")
        if area < 0 then
            for _, edge in ipairs(pool.edges) do edge.nx, edge.nz = -edge.nx, -edge.nz end
        end
    end
    return state
end

local function clearance_at(pool, x, z)
    local clearance, nearest = math.huge, nil
    for _, edge in ipairs(pool.edges) do
        local distance = (x - edge.x) * edge.nx + (z - edge.z) * edge.nz
        if distance < clearance then clearance, nearest = distance, edge end
        if clearance <= 0 then break end
    end
    return clearance, nearest
end

local function in_bounds(pool, position, margin)
    return position.x >= pool.min_x - margin and position.x <= pool.max_x + margin
        and position.z >= pool.min_z - margin and position.z <= pool.max_z + margin
end

function ocean.near(state, position, margin)
    for _, pool in ipairs(state.pools) do
        if math.abs(position.y - pool.y) <= margin and in_bounds(pool, position, margin) then return true end
    end
    return false
end

function ocean.locate(state, position)
    for _, pool in ipairs(state.pools) do
        if math.abs(position.y - pool.y) <= 0.35 and in_bounds(pool, position, 0) then
            local clearance = clearance_at(pool, position.x, position.z)
            if clearance > 0 then return pool, clearance end
        end
    end
end

function ocean.update(state, now)
    state.contacts = 0
    for slot, pulse in pairs(state.ripples) do
        if now - pulse.time >= pulse.duration then state.ripples[slot] = nil end
    end
    for id, track in pairs(state.tracks) do
        if now - track.time > 1 then state.tracks[id] = nil end
    end
end

local function add_pulse(state, pool, x, z, now, strength, radius, dx, dz, secondary, source)
    local oldest, selected = math.huge, nil
    for slot = 1, state.slots do
        local pulse = state.ripples[slot]
        if not pulse then
            selected = slot
            break
        end
        local time = pulse.time - (pulse.secondary and 10 or 0)
        if not secondary and time < oldest then oldest, selected = time, slot end
    end
    if not selected then return end
    local pulse = {pool = pool, x = x, y = pool.y + 0.009 + selected * 0.00025, z = z,
        time = now, strength = strength, radius = radius, dx = dx, dz = dz, secondary = secondary,
        source = source, duration = secondary and 0.9 or 1.35}
    state.ripples[selected] = pulse
    state.ripple_count = state.ripple_count + 1
    return pulse
end

local function impact_at(state, track, position)
    local dy = track.y - position.y
    if dy <= 0.02 then return end
    for _, pool in ipairs(state.pools) do
        if track.y > pool.y and position.y <= pool.y then
            local t = (track.y - pool.y) / dy
            local x, z = track.x + (position.x - track.x) * t, track.z + (position.z - track.z) * t
            if clearance_at(pool, x, z) > 0.04 then return pool, x, z end
        end
    end
end

function ocean.track(state, id, position, grounded, now, primary, prop)
    local pool, clearance = ocean.locate(state, position)
    local track = state.tracks[id]
    local dx, dz, speed = 0, 0, 0
    local hit_pool, hit_x, hit_z, vertical_speed
    if track then
        local dt = now - track.time
        dx, dz = position.x - track.x, position.z - track.z
        if dt > 0 and dt < 0.3 and dx * dx + dz * dz < 9 then
            speed = math.sqrt(dx * dx + dz * dz) / dt
            vertical_speed = (track.y - position.y) / dt
            if vertical_speed < 18 then hit_pool, hit_x, hit_z = impact_at(state, track, position) end
        end
    end
    local contact = pool and position.y <= pool.y + 0.08 and grounded
    local entering = contact and (not track or track.pool ~= pool)
    if primary then state.active_pool = contact and pool.name or nil end
    if contact then state.contacts = state.contacts + 1 end
    if not pool and not track and not ocean.near(state, position, 0.8) then return end

    track = track or {}
    state.tracks[id] = track
    track.x, track.y, track.z, track.time, track.pool = position.x, position.y, position.z, now, contact and pool
    local landing = hit_pool and (not track.pulse or now - track.pulse.time > 0.12)
    if not landing and (not contact or clearance < 0.04 or (prop and not entering and speed < 0.22)) then return end
    local last = track.pulse
    if not entering and not landing and last then
        local sx, sz = position.x - last.x, position.z - last.z
        if speed < 0.15 or now - last.time < 0.16 or sx * sx + sz * sz < 0.36 ^ 2 then return end
    end
    local length = math.sqrt(dx * dx + dz * dz)
    if speed > 0.2 and length > 0 then dx, dz = dx / length, dz / length else dx, dz = 0, 0 end
    local strength = clamp(0.34 + speed * 0.12 + (landing and math.min(0.36, vertical_speed * 0.09) or 0), 0.34, 0.91)
    local radius = clamp(0.65 + speed * 0.12, 0.65, 1.35)
    track.pulse = add_pulse(state, landing and hit_pool or pool, landing and hit_x or position.x,
        landing and hit_z or position.z, now, strength, radius, dx, dz, false, id)
end

local function envelope(pulse, now)
    local progress = clamp((now - pulse.time) / pulse.duration, 0, 1)
    local spread = pulse.radius * (0.12 + 0.88 * (1 - (1 - progress) ^ 1.55))
    local strength = pulse.strength * math.min(progress * 12 + 0.3, 1) * (1 - progress) ^ 1.25
    return spread, strength
end

function ocean.reflect(state, now)
    for slot = 1, state.slots do
        local pulse = state.ripples[slot]
        if pulse and not pulse.secondary then
            local radius, strength = envelope(pulse, now)
            if strength > 0.14 and not pulse.shore_reflected then
                local clearance, edge = clearance_at(pulse.pool, pulse.x, pulse.z)
                if radius >= clearance then
                    local x = pulse.x + edge.nx * (0.23 - clearance)
                    local z = pulse.z + edge.nz * (0.23 - clearance)
                    if clearance_at(pulse.pool, x, z) > 0.08 then
                        pulse.shore_reflected = add_pulse(state, pulse.pool, x, z, now, strength * 0.5,
                            0.55, -edge.nx, -edge.nz, true)
                    end
                end
            end
            if strength > 0.25 and not pulse.body_reflected then
                for id, body in pairs(state.tracks) do
                    if id ~= pulse.source and body.pool == pulse.pool and body.time == now
                        and now - (body.reflected_at or -math.huge) > 0.45 then
                        local dx, dz = body.x - pulse.x, body.z - pulse.z
                        local distance = math.sqrt(dx * dx + dz * dz)
                        if distance > 0.18 and math.abs(distance - radius) < 0.16 then
                            local response = add_pulse(state, body.pool, body.x, body.z, now, strength * 0.4,
                                0.45, 0, 0, true)
                            if response then
                                pulse.body_reflected, body.reflected_at = true, now
                                break
                            end
                        end
                    end
                end
            end
        end
    end
end

function ocean.ripple(state, slot, now)
    local pulse = state.ripples[slot]
    if not pulse then return end
    local radius, opacity = envelope(pulse, now)
    local age = now - pulse.time
    local x, z = pulse.x - pulse.dx * age * 0.11, pulse.z - pulse.dz * age * 0.11
    local clearance = clearance_at(pulse.pool, x, z) - 0.015
    if clearance <= 0.02 then return end
    local directional = pulse.dx ~= 0 or pulse.dz ~= 0
    local length = math.min(radius * (directional and 1.3 or 1), clearance)
    local width = math.min(radius * (directional and 0.64 or 1), clearance)
    for other_slot, other in pairs(state.ripples) do
        if other_slot < slot and other.pool == pulse.pool then
            local dx, dz = x - other.x, z - other.z
            local other_radius, other_strength = envelope(other, now)
            if dx * dx + dz * dz < (radius + other_radius) ^ 2 then
                opacity = opacity * (1 - other_strength * 0.32)
            end
        end
    end
    return {x = x, y = pulse.y, z = z, width = width, length = length,
        yaw = directional and math.atan(pulse.dx, pulse.dz) or 0, opacity = opacity}
end

function ocean.plant_motion(state, plant, now, elapsed)
    if plant.pose_time == now then return plant.tilt_x, plant.tilt_z end
    local u, v = plant.x / 3.5 + elapsed / 20, plant.z / 3.5 - elapsed / 20
    local x = math.sin(TAU * (u * 2 - v) + plant.phase) * 0.0035
    local z = math.cos(TAU * (u - v * 2) + plant.phase) * 0.0035
    local pool, clearance = plant.pool, plant.clearance
    if not pool then return x, z end
    local incident, impact = nil, 0
    for _, pulse in pairs(state.ripples) do
        if pulse.pool == pool then
            local dx, dz = plant.x - pulse.x, plant.z - pulse.z
            local distance = math.sqrt(dx * dx + dz * dz)
            local radius, strength = envelope(pulse, now)
            local influence = strength * math.max(0, 1 - math.abs(distance - radius) / plant.reach)
            if distance > 0.04 then
                x, z = x - dz / distance * influence * 0.014, z + dx / distance * influence * 0.014
            end
            if not pulse.secondary and not pulse.reflected and influence > impact then
                incident, impact = pulse, influence
            end
        end
    end
    if incident and impact > 0.30 and clearance > 0.16 and now - (plant.last_wave or -math.huge) > 0.55 then
        if add_pulse(state, pool, plant.x, plant.z, now, impact * 0.39, 0.46, 0, 0, true) then
            plant.last_wave, incident.reflected = now, true
        end
    end
    plant.pose_time = now
    plant.tilt_x, plant.tilt_z = clamp(x, -0.012, 0.012), clamp(z, -0.012, 0.012)
    return plant.tilt_x, plant.tilt_z
end

return ocean

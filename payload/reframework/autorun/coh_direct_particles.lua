-- Preview supported billboard emitters from original Homecoming effects.
local M = {}
local texture_ids = {
    ["snow_flake.tga"] = {[0] = 0x34465843, 0x38465843},
    ["smoke.tga"] = {[0] = 0x35465843, 0x39465843},
    ["frosthead.tga"] = {0x36465843},
    ["electricring1copy.tga"] = {0x37465843},
    ["glow_03_funkycloud.tga"] = {[0] = 0x3a465843, 0x3b465843},
    ["icecrystal03.tga"] = {0x3c465843},
    ["glow.tga"] = {0x3d465843},
    ["generic_glow1.tga"] = {0x3e465843},
    ["mist2.tga"] = {0x3f465843},
    ["icecrystal02.tga"] = {[0] = 0x40465843, 0x68465843},
    ["ember01.tga"] = {0x6b465843},
    ["ember02.tga"] = {0x6c465843},
    ["generic_hitflash.tga"] = {0x6d465843},
}
local feet = 0.3048
local zero = {0, 0, 0}
local zero_position = {x = 0, y = 0, z = 0}

local attachments = {WepL = true, WepR = true, Head = true, Neck = true, chest = true,
    Root = true, Hips = true, Origin = true, T_Root = true, Pivot1 = true, Pivot2 = true,
    LlegL = true, LlegR = true, ULEGL = true, ULEGR = true, FootL = true, FootR = true,
    LArmL = true, LArmR = true, UArmL = true, UArmR = true}

function M.compile(fx, effects, particles, name, report, phase)
    local emitters = {}
    for _, event in ipairs(fx.effect_events(effects, name, phase)) do
        local supported, _, references = pcall(fx.event_assets, event)
        if not supported then
            report(("%s tick %g (%s): unsupported event dependencies"):format(name, event.at, event.attachment))
        else
            for _, reference in ipairs(references) do
                local p = fx.particle(particles, reference)
                local texture = texture_ids[p.texture:lower()]
                local id = texture and texture[p.blend_mode]
                if id and attachments[event.attachment] and (p.texture_2 == "" or p.texture_2 == "0")
                    and p.front_or_local_facing <= 1 and p.world_or_local_position <= 1
                    and p.expand_type <= 2 and p.emission_type >= 0 and p.emission_type <= 4 then
                    emitters[#emitters + 1] = {at = math.ceil(event.at), attachment = event.attachment, p = p, id = id}
                else
                    report(name .. ": unsupported particle " .. reference)
                end
            end
        end
    end
    return emitters
end

local function color(p, age)
    local first, start = 0, 0
    for index, finish in ipairs(p.color_times) do
        if finish > start then
            if age <= finish then
                local q = (age - start) / (finish - start)
                local function channel(c)
                    return (p.colors[first + c] * (1 - q) + p.colors[index * 3 + c] * q) / 255
                end
                return channel(1), channel(2), channel(3)
            end
            first, start = index * 3, finish
        end
    end
    return p.colors[first + 1] / 255, p.colors[first + 2] / 255, p.colors[first + 3] / 255
end

function M.player(emitters, duration)
    local particles, tick, seed = {}, -1, 837
    local function random()
        seed = (1664525 * seed + 1013904223) % 4294967296
        return seed / 2147483648 - 1
    end
    local function emit(emitter, position, birth, forward)
        if #particles >= 240 then return end
        local p = emitter.p
        local x, y, z = random(), random(), random()
        if p.emission_type == 4 then
            local length = math.sqrt(x*x + y*y + z*z)
            local radius = length > 0 and p.emission_radius * ((random() + 1) * 0.5)^(1/3) / length or 0
            x, y, z = x * radius, y * radius, z * radius
        elseif p.emission_type == 2 then
            local angle = x * math.pi
            local radius = math.sqrt((y + 1) * 0.5) * p.emission_radius
            x, y, z = math.cos(angle) * radius, 0, math.sin(angle) * radius
        else
            x, y, z = 0, 0, 0
        end
        local spread = #p.emission_start_jitter == 3 and p.emission_start_jitter or zero
        local vel = #p.initial_velocity == 3 and p.initial_velocity or zero
        local jitter = #p.initial_velocity_jitter == 3 and p.initial_velocity_jitter or zero
        x, y, z = (x + random() * spread[1]) * feet, (y + random() * spread[2]) * feet,
            (z + random() * spread[3]) * feet
        local vx, vy, vz = (vel[1] + random() * jitter[1]) * feet, (vel[2] + random() * jitter[2]) * feet,
            (vel[3] + random() * jitter[3]) * feet
        if forward then
            x, z = x * forward.z + z * forward.x, z * forward.z - x * forward.x
            vx, vz = vx * forward.z + vz * forward.x, vz * forward.z - vx * forward.x
        end
        particles[#particles + 1] = {
            emitter = emitter, birth = birth,
            x = x + position.x, y = y + position.y, z = z + position.z,
            vx = vx, vy = vy, vz = vz,
            angle = math.rad(random() * p.orientation_jitter),
            spin = math.rad(p.spin + random() * p.spin_jitter),
            start_size = (p.start_size[1] or 0) + random() * p.start_size_jitter,
        }
    end

    return function(age, anchors, forward)
        local last_tick = math.floor(age)
        if last_tick > duration + 110 then return {} end
        for step = tick + 1, last_tick do
            local next_alive = 1
            for _, particle in ipairs(particles) do
                if step - particle.birth < particle.emitter.p.fade_out_by then
                    particles[next_alive] = particle
                    next_alive = next_alive + 1
                end
            end
            for i = next_alive, #particles do particles[i] = nil end
            for _, emitter in ipairs(emitters) do
                local p = emitter.p
                local local_tick = step - emitter.at
                local anchor = anchors[emitter.attachment]
                if anchor and local_tick >= 0 and step <= duration then
                    local count
                    if local_tick == 0 then
                        count = p.burst[1] or 0
                    else
                        local rate = p.new_per_frame[1] or 0
                        count = math.floor(local_tick * rate) - math.floor((local_tick - 1) * rate)
                    end
                    for _ = 1, count do emit(emitter, p.world_or_local_position == 1 and zero_position or anchor, step, forward) end
                end
            end
        end
        tick = last_tick

        local visible = {}
        for _, particle in ipairs(particles) do
            local p = particle.emitter.p
            local life = age - particle.birth
            local opacity = (p.alpha[1] or 255) / 255
            if p.fade_in_by > 0 then opacity = opacity * math.min(1, life / p.fade_in_by) end
            if life > p.fade_out_start and p.fade_out_by > p.fade_out_start then
                opacity = opacity * math.max(0, (p.fade_out_by - life) / (p.fade_out_by - p.fade_out_start))
            end
            local size = particle.start_size + p.expand_rate * life
            local final_size = p.end_size[1]
            if final_size then
                if p.expand_type == 2 and p.expand_rate > 0 then
                    local width = final_size - particle.start_size
                    if width > 0 then
                        size = final_size - math.abs((p.expand_rate * life) % (2 * width) - width)
                    end
                else
                    size = p.expand_rate < 0 and math.max(size, final_size) or math.min(size, final_size)
                end
            end
            local anchor = p.world_or_local_position == 1 and anchors[particle.emitter.attachment] or zero_position
            if opacity > 0 and size > 0 and anchor then
                local r, g, b = color(p, life)
                visible[#visible + 1] = {
                    x = anchor.x + particle.x + particle.vx * life,
                    y = anchor.y + particle.y + particle.vy * life - 0.5 * p.gravity * feet * life^2,
                    z = anchor.z + particle.z + particle.vz * life,
                    size = size * feet, angle = particle.angle + particle.spin * life,
                    id = particle.emitter.id, flat = p.front_or_local_facing == 1, tint = {r, g, b, opacity},
                }
            end
        end
        return visible
    end
end

return M

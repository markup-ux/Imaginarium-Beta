-- Read the installed Homecoming Parse7 effect data without converting it.
-- The event sink receives original event payloads and their authored trigger times.
local M = {}

local revisions = {
    effects = {crc = 0x06bfb21e, extension = ".fx"},
    particles = {crc = 0x4ac5b355, extension = ".part"},
    behaviors = {crc = 0xd833decb, extension = ".bhvr", name_offset = 20},
}

local function u32(data, pos)
    return string.unpack("<I4", data, pos)
end

local function slash(name)
    local result = name:lower():gsub("\\", "/")
    return (result:gsub("^fx/", ""))
end

local function bounded(pos, size, last)
    if size < 0 or pos < 1 or pos + size - 1 > last then
        error("Homecoming record extends beyond its block.", 0)
    end
end

local function string_at(catalog, offset)
    if offset == 0 then return "" end
    if offset >= catalog.strings_size then error("Invalid Homecoming string offset.", 0) end
    local start = catalog.strings + offset
    if catalog.data:byte(start - 1) ~= 0 then error("Invalid Homecoming string boundary.", 0) end
    local ending = catalog.data:find("\0", start, true)
    if not ending or ending >= catalog.strings + catalog.strings_size then
        error("Homecoming string is unterminated.", 0)
    end
    return catalog.data:sub(start, ending - 1)
end

local function children(data, pos, last, read)
    bounded(pos, 4, last)
    local count, at = u32(data, pos)
    if count > math.floor((last - at + 1) / 4) then error("Invalid Homecoming record count.", 0) end
    local values = {}
    for i = 1, count do
        bounded(at, 4, last)
        local size
        size, at = u32(data, at)
        bounded(at, size, last)
        if read then values[i] = read(at, size) end
        at = at + size
    end
    return values, at
end

-- Build an offset catalog over the original byte string. Indexing does not
-- allocate a second copy of either source table.
local function open_block(data, crc, kind)
    if type(data) ~= "string" or #data < 32 or data:sub(1, 8) ~= "CrypticS"
        or data:sub(13, 20) ~= "\6\0Parse7" then
        error("Expected an original Homecoming CrypticS Parse7 catalog.", 0)
    end
    if u32(data, 9) ~= crc then error("Unsupported Homecoming catalog schema.", 0) end

    local size = u32(data, 21)
    local first = 25
    local block = first + size + ((4 - size % 4) % 4)
    bounded(block, 8, #data)
    local block_size, records = u32(data, block)
    if records + block_size - 1 ~= #data then error("Homecoming data block size mismatch.", 0) end
    return {data = data, kind = kind, entries = {}, strings = first, strings_size = size, count = 0}, records
end

function M.open_catalog(data, kind)
    local format = assert(revisions[kind], "Unknown Homecoming catalog kind.")
    local catalog, records = open_block(data, format.crc, kind)
    local _, stop = children(data, records, #data, function(pos, length)
        local name_at = pos + (format.name_offset or 0)
        bounded(name_at, 4, pos + length - 1)
        local name = slash(string_at(catalog, u32(data, name_at)))
        if name:sub(-#format.extension) ~= format.extension then
            error("Unexpected resource name in Homecoming catalog: " .. name, 0)
        end
        if catalog.entries[name] ~= nil then
            catalog.entries[name] = false
        else
            catalog.entries[name] = {position = pos, length = length}
        end
        catalog.count = catalog.count + 1
    end)
    if stop ~= #data + 1 then error("Unexpected bytes after Homecoming records.", 0) end
    return catalog
end

local function find(catalog, name)
    local entry = catalog.entries[slash(name)]
    if entry == false then error("Ambiguous Homecoming resource: " .. name, 0) end
    return assert(entry, "Homecoming resource not found: " .. name)
end

function M.original(catalog, name)
    local entry = find(catalog, name)
    return catalog.data:sub(entry.position, entry.position + entry.length - 1)
end

-- Geometry and particle dependencies are inline Pascal strings inside
-- counted arrays. Each item starts with the number of authored arguments.
local function event_references(data, pos, last, extension)
    bounded(pos, 4, last)
    local count, at = u32(data, pos)
    if count > math.floor((last - at + 1) / 8) then
        error("Invalid Homecoming event reference count.", 0)
    end
    local references = {}
    for i = 1, count do
        bounded(at, 6, last)
        local arguments, length, first = string.unpack("<I4I2", data, at)
        local padding = (4 - (length + 2) % 4) % 4
        if arguments ~= 1 or length < 2 then
            error("Unsupported Homecoming event reference.", 0)
        end
        bounded(first, length + padding, last)
        local name = data:sub(first, first + length - 1)
        if name:find("\0", 1, true)
            or (extension and name:lower():sub(-#extension) ~= extension) then
            error("Invalid Homecoming event reference.", 0)
        end
        references[i] = name
        at = first + length + padding
    end
    return references, at
end

function M.event_assets(event)
    local data = event.payload
    bounded(1, 100, #data)
    local geometry, at = event_references(data, 81, #data)
    bounded(at, 12, #data)
    local first, group, third = string.unpack("<I4I4I4", data, at)
    -- Flash Freeze and Deep Freeze select numbered variants with this field.
    if first ~= 0 or third ~= 0 or (group ~= 0 and (#geometry ~= 1 or group > 14)) then
        error("Unsupported Homecoming event dependencies.", 0)
    end
    local emitters, tail = event_references(data, at + 12, #data, ".part")
    return geometry, emitters, tail
end

-- Only use the verified tail layouts from the installed Ice Control graphs.
function M.event_media(event)
    local _, _, tail = M.event_assets(event)
    local data, last = event.payload, #event.payload
    local cursor = tail + 28
    bounded(cursor, 4, last)
    local splat_count
    splat_count, cursor = u32(data, cursor)
    if splat_count > 1 then return {}, {}, nil end
    local splats = {}
    for i = 1, splat_count do
        bounded(cursor, 12, last)
        if u32(data, cursor) ~= 8 then return {}, {}, nil end
        local name = string_at(event.catalog, u32(data, cursor + 4))
        if not name:lower():match("%.tga$") then return {}, {}, nil end
        splats[i] = name
        cursor = cursor + 12
    end
    bounded(cursor, 4, last)
    local count
    count, cursor = u32(data, cursor)
    if count > 4 then return splats, {}, nil end
    local sounds = {}
    for i = 1, count do
        bounded(cursor, 20, last)
        if u32(data, cursor) ~= 16 then return splats, {}, nil end
        local offset, radius, fade, volume = string.unpack("<I4fff", data, cursor + 4)
        local name = string_at(event.catalog, offset)
        if not name:match("^[%w_]+$") or not (radius >= 0 and fade >= 0 and volume >= 0 and volume <= 1) then
            return splats, {}, nil
        end
        sounds[i] = {name = name:lower(), radius = radius, fade = fade, volume = volume}
        cursor = cursor + 20
    end
    bounded(cursor, 8, last)
    local life = string.unpack("<f", data, cursor + 4)
    return splats, sounds, life > 0 and life < 3600 and life or nil
end

function M.timeline(catalog, name, include_prime_hit)
    assert(catalog.kind == "effects", "Effect timeline requires the FXINFO catalog.")
    local entry = find(catalog, name)
    local data, pos = catalog.data, entry.position
    local last = pos + entry.length - 1
    bounded(pos, 16, last)
    local _, conditions = children(data, pos + 16, last)
    local events = {}
    local function read_condition(condition, bytes)
        local last_byte = condition + bytes - 1
        bounded(condition, 44, last_byte)
        local clause, tick = string_at(catalog, u32(data, condition)), string.unpack("<f", data, condition + 4)
        local valid_trigger = clause == "Time" or (include_prime_hit and clause == "PrimeHit")
        if not valid_trigger or tick ~= tick or tick < 0 or tick == math.huge then
            error("Unsupported Homecoming condition: " .. clause, 0)
        end
        local _, tail = children(data, condition + 40, last_byte, function(event, size)
            bounded(event, 24, event + size - 1)
            events[#events + 1] = {
                at = tick, ordinal = #events + 1, catalog = catalog, trigger = clause, operation = u32(data, event + 4),
                attachment = string_at(catalog, u32(data, event + 16)),
                behavior = string_at(catalog, u32(data, event + 20)),
                payload = data:sub(event, event + size - 1),
            }
        end)
        if last_byte - tail + 1 ~= 8 then error("Unsupported Homecoming condition layout.", 0) end
    end
    children(data, conditions, last, read_condition)
    table.sort(events, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.ordinal < b.ordinal
    end)
    return events
end

local projectile_behaviors = {
    ["behaviors/powers/coldcontrol/iceblast.bhvr"] = true,
    ["behaviors/powers/coldcontrol/icebolt.bhvr"] = true,
}

-- The Cold Control bolts create a travelling Prime with the projectile behavior.
-- PrimeHit stops that object. Target impact visuals are separate power FX.
function M.effect_events(catalog, name, phase)
    local path = "powers/coldcontrol/" .. name .. ".fx"
    if not phase then return M.timeline(catalog, path) end
    assert(phase == "cast" or phase == "projectile")
    local selected, start, ends_on_hit = {}, nil, false
    for _, event in ipairs(M.timeline(catalog, path, true)) do
        if event.trigger == "PrimeHit" then
            ends_on_hit = ends_on_hit or event.operation == 2
        else
            local travels = projectile_behaviors[slash(event.behavior)] == true
            if travels and not start then start = event.at end
            if (phase == "projectile") == travels then selected[#selected + 1] = event end
        end
    end
    assert(start and ends_on_hit, "Homecoming bolt is missing its launch or PrimeHit stop.")
    if phase == "projectile" then
        for _, event in ipairs(selected) do event.at = event.at - start end
    end
    return selected, start
end

-- Particle field order verified against the installed Homecoming Parse7
-- tokenizer metadata. Fixed arrays and strength-scaled arrays have different
-- wire layouts, even when a strength array happens to have one entry.
local particle_fields = {
    {"front_or_local_facing", "i"}, {"world_or_local_position", "i"},
    {"time_to_full", "f"}, {"kick_start", "i"}, {"new_per_frame", "F"}, {"burst", "I"},
    {"burble_amplitude", "F"}, {"burble_type", "i"}, {"burble_frequency", "f"},
    {"burble_threshold", "f"}, {"move_scale", "f"}, {"emission_type", "i"},
    {"emission_start_jitter", "F"}, {"emission_radius", "f"}, {"emission_height", "f"},
    {"emission_lifespan", "f"}, {"emission_lifespan_jitter", "f"},
    {"spin", "i"}, {"spin_jitter", "i"}, {"orientation_jitter", "i"},
    {"magnetism", "f"}, {"gravity", "f"}, {"kill_on_zero", "i"}, {"terrain", "i"},
    {"initial_velocity", "F"}, {"initial_velocity_jitter", "F"}, {"velocity_jitter", "f", 3},
    {"tighten_up", "f"}, {"sort_bias", "f"}, {"drag", "f"}, {"stickiness", "f"},
    {"color_offset", "f", 3}, {"color_offset_jitter", "f", 3},
    {"alpha", "I"}, {"color_change_type", "i"}, {"colors", "i", 15}, {"color_times", "i", 4},
    {"primary_tints", "f", 5}, {"secondary_tints", "f", 5},
    {false, "i", 15}, {false, "i", 5}, -- alternate color names share the same in-memory fields
    {"fade_in_by", "f"}, {"fade_out_start", "f"}, {"fade_out_by", "f"},
    {"die_like_this", "s"}, {"death_age_to_zero", "i"}, {"start_size", "F"},
    {"start_size_jitter", "f"}, {"blend_mode", "i"}, {"texture", "s"}, {"texture_2", "s"},
    {"tex_scroll_1", "f", 3}, {"tex_scroll_2", "f", 3},
    {"tex_scroll_jitter_1", "f", 3}, {"tex_scroll_jitter_2", "f", 3},
    {"anim_frames_1", "f"}, {"anim_frames_2", "f"}, {"anim_pace_1", "f"}, {"anim_pace_2", "f"},
    {"anim_type_1", "i"}, {"anim_type_2", "i"}, {"end_size", "F"},
    {"expand_rate", "f"}, {"expand_type", "i"}, {"streak_type", "i"}, {"streak_scale", "f"},
    {"streak_orient", "i"}, {"streak_direction", "i"},
    {"vis_radius", "f"}, {"vis_dist", "f"}, {"flags", "i"},
}

local wire_types = {f = "<f", i = "<i4", s = "<I4"}

function M.particle(catalog, name)
    assert(catalog.kind == "particles", "Particle decoding requires the particles catalog.")
    local entry = find(catalog, name)
    local at = entry.position + 4
    local last = entry.position + entry.length - 1
    local particle = {}
    local function read(kind)
        bounded(at, 4, last)
        local value
        value, at = string.unpack(wire_types[kind], catalog.data, at)
        if kind == "s" then return string_at(catalog, value) end
        if kind == "f" and (value ~= value or math.abs(value) == math.huge) then
            error("Non-finite Homecoming particle field.", 0)
        end
        return value
    end
    for _, field in ipairs(particle_fields) do
        local key, kind, count = table.unpack(field)
        if kind == "F" or kind == "I" then
            count = read("i")
            kind = kind:lower()
        end
        local value
        if count then
            if count < 0 or count > 32 then error("Invalid Homecoming particle array.", 0) end
            value = {}
            for i = 1, count do value[i] = read(kind) end
        else
            value = read(kind)
        end
        if key then particle[key] = value end
    end
    if at ~= last + 1 then error("Unrecognized Homecoming particle record layout: " .. name, 0) end
    return particle
end

function M.particle_texture(catalog, name)
    local texture = M.particle(catalog, name).texture
    if texture:lower():sub(-4) ~= ".tga" then
        error("Unsupported Homecoming particle texture: " .. texture, 0)
    end
    return texture
end

-- The Block of Ice behaviors use the 632-byte layout with a 16-byte
-- parameter bitfield and no embedded texture animation.
function M.behavior(catalog, name)
    assert(catalog.kind == "behaviors", "Behavior decoding requires the behaviors catalog.")
    local data = M.original(catalog, name)
    if #data ~= 632 or u32(data, 1) ~= 16 then
        error("Unsupported Homecoming behavior layout: " .. name, 0)
    end
    local function scalar(offset)
        local value = string.unpack("<f", data, offset + 1)
        if value ~= value or math.abs(value) == math.huge then error("Invalid Homecoming behavior value.", 0) end
        return value
    end
    local function vector(offset)
        return {scalar(offset), scalar(offset + 4), scalar(offset + 8)}
    end
    local lifetime, _, alpha = string.unpack("<i4fI4", data, 365)
    if alpha > 255 then error("Invalid Homecoming behavior alpha.", 0) end
    return {
        fade_in = scalar(224), fade_out = scalar(228),
        scale = vector(256), scale_rate = vector(268), scale_time = vector(280), end_scale = vector(292),
        offset = vector(336), track_rate = scalar(352), lifespan = lifetime, alpha = alpha,
    }
end

-- Homecoming keeps the texture trick and geometry trick in separate
-- arrays. The mesh suffix selects the latter; the texture name selects the former.
function M.material(data, texture_name, object_name)
    local table_data, records = open_block(data, 0x5ba1b0e3, "materials")
    local texture_match, object_match
    local function select(record, size, wanted, existing)
        bounded(record, 4, record + size - 1)
        local name = string_at(table_data, u32(data, record))
        if name:lower() ~= wanted then return existing end
        if existing then error("Ambiguous Homecoming material: " .. name, 0) end
        return data:sub(record, record + size - 1)
    end
    local base = texture_name:lower():gsub("%.tga$", "")
    local object = object_name:lower()
    local _, objects = children(data, records, #data, function(record, size)
        texture_match = select(record, size, base, texture_match)
    end)
    local _, stop = children(data, objects, #data, function(record, size)
        object_match = select(record, size, object, object_match)
    end)
    if stop ~= #data + 1 or not texture_match or not object_match then
        error("Incomplete Homecoming material catalog or missing material.", 0)
    end
    -- These sizes identify the two IceRoot records checked against the original.
    if #texture_match ~= 700 or #object_match ~= 156 then
        error("Unsupported Homecoming material records.", 0)
    end
    local source = string_at(table_data, u32(texture_match, 5))
    local blend_texture = string_at(table_data, u32(texture_match, 57))
    local trick_flags = u32(object_match, 29)
    local object_flags = u32(object_match, 33)
    return {
        source = source, blend_texture = blend_texture,
        additive = (trick_flags & 0x1) ~= 0, double_sided = (trick_flags & 0x40) ~= 0,
        reflect_tex_1 = (trick_flags & 0x100) ~= 0, no_depth_write = (trick_flags & 0x800) ~= 0,
        full_bright = (object_flags & 0x4) ~= 0,
    }
end

-- Supply an effect renderer as the sink. Time is expressed in the original
-- condition ticks so the caller controls how to advance the source clock.
function M.player(events, sink)
    assert(type(sink) == "function", "Homecoming playback needs an event sink.")
    local next_event, cursor = 1, -1
    return function(tick)
        assert(tick >= cursor and tick < math.huge, "Homecoming clock must advance monotonically.")
        cursor = tick
        while events[next_event] and events[next_event].at <= tick do
            local event = events[next_event]
            sink(event)
            next_event = next_event + 1
        end
        return next_event > #events
    end
end

return M

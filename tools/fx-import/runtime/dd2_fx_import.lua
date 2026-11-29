local folder = "coh-direct-fx/"
local effects = json.load_file(folder .. "imports/effects.json")
local game_volume = require("dd2_fx_volume")
local selected, distance = 1, 3.0
local queued, active, alternate
local voice = 0
local status = "Select an effect and close the overlay after queuing."

local function protocol(slot)
    return ((0x31 + slot) << 24) | 0x465843
end

local function lerp(a, b, ratio)
    return a + (b - a) * ratio
end

local function draw_packet(cue, origin, world, view, depth, ratio)
    local a, b, c, t = view[0], view[1], view[2], view[3]
    local function project(axis)
        local x, y, z = axis.x, axis.y, axis.z
        return {x = a.x*x + b.x*y + c.x*z, y = a.y*x + b.y*y + c.y*z,
                z = a.z*x + b.z*y + c.z*z, w = a.w*x + b.w*y + c.w*z}
    end
    local right, up = a, b
    if cue.placement == "billboard" then
        right, up = project(world[0]), project(world[1])
    elseif cue.placement == "ground" then
        up = c
    end
    local x = origin.x + lerp(cue.offset[1], cue.end_offset[1], ratio)
    local y = origin.y + lerp(cue.offset[2], cue.end_offset[2], ratio)
    local z = origin.z + lerp(cue.offset[3], cue.end_offset[3], ratio)
    local scale = lerp(cue.scale, cue.end_scale, ratio)
    local tint = {}
    for i = 1, 4 do tint[i] = lerp(cue.tint[i], cue.end_tint[i], ratio) end
    return string.pack("<I4I4" .. string.rep("f", 20), protocol(cue.slot), depth,
        right.x*scale, right.y*scale, right.z*scale, right.w*scale,
        up.x*scale, up.y*scale, up.z*scale, up.w*scale,
        c.x*scale, c.y*scale, c.z*scale, c.w*scale,
        a.x*x + b.x*y + c.x*z + t.x, a.y*x + b.y*y + c.y*z + t.y,
        a.z*x + b.z*y + c.z*z + t.z, a.w*x + b.w*y + c.w*z + t.w,
        table.unpack(tint))
end

local function start(time, world)
    local eye, back = world[3], world[2]
    local origin = {x = eye.x - back.x*distance, y = eye.y - back.y*distance,
                    z = eye.z - back.z*distance}
    active = {starts = time, cues = effects[queued.index].cues, origin = origin,
              voices = {}, ignore_depth = queued.ignore_depth}
    queued, status = nil, "Playing effect."
end

local function submit(packets)
    local slot = alternate and "import-b.bin" or "import-a.bin"
    alternate = not alternate
    local file, reason = io.open(folder .. slot, "wb")
    if not file then
        active, status = nil, "Could not write preview frame: " .. tostring(reason)
        return
    end
    file:write(table.concat(packets))
    file:close()
end

re.on_frame(function()
    if not active and not queued then return end
    local time = os.clock()
    if queued and time < queued.at then return end
    local camera = sdk.get_primary_camera()
    if not camera then return end
    local world = camera:get_WorldMatrix()
    if queued then start(time, world) end
    local view = camera:call("get_ViewProjMatrix")
    local projection = camera:call("get_ProjectionMatrix")
    local function depth(z)
        return (z * projection[2].z + projection[3].z) / (z * projection[2].w + projection[3].w)
    end
    local mode = active.ignore_depth and 2 or (depth(-0.5) > depth(-400) and 1 or 0)
    local packets, pending = {}, false
    local elapsed = time - active.starts
    local volume
    for index, cue in ipairs(active.cues) do
        if elapsed < cue.at + cue.duration then
            pending = true
            if elapsed >= cue.at then
                if cue.kind == "sound" then
                    volume = volume or game_volume()
                    if not active.voices[index] then
                        voice = voice % 16000000 + 1
                        active.voices[index] = voice
                    end
                    packets[#packets + 1] = string.pack("<I4I4fff", protocol(cue.slot), 3,
                        active.voices[index], cue.gain * volume, cue.loop and 1 or 0) .. string.rep("\0", 68)
                else
                    packets[#packets + 1] = draw_packet(cue, active.origin, world, view,
                        mode, (elapsed - cue.at) / cue.duration)
                end
            end
        end
    end
    submit(packets)
    if not pending then active, status = nil, "Effect finished." end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Imported FX preview") then return end
    if effects and #effects > 0 then
        local names = {}
        for i, effect in ipairs(effects) do names[i] = effect.name end
        local changed, value = imgui.combo("Effect", selected, names)
        if changed then selected = value end
        changed, value = imgui.slider_float("Distance (metres)", distance, 0.5, 20)
        if changed then distance = value end
        if imgui.button("Preview in 3 seconds") then
            queued, active = {index = selected, at = os.clock() + 3}, nil
            status = "Queued. Close the overlay and aim the camera."
        end
        if imgui.button("Preview in 3 seconds without depth") then
            queued, active = {index = selected, at = os.clock() + 3, ignore_depth = true}, nil
            status = "Queued without depth. Close the overlay and aim the camera."
        end
        if imgui.button("Stop preview") then
            active, queued, status = nil, nil, "Preview stopped."
            submit({})
        end
        imgui.text(status)
    else
        imgui.text("No staged FX bundle. Copy the importer overlay and reload scripts.")
    end
    imgui.tree_pop()
end)

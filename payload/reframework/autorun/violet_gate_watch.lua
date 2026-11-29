-- Read-only watch for the violet circles.
-- Records the interact key, character:warp, camera cuts, and any large
-- move of the body or the camera. Nothing here changes position or animation.

local LOG_PATH = "reframework/data/violet_gate_watch.txt"

local lines = {}
local state = {
    action = "",
    player = "",
    camera = "",
    apart = -1,
    circles = 0,
    inside = false,
}

local function note(msg)
    local line = string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg))
    lines[#lines + 1] = line
    if #lines > 80 then table.remove(lines, 1) end
    pcall(function()
        local f = io.open(LOG_PATH, "a")
        if f then
            f:write(line .. "\n")
            f:close()
        end
    end)
    pcall(function() log.info("[VioletGateWatch] " .. tostring(msg)) end)
end

_G.VioletGateWatch = { note = note, lines = lines, state = state }

local function player()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    if not manager then return nil end
    local who = nil
    pcall(function() who = manager:get_ManualPlayer() end)
    if not who then
        pcall(function() who = manager:get_field("<ManualPlayer>k__BackingField") end)
    end
    return who
end

local function xyz(v)
    if not v then return nil end
    local x, y, z = nil, nil, nil
    pcall(function()
        x, y, z = v.x, v.y, v.z
    end)
    if x then return x, y, z end
    return nil
end

local function dist(ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function action_name(who)
    local name = ""
    pcall(function()
        local am = who:get_ActionManager()
        if am and am.Fsm then
            name = tostring(am.Fsm:getCurrentNodeName(0) or "")
        end
    end)
    return name
end

local function lua_from()
    if not debug or not debug.traceback then return "engine" end
    local hits = {}
    for line in debug.traceback("", 3):gmatch("[^\n]+") do
        if line:find(".lua", 1, true) and not line:find("violet_gate_watch", 1, true) then
            hits[#hits + 1] = line:gsub("^%s+", "")
        end
    end
    if #hits == 0 then return "engine" end
    return table.concat(hits, " | ")
end

local player_tf = 0
local camera_tf = 0
local arm_until = 0
local still_for = 0
local noted_still = false
local last_px, last_py, last_pz = nil, nil, nil
local last_cx, last_cy, last_cz = nil, nil, nil
local last_action = ""
local hooks_ready = false
local warp_ready = false

local function arm()
    arm_until = os.clock() + 5
    still_for = 0
    noted_still = false
end

local function same_transform(args, want)
    if want == 0 then return false end
    local this = nil
    local ok = pcall(function() this = sdk.to_managed_object(args[2]) end)
    if not ok or not this or not this.get_address then return false end
    local addr = nil
    pcall(function() addr = this:get_address() end)
    return addr == want
end

local function hook_name(type_name, method_name, label)
    local td = sdk.find_type_definition(type_name)
    if not td or not td.get_methods then return end
    local methods = nil
    pcall(function() methods = td:get_methods() end)
    if not methods then return end
    for _, method in ipairs(methods) do
        if method:get_name() == method_name then
            sdk.hook(method, function(args)
                local who = label
                if method_name == "set_Position" or method_name == "set_UniversalPosition" then
                    local on_body = same_transform(args, player_tf)
                    local on_cam = same_transform(args, camera_tf)
                    if not on_body and not on_cam then return end
                    local pos = nil
                    pcall(function() pos = sdk.to_valuetype(args[3], "via.vec3") end)
                    local x, y, z = xyz(pos)
                    local this = nil
                    pcall(function() this = sdk.to_managed_object(args[2]) end)
                    local old = nil
                    pcall(function() old = this and this:get_Position() end)
                    local ox, oy, oz = xyz(old)
                    if x and ox then
                        local jump = dist(x, y, z, ox, oy, oz)
                        if jump < (on_cam and 5 or 1.5) then return end
                        who = string.format("%s %s jumped %.1f m -> %.1f %.1f %.1f", on_cam and "camera" or "body", method_name, jump, x, y, z)
                    else
                        who = (on_cam and "camera " or "body ") .. method_name
                    end
                end
                note(who .. " from " .. lua_from())
                arm()
            end)
        end
    end
end

local function install_hooks()
    if not hooks_ready then
        hooks_ready = true
        hook_name("via.Transform", "set_Position", "set_Position")
        hook_name("via.Transform", "set_UniversalPosition", "set_UniversalPosition")
        hook_name("app.TimeSkipManager", "requestPlayerWarp", "requestPlayerWarp")
        hook_name("app.MainCameraController", "onWarpTarget", "onWarpTarget")
        note("Watching body, camera, warp, and the interact key.")
    end
    if warp_ready then return end
    local who = player()
    if not who or not who.get_type_definition then return end
    warp_ready = true
    local td = who:get_type_definition()
    local seen = {}
    while td do
        local methods = nil
        pcall(function() methods = td:get_methods() end)
        if methods then
            for _, method in ipairs(methods) do
                if method:get_name() == "warp" and not seen[method] then
                    seen[method] = true
                    sdk.hook(method, function(args)
                        local this = nil
                        pcall(function() this = sdk.to_managed_object(args[2]) end)
                        local mine = false
                        pcall(function() mine = this == who end)
                        if mine then
                            local pos = nil
                            pcall(function() pos = sdk.to_valuetype(args[3], "via.vec3") end)
                            local x, y, z = xyz(pos)
                            if x then
                                note(string.format("character:warp arg %.1f %.1f %.1f from %s", x, y, z, lua_from()))
                            else
                                note("character:warp from " .. lua_from())
                            end
                            arm()
                        end
                    end)
                end
            end
        end
        td = td.get_parent_type and td:get_parent_type() or nil
    end
end

local function key_down(name)
    local pressed = false
    pcall(function()
        local input = require("_NickCore/Utils/Input")
        if input.input_triggered(name) then pressed = true end
    end)
    return pressed
end

local trace_until = 0
local trace_next = 0
local JOINTS = { "Hip", "root", "Center", "Spine_2" }

local function nearest_circle(x, y, z)
    local gate = _G.VioletGate
    if not gate or not gate.circles or not x then return "no circles" end
    local best, best_d = nil, nil
    for i, circle in ipairs(gate.circles) do
        local d = dist(x, y, z, circle.x, circle.y, circle.z)
        if not best_d or d < best_d then
            best, best_d = i, d
        end
    end
    if not best then return "no circles" end
    return string.format("circle %d, %.1fm", best, best_d)
end

local function joint_xyz(transform, name)
    local joint = nil
    pcall(function() joint = transform:getJointByName(name) end)
    if not joint then return nil end
    local pos = nil
    pcall(function() pos = joint:get_Position() end)
    return xyz(pos)
end

local function fmt(x, y, z)
    if not x then return "missing" end
    return string.format("%.1f %.1f %.1f", x, y, z)
end

local function input_moving()
    local moving = false
    pcall(function()
        moving = require("_NickCore/Utils/Input").is_input_moving()
    end)
    return moving
end

local function snapshot(tag)
    local who = player()
    if not who then return end
    local go_tf, ch_tf = nil, nil
    pcall(function() go_tf = who:get_GameObject():get_Transform() end)
    pcall(function() ch_tf = who.get_Transform and who:get_Transform() end)
    local bx, by, bz = nil, nil, nil
    local hx, hy, hz = nil, nil, nil
    local cx, cy, cz = nil, nil, nil
    local uni = ""
    pcall(function()
        bx, by, bz = xyz(go_tf:get_Position())
    end)
    pcall(function()
        local up = go_tf:get_UniversalPosition()
        if up and up.ToString then uni = up:ToString() end
    end)
    local mesh_name = nil
    if go_tf then
        for _, name in ipairs(JOINTS) do
            local jx, jy, jz = joint_xyz(go_tf, name)
            if jx then
                hx, hy, hz = jx, jy, jz
                mesh_name = name
                break
            end
        end
    end
    pcall(function()
        cx, cy, cz = xyz(sdk.get_primary_camera():get_WorldMatrix()[3])
    end)
    local chx, chy, chz = nil, nil, nil
    if ch_tf and go_tf then
        local same = false
        pcall(function() same = ch_tf:get_address() == go_tf:get_address() end)
        if not same then
            pcall(function() chx, chy, chz = xyz(ch_tf:get_Position()) end)
        end
    end
    local gap = (bx and hx) and dist(bx, by, bz, hx, hy, hz) or -1
    local cam_body = (bx and cx) and dist(bx, by, bz, cx, cy, cz) or -1
    local cam_mesh = (hx and cx) and dist(hx, hy, hz, cx, cy, cz) or -1
    state.mesh = fmt(hx, hy, hz)
    state.gap = gap
    state.body_circle = nearest_circle(bx, by, bz)
    state.mesh_circle = nearest_circle(hx, hy, hz)
    note(string.format(
        "%s body %s (%s) mesh %s %s (%s) gap %.1f cam %.1f from body / %.1f from mesh input %s act %s uni %s",
        tag,
        fmt(bx, by, bz), state.body_circle,
        mesh_name or "none", fmt(hx, hy, hz), state.mesh_circle,
        gap, cam_body, cam_mesh,
        tostring(input_moving()),
        action_name(who),
        uni
    ))
    if chx then
        note(string.format("%s character transform %s (%s)", tag, fmt(chx, chy, chz), nearest_circle(chx, chy, chz)))
    end
end

local function begin_trace()
    trace_until = os.clock() + 3.2
    trace_next = 0
    snapshot("press")
end

local function keyboard_b()
    local pressed = false
    pcall(function()
        local hk = require("Hotkeys/Hotkeys")
        if hk.check_kb_key and hk.check_kb_key("B", false, true) then pressed = true end
        if hk.check_pad_button and hk.check_pad_button("B (Circle)", false, true) then pressed = true end
    end)
    return pressed
end

local TRAVEL_FILE = "reframework/autorun/violet_gate_travel.lua"
local travel_fn = nil
local travel_next = 0

local function refresh_travel()
    if travel_fn and os.clock() < travel_next then return end
    travel_next = os.clock() + 1
    local chunk = loadfile(TRAVEL_FILE)
    if not chunk then return end
    local ok, fn = pcall(chunk)
    if ok and type(fn) == "function" then travel_fn = fn end
end

re.on_frame(function()
    install_hooks()
    refresh_travel()
    if travel_fn and _G.VioletGate then
        pcall(travel_fn, _G.VioletGate)
    end
    local who = player()
    if not who then return end

    local pp = nil
    pcall(function()
        local tf = who:get_GameObject():get_Transform()
        player_tf = tf:get_address()
        pp = tf:get_Position()
    end)
    local cp = nil
    pcall(function()
        local cam = sdk.get_primary_camera()
        local tf = cam and cam:get_GameObject():get_Transform()
        if tf then camera_tf = tf:get_address() end
        cp = cam and cam:get_WorldMatrix()[3]
    end)

    local px, py, pz = xyz(pp)
    local cx, cy, cz = xyz(cp)
    local act = action_name(who)
    state.action = act
    if px then state.player = string.format("%.1f  %.1f  %.1f", px, py, pz) end
    if cx then state.camera = string.format("%.1f  %.1f  %.1f", cx, cy, cz) end
    if px and cx then state.apart = dist(px, py, pz, cx, cy, cz) end

    local gate = _G.VioletGate
    state.circles = gate and gate.circles and #gate.circles or 0
    state.inside = false
    if gate and gate.circles and px then
        for _, circle in ipairs(gate.circles) do
            if dist(px, py, pz, circle.x, circle.y, circle.z) <= 3 then
                state.inside = true
                break
            end
        end
    end

    if key_down("Interact") or keyboard_b() then
        note(string.format("key B / Interact  inside=%s  action=%s", tostring(state.inside), act))
        arm()
        begin_trace()
    end

    if px and last_px then
        local moved = dist(px, py, pz, last_px, last_py, last_pz)
        if moved > 3 then
            note(string.format("body jumped %.1f m to %.1f %.1f %.1f  action=%s", moved, px, py, pz, act))
            arm()
        end
        if moved < 0.05 then
            still_for = still_for + 0.016
        else
            still_for = 0
            noted_still = false
        end
    end
    if cx and last_cx then
        local moved = dist(cx, cy, cz, last_cx, last_cy, last_cz)
        if moved > 15 then
            note(string.format("camera jumped %.1f m to %.1f %.1f %.1f  (body is %.1f m away)", moved, cx, cy, cz, state.apart))
            arm()
        end
    end
    if act ~= last_action and act ~= "" then
        note("action " .. (last_action ~= "" and last_action or "(none)") .. " -> " .. act)
    end
    if os.clock() < arm_until and still_for > 1.2 and not noted_still then
        noted_still = true
        note("body stayed still for 1.2s after a press or a jump. action=" .. act .. string.format("  camera %.1f m away", state.apart))
    end
    if px and cx and state.apart > 80 then
        if not state.far then
            state.far = true
            note(string.format("camera is %.0f m from the body", state.apart))
        end
    else
        state.far = false
    end

    local now = os.clock()
    if now < trace_until and now >= trace_next then
        trace_next = now + 0.25
        snapshot(string.format("t+%.2f", 3.2 - (trace_until - now)))
    end

    last_px, last_py, last_pz = px, py, pz
    last_cx, last_cy, last_cz = cx, cy, cz
    last_action = act
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Violet Gate Watch") then return end
    imgui.text("Body   " .. state.player .. "  " .. (state.body_circle or ""))
    imgui.text("Mesh   " .. (state.mesh or "") .. "  " .. (state.mesh_circle or ""))
    imgui.text(string.format("Mesh off body  %.1f m", state.gap or -1))
    imgui.text("Camera " .. state.camera)
    imgui.text(string.format("Camera off body  %.1f m", state.apart))
    imgui.text("Action " .. (state.action ~= "" and state.action or "(none)"))
    imgui.text(string.format("Circles %d   standing in one: %s", state.circles, tostring(state.inside)))
    imgui.text("Log: reframework/data/violet_gate_watch.txt")
    imgui.separator()
    local start_at = math.max(1, #lines - 11)
    for i = start_at, #lines do
        imgui.text_wrapped(lines[i])
    end
    if imgui.button("Clear") then
        for i = #lines, 1, -1 do lines[i] = nil end
    end
    imgui.tree_pop()
end)

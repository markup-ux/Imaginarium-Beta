-- Uses Callbacks
-- Violet circle used as a waygate.
-- Each circle stays for 30 minutes, or until a fifth cast removes the oldest.
-- Standing in one shows Aetherlink. F (Interact) moves you to the next circle.
-- Examine and Collect use that same button and come first.

local MAX_CIRCLES = 4
local STAND = 3.0
local WAIT = 0.6

local gate = _G.VioletGate
if not gate then
    gate = { circles = {}, next_ok = 0, showing = false, saved = nil }
    _G.VioletGate = gate
end

local function say(msg)
    print("[VioletGate] " .. msg)
    pcall(function() log.info("[VioletGate] " .. msg) end)
    local watch = _G.VioletGateWatch
    if watch and watch.note then watch.note(msg) end
end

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

local function hold_player(go)
    if not go then return end
    local effect = nil
    pcall(function()
        effect = go:call("getComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer"))
    end)
    if not effect then return end
    pcall(function() effect:call("set_Speed(System.Single)", 0.0) end)
    pcall(function() effect:call("set_Pause(System.Boolean)", true) end)
end

local function walk(xform)
    local child = nil
    pcall(function() child = xform:get_Child() end)
    while child do
        local go = nil
        pcall(function() go = child:get_GameObject() end)
        hold_player(go)
        walk(child)
        local nxt = nil
        pcall(function() nxt = child:get_Next() end)
        child = nxt
    end
end

local function hold_shell(shell)
    if not shell then return end
    pcall(function()
        local go = shell:get_GameObject()
        hold_player(go)
        if go then walk(go:get_Transform()) end
    end)
    pcall(function()
        local box = shell:get_ShellEffectContainer()
        if not box or not box.get_GameObject then return end
        local go = box:get_GameObject()
        if not go then return end
        hold_player(go)
        walk(go:get_Transform())
    end)
end

-- warp() moves the body and the camera. The drawn skeleton stays on the old
-- circle, so the hip is carried along with the same offset it had before.
local function hip_offset(who)
    local ox, oy, oz = 0, 1.0, 0
    pcall(function()
        local tf = who:get_GameObject():get_Transform()
        local body = tf:get_Position()
        local hip = tf:getJointByName("Hip")
        local pos = hip and hip:get_Position()
        if body and pos then
            ox, oy, oz = pos.x - body.x, pos.y - body.y, pos.z - body.z
        end
    end)
    return ox, oy, oz
end

local function write_pose(who, spot, quiet)
    local ctx = nil
    pcall(function() ctx = who:get_field("<PosRotContext>k__BackingField") end)
    if not ctx then
        if not quiet then say("no saved pose") end
        return
    end
    local wrote = false
    pcall(function() ctx:set_Pos(spot); wrote = true end)
    if not wrote then pcall(function() ctx:call("set_Pos(via.vec3)", spot); wrote = true end) end
    if not wrote then pcall(function() ctx:set_Position(spot); wrote = true end) end
    if quiet then return end
    if wrote then say("saved pose moved") else say("saved pose had no setter") end
end

local function shift_joints(tf, dx, dy, dz)
    local joints = nil
    pcall(function() joints = tf:get_Joints() end)
    if not joints or not joints.get_Count then return false end
    local n = joints:get_Count()
    for i = 0, n - 1 do
        local joint = joints:get_Item(i)
        local pos = joint and joint:get_Position()
        if pos then
            joint:set_Position(Vector3f.new(pos.x + dx, pos.y + dy, pos.z + dz))
        end
    end
    return true
end

local function pull_mesh()
    local hold = gate.mesh_sync
    if not hold or hold.left <= 0 or hold.bad then return end
    hold.left = hold.left - 1
    local who = player()
    if not who then return end
    local tf, body, hip_pos = nil, nil, nil
    pcall(function()
        tf = who:get_GameObject():get_Transform()
        body = tf:get_Position()
        local hip = tf:getJointByName("Hip")
        hip_pos = hip and hip:get_Position()
    end)
    if not body or not hip_pos then return end
    local ex, ey, ez = hip_pos.x - (body.x + hold.ox), hip_pos.y - (body.y + hold.oy), hip_pos.z - (body.z + hold.oz)
    local gap = math.sqrt(ex * ex + ey * ey + ez * ez)
    if gap < 1.5 then
        hold.still = (hold.still or 0) + 1
        if hold.still > 8 then hold.left = 0 say("mesh caught up") end
        return
    end
    hold.still = 0
    pcall(function() write_pose(who, Vector3f.new(body.x, body.y, body.z), true) end)
    local shifted = false
    pcall(function() shifted = shift_joints(tf, -ex, -ey, -ez) end)
    if not shifted then return end
    local after = nil
    pcall(function()
        local hip = tf:getJointByName("Hip")
        after = hip and hip:get_Position()
    end)
    if not after then return end
    local ax, ay, az = after.x - (body.x + hold.ox), after.y - (body.y + hold.oy), after.z - (body.z + hold.oz)
    if math.sqrt(ax * ax + ay * ay + az * az) > gap + 5 then
        hold.bad = true
        say("mesh joint write rejected")
    end
end

local function place_body(dest)
    local who = player()
    if not who or not dest or not dest.x then return false end
    local spot = Vector3f.new(dest.x, dest.y + 0.2, dest.z)
    local rot = nil
    pcall(function() rot = who:get_GameObject():get_Transform():get_Rotation() end)
    local opt = nil
    pcall(function()
        local field = sdk.find_type_definition("app.CharacterWarpOption"):get_field("ResetPosRotContext")
        opt = field and field:get_data(nil)
    end)
    if opt ~= nil and rot then
        local ok, err = pcall(function()
            who:call("warp(via.vec3, via.Quaternion, app.CharacterWarpOption)", spot, rot, opt)
        end)
        if ok then
            local ox, oy, oz = hip_offset(who)
            write_pose(who, spot)
            gate.mesh_sync = { left = 90, ox = ox, oy = oy, oz = oz, bad = false, still = 0 }
            say(string.format("warp reset %.1f %.1f %.1f", dest.x, dest.y + 0.2, dest.z))
            return true
        end
        say("Reset warp failed: " .. tostring(err))
    end
    local ox, oy, oz = hip_offset(who)
    local ok, err = pcall(function()
        who:warp(spot, rot)
    end)
    if not ok then
        say("Move failed: " .. tostring(err))
        return false
    end
    gate.mesh_sync = { left = 45, ox = ox, oy = oy, oz = oz, bad = false }
    say(string.format("warp %.1f %.1f %.1f", dest.x, dest.y + 0.2, dest.z))
    return true
end

local function interact_pressed()
    local pressed = false
    pcall(function()
        local input = require("_NickCore/Utils/Input")
        if input.input_triggered("Interact") then pressed = true end
    end)
    if pressed then return true end
    if not hk then return false end
    if hk.check_kb_key and hk.check_kb_key("B", false, true) then return true end
    if hk.check_pad_button and hk.check_pad_button("B (Circle)", false, true) then return true end
    return false
end

local function b_button()
    local scene = nil
    pcall(function()
        scene = sdk.call_native_func(
            sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"),
            "get_CurrentScene")
    end)
    if not scene then return nil end
    local ui = nil
    pcall(function() ui = scene:call("findGameObject(System.String)", "ui010201") end)
    if not ui or not ui.get_Valid or not ui:get_Valid() then return nil end
    local base = nil
    pcall(function() base = ui:call("getComponent(System.Type)", sdk.typeof("app.GUIBase")) end)
    if not base or not base.get_Valid or not base:get_Valid() then return nil end
    local root = nil
    pcall(function() root = base:get_field("Root") or base.Root end)
    if not root then return nil end
    local button = nil
    pcall(function()
        local getter = sdk.find_type_definition("via.gui.Control"):get_method("getObject(System.String)")
        button = getter:call(root, "PNL_top/PNL_R02/PNL_txt/mtx_00")
    end)
    return button
end

local function show_prompt()
end

local function hide_prompt()
end

local function destroy_go(go)
    if go == nil then return end
    pcall(function()
        if go.get_Valid == nil or go:get_Valid() then go:destroy(go) end
    end)
end

local function alive(circle)
    if not circle or circle.dropped then return false end
    if circle.uni and circle.born and (os.clock() - circle.born) < 30 * 60 then
        return true
    end
    if not circle.go then return false end
    local ok, valid = pcall(function()
        if circle.go.get_Valid then return circle.go:get_Valid() end
        return true
    end)
    return ok and valid
end

local function camera_lost()
    local who = player()
    local cam = nil
    pcall(function() cam = sdk.get_primary_camera() end)
    if not who or not cam then return false end
    local pp, cp = nil, nil
    pcall(function() pp = who:get_GameObject():get_Transform():get_Position() end)
    pcall(function() cp = cam:get_WorldMatrix()[3] end)
    if not pp or not cp then return false end
    local dx, dy, dz = cp.x - pp.x, cp.y - pp.y, cp.z - pp.z
    return dx * dx + dy * dy + dz * dz > 80 * 80
end

local function recover_view()
    if not camera_lost() then return end
    pcall(function()
        local cam_mgr = sdk.get_managed_singleton("app.CameraManager")
        local ctrl = cam_mgr._MainCameraControllers[0]._CurrentCameraController
        ctrl:call("onWarpTarget()")
    end)
    pcall(function()
        local who = player()
        local am = who and who:get_ActionManager()
        if not am then return end
        if am.Fsm and am.Fsm.restartTree then am.Fsm:restartTree() end
        am:endAction(0)
        am:endAction(1)
        am:requestActionCore(0, "NormalLocomotion", 0)
    end)
    say("Camera was off the character. Put it back and released the body.")
end

gate.tick = function()
    gate.skip_cam = false
    if not gate.cam_checked then
        gate.cam_checked = true
        recover_view()
    end

    local circles = gate.circles
    local i = 1
    while i <= #circles do
        local circle = circles[i]
        if not alive(circle) then
            table.remove(circles, i)
        else
            if os.clock() - circle.born >= WAIT then
                hold_shell(circle.shell)
            end
            i = i + 1
        end
    end

    local pin_all = _G.VioletGateTravel and _G.VioletGateTravel.pin_all
    if pin_all then pcall(pin_all, gate) end

    local who = player()
    local here = nil
    if who then
        local pos = nil
        pcall(function() pos = who:get_GameObject():get_Transform():get_Position() end)
        if pos then
            for n, circle in ipairs(circles) do
                local dx, dy, dz = pos.x - circle.x, pos.y - circle.y, pos.z - circle.z
                if dx * dx + dy * dy + dz * dz <= STAND * STAND then
                    here = n
                    break
                end
            end
        end
    end

    local ready = _G.VioletGateTravel and _G.VioletGateTravel.circle_ready
    local kneeling = _G.VioletGateTravel and _G.VioletGateTravel.still_kneeling
    local dest = here and circles[(here % #circles) + 1]
    local can_use = here and #circles >= 2 and dest
        and (not ready or ready(circles[here]) and ready(dest))
        and not (kneeling and who and kneeling(who))
    if can_use then
        show_prompt()
    else
        hide_prompt()
    end
end

if not gate.hooked then
    gate.hooked = true
    re.on_frame(function()
        local current = _G.VioletGate
        if current and current.tick then current.tick() end
    end)
end

if not gate.cam_hook then
    gate.cam_hook = true
    local method = sdk.find_type_definition("app.MainCameraController"):get_method("onWarpTarget()")
    if method then
        sdk.hook(method, function(args)
            local current = _G.VioletGate
            if current and current.skip_cam then
                current.skip_cam = false
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end)
    end
end

if Node._gate_done then return end
if not Shell then
    if Hold then Hold() end
    return
end

local go = nil
pcall(function() go = Shell:get_GameObject() end)
if not go then
    if Hold then Hold() end
    return
end

local pos = nil
local uni = nil
pcall(function()
    local tf = go:get_Transform()
    pos = tf:get_Position()
    uni = universal_string(tf)
end)
if not pos then
    if Hold then Hold() end
    return
end

pcall(function() if go.add_ref then go:add_ref() end end)
pcall(function() if Shell.add_ref then Shell:add_ref() end end)

while #gate.circles >= MAX_CIRCLES do
    local old = table.remove(gate.circles, 1)
    if old then
        old.dropped = true
        local retire = _G.VioletGateTravel and _G.VioletGateTravel.retire
        if retire then
            pcall(retire, old)
        else
            destroy_go(old.go)
        end
    end
end

table.insert(gate.circles, {
    x = pos.x,
    y = pos.y,
    z = pos.z,
    uni = uni,
    go = go,
    shell = Shell,
    born = os.clock(),
})

Node._gate_done = true
say("Circle " .. #gate.circles .. " of " .. MAX_CIRCLES)

-- One check after a script reset. If a circle move left the camera far from
-- the character, put the camera back on the body and let the body move again.
-- Does not move the character and does not touch the camera transform.

local checked = false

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

re.on_frame(function()
    if checked then return end
    local who = player()
    local cam = nil
    pcall(function() cam = sdk.get_primary_camera() end)
    if not who or not cam then return end

    local pp, cp = nil, nil
    pcall(function() pp = who:get_GameObject():get_Transform():get_Position() end)
    pcall(function() cp = cam:get_WorldMatrix()[3] end)
    checked = true
    if not pp or not cp then return end

    local dx, dy, dz = cp.x - pp.x, cp.y - pp.y, cp.z - pp.z
    if dx * dx + dy * dy + dz * dz < 80 * 80 then return end

    pcall(function()
        local cam_mgr = sdk.get_managed_singleton("app.CameraManager")
        local ctrl = cam_mgr._MainCameraControllers[0]._CurrentCameraController
        ctrl:call("onWarpTarget()")
    end)
    pcall(function()
        local am = who:get_ActionManager()
        if not am then return end
        if am.Fsm and am.Fsm.restartTree then am.Fsm:restartTree() end
        am:endAction(0)
        am:endAction(1)
        am:requestActionCore(0, "NormalLocomotion", 0)
    end)
    print("[VioletGate] Camera was off the character. Put it back and released the body.")
end)

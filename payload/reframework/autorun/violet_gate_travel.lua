-- F travels between violet circles. On a controller that button is B.
-- Casting the skill only places a circle.
-- The warp has to run inside input processing. Doing it later moves the
-- body and the camera and leaves the drawn model on the old circle.
-- F does nothing unless two or more circles are already out, you are standing
-- in one, and the game does not already have something to examine or collect.

local STAND = 3.0
local HOLD_FRAMES = 8
local READY = 0.6
local FAR = 200
local USE_FADE = false
local REDRAW = 120
local KEEP = 30 * 60
local FRAME_RATE = 60

local T = _G.VioletGateTravel or {}
_G.VioletGateTravel = T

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

local function pressed()
    local down = false
    pcall(function()
        if require("_NickCore/Utils/Input").input_triggered("Interact") then down = true end
    end)
    return down
end

local function game_wants_interact()
    local mgr = nil
    pcall(function() mgr = sdk.get_managed_singleton("app.InteractManager") end)
    if not mgr then return false end
    local interacting, enabled, has = false, false, false
    pcall(function() interacting = mgr:call("isInteracting()") == true end)
    if interacting then return true end
    pcall(function() enabled = mgr:call("isEnablePlayerInteract()") == true end)
    pcall(function() has = mgr:call("hasHighestPriorityObjectForPlayer()") == true end)
    return enabled and has
end

local function hint_ui()
    if T.hint and T.hint.get_Valid and T.hint:get_Valid() then return T.hint end
    local list = nil
    pcall(function() list = sdk.get_managed_singleton("app.GuiManager")._GUIList end)
    if not list then return nil end
    local count = list:get_Count()
    for i = 0, count - 1 do
        local item = list[i]
        if item and item:get_type_definition():get_name() == "ui020701" then
            T.hint = item
            return item
        end
    end
    return nil
end

local function set_hint_text(node, words)
    if not node then return end
    local text = sdk.create_managed_string(words)
    if MethodLibrary and MethodLibrary.gui_text_set_message_simplified then
        pcall(function() MethodLibrary.gui_text_set_message_simplified(node, text) end)
    end
    pcall(function() node:set_Message(text) end)
end

local function empty_guid()
    if T.empty_guid ~= nil then return T.empty_guid or nil end
    local guid = nil
    pcall(function()
        guid = sdk.find_type_definition("System.Guid"):get_field("Empty"):get_data(nil)
    end)
    T.empty_guid = guid or false
    return guid
end

local function show_flow()
    if T.flow_disp ~= nil then return T.flow_disp end
    local flow = nil
    pcall(function()
        flow = sdk.find_type_definition("app.ui020701.FlowId"):get_field("Disp"):get_data(nil)
    end)
    T.flow_disp = flow
    return flow
end

local function request_prompt(ui, circle)
    local guid = empty_guid()
    if not ui or not circle or not guid then return end
    local go = circle.go
    if not go then
        local who = player()
        go = who and who:get_GameObject()
    end
    if not go then return end
    local pos = Vector3f.new(circle.x, circle.y + 0.8, circle.z)
    ui:call(
        "reqDraw(via.vec3, System.Guid, via.GameObject, System.Boolean)",
        pos, guid, go, false)
end

local function place_prompt(ui, circle)
    local world = Vector3f.new(circle.x, circle.y + 0.9, circle.z)
    ui.WorldPos = world
    ui.IsReqDraw = true
    ui.HideCount = 0
    if ui.PnlTop then pcall(function() ui.PnlTop:set_Visible(true) end) end
    if ui.PnlInteract then pcall(function() ui.PnlInteract:set_Visible(true) end) end
    if ui.PnlItem then pcall(function() ui.PnlItem:set_Visible(false) end) end
    if ui.PnlNPCName then pcall(function() ui.PnlNPCName:set_Visible(false) end) end
    set_hint_text(ui.TxtInteract, "Aetherlink")
    pcall(function() ui:call("updateFlow()") end)
end

local function show_native_hint()
end

local function hide_native_hint()
end

local function release_game_prompt()
    if T.released_prompt then return end
    T.released_prompt = true
    T.hint_on = false
    T.prompt_circle = nil
    T.prompt_target = nil
    local ui = hint_ui()
    if not ui then
        say("gather prompts left to the game")
        return
    end
    pcall(function() ui:set_Enabled(true) end)
    pcall(function() ui:call("setActive(System.Boolean)", true) end)
    pcall(function() ui:call("setUpdateSelf(System.Boolean)", true) end)
    pcall(function() ui:call("setDrawSelf(System.Boolean)", true) end)
    pcall(function() ui:call("setUpdateDrawSelf(System.Boolean, System.Boolean)", true, true) end)
    pcall(function() ui.HideCount = 0 end)
    say("gather prompts handed back")
end

if not T.draw_hook then
    T.draw_hook = true
    re.on_pre_gui_draw_element(function(element)
        local circle = T.prompt_circle
        if not circle or not element then return true end
        local name = nil
        pcall(function() name = element:get_type_definition():get_name() end)
        if name ~= "ui020701" then return true end
        pcall(function()
            local flow = show_flow()
            if flow ~= nil then
                element:call("setFlowId(app.ui020701.FlowId, System.Boolean)", flow, true)
            end
            request_prompt(element, circle)
            if element.PnlInteract then element.PnlInteract:set_Visible(true) end
            if element.PnlItem then element.PnlItem:set_Visible(false) end
            if element.PnlNPCName then element.PnlNPCName:set_Visible(false) end
            set_hint_text(element.TxtInteract, "Aetherlink")
        end)
        return true
    end)
end

if not T.place_hook then
    T.place_hook = true
    local method = sdk.find_type_definition("app.ui020701"):get_method("update")
    sdk.hook(method, function(args)
        T.place_ui = sdk.to_managed_object(args[2])
    end, function(retval)
        local ui = T.place_ui
        local circle = T.prompt_target
        T.place_ui = nil
        if ui and circle then pcall(place_prompt, ui, circle) end
        return retval
    end)
end

if not T.hint_late then
    T.hint_late = true
    re.on_application_entry("LateUpdateBehavior", function()
        local show = T.show_hint
        if show then show() end
    end)
end

local ICON_LUA = "reframework/autorun/aetherlink_icon.lua"
local ICON_REV = 2

local function icon_sprite()
    if T.icon_rev == ICON_REV then return T.icon_sprite or nil end
    local chunk = loadfile(ICON_LUA)
    if not chunk then
        T.icon_sprite = false
        T.icon_rev = ICON_REV
        say("prompt icon failed")
        return nil
    end
    local ok, data = pcall(chunk)
    if ok and type(data) == "table" and data.runs then
        T.icon_sprite = data
        T.icon_rev = ICON_REV
        say("prompt icon loaded")
    else
        T.icon_sprite = false
        T.icon_rev = ICON_REV
        say("prompt icon failed")
    end
    return T.icon_sprite or nil
end

local function draw_icon_prompt(circle)
    local screen = nil
    pcall(function()
        screen = draw.world_to_screen(Vector3f.new(circle.x, circle.y + 1.25, circle.z))
    end)
    if not screen then return end
    local sprite = icon_sprite()
    local size = 36
    local label = "F   Aetherlink"
    local text_w, text_h = 96, 16
    pcall(function()
        local a, b = imgui.calc_text_size(label)
        if type(a) == "number" and type(b) == "number" then
            text_w, text_h = a, b
        elseif a and a.x then
            text_w, text_h = a.x, a.y
        end
    end)
    local gap = 8
    local total = (sprite and size or 0) + gap + text_w
    local left = screen.x - total * 0.5
    local top = screen.y - size * 0.5
    if sprite then
        local cell = size / sprite.grid
        for _, run in ipairs(sprite.runs) do
            draw.filled_rect(left + run[2] * cell, top + run[1] * cell, math.max(cell, run[3] * cell), math.max(cell, 1), run[4])
        end
    end
    draw.text(label, left + (sprite and size or 0) + gap, top + (size - text_h) * 0.5, 0xFFF7F4EC)
end

function T.show_hint()
    T.prompt_circle = nil
    T.prompt_target = nil
    if T.ease then T.ease() end
end

local function restore_skill_label(gate)
    if not gate or not gate.showing or not gate.saved then return end
    pcall(function()
        local scene = sdk.call_native_func(
            sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"),
            "get_CurrentScene")
        if not scene then return end
        local ui = scene:call("findGameObject(System.String)", "ui010201")
        if not ui or not ui:get_Valid() then return end
        local base = ui:call("getComponent(System.Type)", sdk.typeof("app.GUIBase"))
        if not base or not base:get_Valid() then return end
        local root = base:get_field("Root") or base.Root
        if not root then return end
        local getter = sdk.find_type_definition("via.gui.Control"):get_method("getObject(System.String)")
        local button = getter:call(root, "PNL_top/PNL_R02/PNL_txt/mtx_00")
        if not button then return end
        button:set_Message(sdk.create_managed_string(gate.saved))
    end)
end

local function warp_option()
    local opt = T.option
    if opt ~= nil then return opt end
    local field = sdk.find_type_definition("app.CharacterWarpOption"):get_field("ResetPosRotContext")
    opt = field and field:get_data(nil)
    if opt == nil then error("ResetPosRotContext missing") end
    T.option = opt
    return opt
end

local function place(who, spot, rot)
    who:call("warp(via.vec3, via.Quaternion, app.CharacterWarpOption)", spot, rot, warp_option())
    pcall(function()
        who:get_GameObject():get_Transform():set_Position(spot)
    end)
    pcall(function()
        who:call("get_PosRotRecorder"):call("resetHistory()")
    end)
end

function T.step()
    local cur = T.cur
    if not cur then return end
    local who = player()
    if not who then return end
    local mine = nil
    pcall(function() mine = who:get_Input() end)
    if not mine or mine:get_address() ~= cur:get_address() then return end
    local job = T.job
    if job then
        local spot = Vector3f.new(job.x, job.y, job.z)
        local pos = who:get_GameObject():get_Transform():get_Position()
        local dx, dy, dz = pos.x - job.x, pos.y - job.y, pos.z - job.z
        if job.first or (dx * dx + dy * dy + dz * dz) > 0.25 then
            place(who, spot, job.rot)
            if job.first then
                say(string.format("B travel to %.1f %.1f %.1f", job.x, job.y, job.z))
            end
        end
        job.first = false
        job.frames = job.frames - 1
        if job.frames <= 0 then
            T.job = nil
            T.report_at = os.clock() + 0.4
        end
    end
    if T.catch then T.catch(who) end
end

local function pin(circle, shell)
    local left = KEEP - (os.clock() - (circle.born or os.clock()))
    local timer = nil
    pcall(function() timer = shell["<LiveTimer>k__BackingField"] end)
    if not timer then return left > 0 end
    local elapsed = timer._ElapsedFrame or 0
    local finish = timer._FinishFrame or 0
    if not circle.timer_noted then
        circle.timer_noted = true
        if finish == math.huge then
            say("circle timer was unlimited; capping it at 30 minutes")
        else
            say(string.format("circle timer had %.0f s left; holding it for 30 minutes", (finish - elapsed) / FRAME_RATE))
        end
    end
    if left <= 0 then
        timer._FinishFrame = elapsed
        return false
    end
    timer._FinishFrame = elapsed + left * FRAME_RATE
    pcall(function() shell["<RequestFinishReason>k__BackingField"] = 0 end)
    return true
end

local function circle_for(shell)
    local gate = _G.VioletGate
    local circles = gate and gate.circles
    if not circles or not shell then return nil end
    local addr = nil
    pcall(function() addr = shell:get_address() end)
    if not addr then return nil end
    for _, circle in ipairs(circles) do
        local caddr = nil
        pcall(function()
            if circle.shell then caddr = circle.shell:get_address() end
        end)
        if caddr == addr then return circle end
    end
    return nil
end

function T.pin_all(gate)
    local circles = gate and gate.circles
    if not circles then return end
    for _, circle in ipairs(circles) do
        if circle.shell then pcall(pin, circle, circle.shell) end
    end
end

function T.keep_circle_go(go)
    if not go or T.wiping then return false end
    local dying = T.dying
    if dying then
        local addr = nil
        pcall(function()
            if go.get_Valid and go:get_Valid() == false then return end
            addr = go:get_address()
        end)
        if addr and dying[addr] then return false end
    end
    local gate = _G.VioletGate
    local circles = gate and gate.circles
    if not circles then return false end
    local set = {}
    for _, circle in ipairs(circles) do
        if circle.go and not circle.dropped then
            local addr = nil
            pcall(function()
                if circle.go.get_Valid == nil or circle.go:get_Valid() then
                    addr = circle.go:get_address()
                end
            end)
            if addr then set[addr] = true end
        end
    end
    local function marked(obj)
        if not obj then return false end
        local addr = nil
        pcall(function()
            if obj.get_Valid and obj:get_Valid() == false then return end
            addr = obj:get_address()
        end)
        return addr ~= nil and set[addr] == true
    end
    if marked(go) then return true end
    local xform = nil
    pcall(function() xform = go:get_Transform() end)
    for _ = 1, 8 do
        if not xform then return false end
        local parent = nil
        pcall(function() parent = xform:get_Parent() end)
        if not parent then return false end
        local pgo = nil
        pcall(function()
            if parent.get_Valid and parent:get_Valid() == false then return end
            pgo = parent:get_GameObject()
        end)
        if marked(pgo) then return true end
        xform = parent
    end
    return false
end

if not T.keep_hook then
    local method = sdk.find_type_definition("via.GameObject"):get_method("destroy(via.GameObject)")
    if method then
        sdk.hook(method, function(args)
            local keep = T.keep_circle_go
            if not keep then return end
            local go = nil
            pcall(function() go = sdk.to_managed_object(args[3]) end)
            if not go then pcall(function() go = sdk.to_managed_object(args[2]) end) end
            if go and keep(go) then
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end)
        T.keep_hook = true
        say("circles stay until a fifth cast")
    else
        say("could not hold the circle model")
    end
end

if not T.finish_hook then
    local method = sdk.find_type_definition("app.Shell"):get_method("checkFinish")
    sdk.hook(method, function(args)
        local shell = sdk.to_managed_object(args[2])
        local circle = circle_for(shell)
        if circle and not circle.dropped then
            pin(circle, shell)
            thread.get_hook_storage().retval = sdk.to_ptr(false)
        end
    end, function(retval)
        local stored = thread.get_hook_storage().retval
        thread.get_hook_storage().retval = nil
        return stored or retval
    end)
    T.finish_hook = true
    say("circle lifetime held at 30 minutes")
end

if not T.finish_skip then
    local method = sdk.find_type_definition("app.Shell"):get_method("checkFinish")
    if method then
        sdk.hook(method, function(args)
            local shell = nil
            pcall(function() shell = sdk.to_managed_object(args[2]) end)
            local circle = shell and circle_for(shell)
            if circle and not circle.dropped then
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end)
        T.finish_skip = true
    end
end

function T.block_unregist(shell)
    return circle_for(shell) ~= nil
end

if not T.unreg_hook then
    T.unreg_hook = true
    local method = sdk.find_type_definition("app.ShellManager"):get_method("unregistShell(app.Shell)")
    sdk.hook(method, function(args)
        local block = T.block_unregist
        if not block then return end
        local shell = nil
        pcall(function() shell = sdk.to_managed_object(args[3]) end)
        if not shell then pcall(function() shell = sdk.to_managed_object(args[2]) end) end
        if shell and block(shell) then
            return sdk.PreHookResult.SKIP_ORIGINAL
        end
    end)
end

if not T.hooked then
    local method = sdk.find_type_definition("app.UserInputManager"):get_method("updateInput")
    sdk.hook(method, function(args)
        T.cur = nil
        pcall(function() T.cur = sdk.to_managed_object(args[3]) end)
    end, function(retval)
        if T.step then pcall(T.step) end
        T.cur = nil
        return retval
    end)
    T.hooked = true
    say("travel hooked to input")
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

local function still_kneeling(who)
    return action_name(who):find("PlantPowder", 1, true) ~= nil
end

local function circle_ready(circle)
    return circle and circle.born and (os.clock() - circle.born) >= READY
end

T.circle_ready = circle_ready
T.still_kneeling = still_kneeling

local function current_scene()
    local sc = nil
    pcall(function()
        sc = sdk.call_native_func(
            sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"),
            "get_CurrentScene")
    end)
    return sc
end

local function copy_value(src)
    if src == nil then return nil end
    local td = nil
    pcall(function() td = src:get_type_definition() end)
    if not td or not td.get_valuetype_size then return nil end
    local dst = nil
    local ok = pcall(function()
        dst = ValueType.new(td)
        local size = td:get_valuetype_size()
        for i = 0, size - 1 do
            dst:write_byte(i, src:read_byte(i))
        end
    end)
    if ok then return dst end
    return nil
end

local function capture_uni(x, y, z)
    local sc = current_scene()
    if not sc then return nil end
    local uni = nil
    local ok = pcall(function()
        uni = sc:toUniversalPosition(Vector3f.new(x, y, z))
    end)
    if not ok or uni == nil then return nil end
    return copy_value(uni) or uni
end

local function local_from(circle)
    if not circle.uni then return nil end
    local sc = current_scene()
    if not sc then return nil end
    local pos = nil
    local ok = pcall(function()
        pos = sc:fromUniversalPosition(circle.uni)
    end)
    if not ok or not pos or pos.x == nil then return nil end
    return pos
end

local function shell_up(circle)
    local go = circle and circle.go
    if not go then return false end
    local ok, valid = pcall(function()
        if go.get_Valid then return go:get_Valid() end
        return true
    end)
    return ok and valid == true
end

local function component_go(comp)
    if not comp or not comp.get_Valid then return nil end
    local valid = false
    local ok = pcall(function() valid = comp:get_Valid() end)
    if not ok or not valid then return nil end
    local go = nil
    ok = pcall(function() go = comp:get_GameObject() end)
    if not ok then return nil end
    return go
end

local function each_effect(go, fn, depth)
    if not go or (depth or 0) > 6 then return end
    local effect = nil
    pcall(function()
        effect = go:call("getComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer"))
    end)
    if effect then fn(effect) end
    local xform = nil
    pcall(function() xform = go:get_Transform() end)
    if not xform then return end
    local child = nil
    pcall(function() child = xform:get_Child() end)
    while child do
        local child_go = nil
        pcall(function() child_go = child:get_GameObject() end)
        each_effect(child_go, fn, (depth or 0) + 1)
        local nxt = nil
        pcall(function() nxt = child:get_Next() end)
        child = nxt
    end
end

local function effect_held(effect)
    local paused = nil
    local ok_pause = pcall(function() paused = effect:call("get_Paused()") end)
    if not ok_pause then return nil end
    return paused == true
end

local function restart_effect(effect)
    pcall(function() effect:call("set_Pause(System.Boolean)", false) end)
    pcall(function() effect:call("set_Speed(System.Single)", 1) end)
    pcall(function() effect:call("reset()") end)
    pcall(function() effect:call("play()") end)
    pcall(function() effect:call("play(System.Int32)", 0) end)
end

local function release_shell(circle)
    local go = circle.go
    circle.go = nil
    circle.shell = nil
    circle.req = nil
    circle.redraw_fail = nil
    circle.shown_at = nil
    circle.effect_seen = nil
    if go then
        pcall(function()
            if go.get_Valid == nil or go:get_Valid() then go:destroy(go) end
        end)
    end
end

local function circle_effect_held(circle)
    local shell = circle.shell
    local found, held, known = false, false, true
    local function check(go)
        each_effect(go, function(effect)
            found = true
            local state = effect_held(effect)
            if state == nil then known = false end
            if state then held = true end
        end)
    end
    pcall(function() check(component_go(shell)) end)
    pcall(function()
        check(component_go(shell:get_ShellEffectContainer()))
    end)
    return found, held, known
end

local function revive_circle(circle)
    if circle.reviving and os.clock() < circle.reviving then return end
    local shell = circle.shell
    if not shell then return end
    local found = false
    local function kick(go)
        each_effect(go, function(effect)
            found = true
            restart_effect(effect)
        end)
    end
    pcall(function() kick(component_go(shell)) end)
    pcall(function()
        kick(component_go(shell:get_ShellEffectContainer()))
    end)
    if not found then
        release_shell(circle)
        say("circle effect ended, drawing it again")
        return
    end
    circle.shown_at = os.clock()
    circle.reviving = os.clock() + 2
    say("circle animation started again")
end

local PULSE = 0.26
local LOOP_FRAME = 80

local function consider_hum(path, trig)
    local p = tostring(path or ""):lower()
    local score = 0
    if p:find("hum", 1, true) then score = 5 end
    if p:find("aura", 1, true) and p:find("loop", 1, true) then score = math.max(score, 4) end
    if p:find("heal", 1, true) and p:find("loop", 1, true) then score = math.max(score, 3) end
    if p:find("holy", 1, true) and p:find("loop", 1, true) then score = math.max(score, 3) end
    if p:find("anodyne", 1, true) then score = math.max(score, 2) end
    if score > (T.hum_score or 0) and trig and trig._TriggerId then
        T.hum = trig
        T.hum_score = score
        T.hum_path = tostring(path)
    end
end

local function scan_hum()
    if T.hum_paths then return end
    local who = player()
    if not who then return end
    T.hum_paths = true
    local noted = {}
    local function note(path)
        local text = tostring(path or "")
        if text == "" or text == "nil" then return end
        if #noted < 40 then noted[#noted + 1] = text end
    end
    pcall(function()
        local wwise = who:get_GameObject():call("getComponent(System.Type)", sdk.typeof("app.WwiseContainerApp"))
        local list = wwise and wwise._UserDataList
        if not list or not list.get_Count then
            say("no sound list for a hum")
            return
        end
        say("sound files " .. tostring(list:get_Count()))
        for i = 0, list:get_Count() - 1 do
            local file = list[i]
            local path = nil
            pcall(function() path = file:get_Path() end)
            note(path)
            local inner = nil
            pcall(function() inner = file._UserDataList end)
            if inner and inner.get_Count then
                for j = 0, inner:get_Count() - 1 do
                    local node = inner[j]
                    local sub = nil
                    pcall(function() sub = node:get_Path() end)
                    note(sub)
                    local triggers = nil
                    pcall(function() triggers = node._TriggerInfoList end)
                    if triggers and triggers.get_Count and triggers:get_Count() > 0 then
                        consider_hum(sub or path, triggers[0])
                    end
                end
            end
            local triggers = nil
            pcall(function() triggers = file._TriggerInfoList end)
            if triggers and triggers.get_Count and triggers:get_Count() > 0 then
                consider_hum(path, triggers[0])
            end
        end
    end)
    if #noted > 0 then say("sound names " .. table.concat(noted, " | ")) end
    if T.hum then
        say("hum " .. tostring(T.hum_path))
    else
        say("no hum in the sound list")
    end
end
local function play_hum(circle)
    if circle.hummed or not T.hum or not circle.go then return end
    local who = player()
    if not who then return end
    local ok = pcall(function()
        local container = who:get_GameObject():call("getComponent(System.Type)", sdk.typeof("soundlib.SoundContainer"))
        if not container then return end
        local trig = T.hum
        local target = circle.go
        local requestInfo = container:call(
            "createRequestInfo(soundlib.SoundTriggerInfo, via.GameObject, via.GameObject, System.UInt32, System.Boolean, System.Boolean, System.UInt32, via.simplewwise.CallbackType, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>)",
            trig, target, target, trig._OffsetJointHash or 0, false, false, 0, 0, nil, nil, nil, nil)
        if not requestInfo then return end
        requestInfo = requestInfo:add_ref()
        requestInfo["<Container>k__BackingField"] = container
        container:call("trigger(soundlib.SoundManager.RequestInfo)", requestInfo)
        circle.hummed = true
        circle.hum_id = trig._TriggerId
    end)
    if not ok then circle.hummed = true end
end

local function quiet_go(go)
    if not go then return end
    local containers = {}
    pcall(function()
        containers[#containers + 1] = go:call("getComponent(System.Type)", sdk.typeof("app.WwiseContainerApp"))
    end)
    pcall(function()
        containers[#containers + 1] = go:call("getComponent(System.Type)", sdk.typeof("soundlib.SoundContainer"))
    end)
    for _, wwise in ipairs(containers) do
        if wwise then
            pcall(function()
                local items = wwise._TriggerInfoList and wwise._TriggerInfoList._items
                if not items then return end
                for _, entry in pairs(items) do
                    if entry and entry._TriggerId then
                        pcall(function() wwise:stopTriggered(entry._TriggerId, go, 0.25) end)
                    end
                end
            end)
        end
    end
end

local function shape_effect(go, circle)
    if not go then return end
    local effect = nil
    pcall(function()
        effect = go:call("getComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer"))
    end)
    if not effect then return end
    pcall(function() effect:call("set_PlaySpeed(System.Single)", 0) end)
    pcall(function() effect:call("set_Volume(System.Single)", 0) end)
    pcall(function() effect:call("set_Enabled(System.Boolean)", true) end)
    if T.dispersion_sig == nil then
        T.dispersion_sig = false
        for _, sig in ipairs({
            "set_DispersionFrame(System.UInt32)",
            "set_DispersionFrame(System.Int32)",
            "set_DispersionFrame(System.Single)",
        }) do
            local ok = pcall(function() effect:call(sig, 1000000) end)
            if ok then
                T.dispersion_sig = sig
                break
            end
        end
    elseif T.dispersion_sig then
        pcall(function() effect:call(T.dispersion_sig, 1000000) end)
    end
    local breath = 0.5 + 0.5 * math.sin(os.clock() * 2.05)
    local alpha = 0.42 + 0.58 * breath
    pcall(function()
        effect:call("set_Color(via.vec4)", Vector4f.new(0.06, 0.58, 0.16, alpha))
    end)
end

local function walk_effects(xform, circle)
    local child = nil
    pcall(function() child = xform:get_Child() end)
    while child do
        local go = component_go(child)
        shape_effect(go, circle)
        quiet_go(go)
        walk_effects(child, circle)
        local nxt = nil
        pcall(function() nxt = child:get_Next() end)
        child = nxt
    end
end

local function freeze_circle(circle)
    if not shell_up(circle) then return end
    local since = os.clock() - (circle.shown_at or circle.born or 0)
    if since < READY then return end
    local shell = circle.shell
    local go = circle.go
    if not go then return end
    pcall(function()
        local rate = go:call("getComponent(System.Type)", sdk.typeof("app.WorkRate"))
        if not rate then return end
        rate.NextRateValue = 0
        rate.NextApplyRate = 0
        pcall(function() rate:call("set_Rate(System.Single)", 0) end)
    end)
        quiet_go(go)
        shape_effect(go, circle)
        pcall(function()
            local elapsed = shell["<ElapsedTime>k__BackingField"]
            if type(elapsed) == "number" and elapsed > 1.2 then
                shell["<ElapsedTime>k__BackingField"] = 0.7
            end
        end)
        pcall(function()
            local timer = shell["<LiveTimer>k__BackingField"]
            if timer and (timer._ElapsedFrame or 0) > 90 * FRAME_RATE then
                timer._ElapsedFrame = 30
            end
        end)
        pcall(function() shell["<RequestFinishReason>k__BackingField"] = 0 end)
        pcall(function()
            local param = shell:get_ShellParameter()
            local base = param and param.ShellBaseParam
            if base then base.UseLifeTime = false end
        end)
    scan_hum()
    play_hum(circle)
    pcall(function() walk_effects(go:get_Transform(), circle) end)
    pcall(function()
        local breath = 0.5 + 0.5 * math.sin(os.clock() * 2.05)
        local span = 0.94 + 0.10 * breath
        go:get_Transform():set_LocalScale(Vector3f.new(span, 1, span))
    end)
end

function T.ease()
    if T.sweep_dying then T.sweep_dying() end
    local gate = _G.VioletGate
    if not gate or not gate.circles then return end
    for _, circle in ipairs(gate.circles) do
        freeze_circle(circle)
    end
end

local SHELL_PATH = "AppSystem/ch/ch226/userdata/ch226shellparamdata_jobmagic.user"
local SHELL_ID = 17

local function shell_file()
    if T.udata then return T.udata end
    local u = nil
    pcall(function() u = sdk.create_userdata("app.ShellParamData", SHELL_PATH) end)
    if u then T.udata = u end
    return T.udata
end

local function shell_by_req(req)
    local found = nil
    pcall(function()
        local mgr = sdk.get_managed_singleton("app.ShellManager")
        local dict = mgr and mgr["<InstantiatedShellDict>k__BackingField"]
        if dict and req and dict:ContainsKey(req) then
            local wrap = dict[req]
            found = wrap and wrap["<Shell>k__BackingField"]
        end
    end)
    return found
end

local function claim_redraw(circle, shell)
    local go = component_go(shell)
    if not go then return false end
    circle.shell = shell
    circle.go = go
    circle.req = nil
    circle.shown_at = os.clock()
    pcall(function() if go.add_ref then go:add_ref() end end)
    pcall(function() if shell.add_ref then shell:add_ref() end end)
    say("circle drawn again")
    return true
end

local function redraw(circle)
    if circle.redraw_fail and os.clock() >= (circle.redraw_next or 0) then
        circle.redraw_fail = nil
    end
    if shell_up(circle) or circle.dropped or circle.redraw_fail then return end
    if os.clock() - (circle.born or os.clock()) >= KEEP then return end
    local who = player()
    if not who or not circle.x then return end
    local pos = nil
    pcall(function() pos = who:get_GameObject():get_Transform():get_Position() end)
    if not pos then return end
    local dx, dy, dz = pos.x - circle.x, pos.y - circle.y, pos.z - circle.z
    if dx * dx + dy * dy + dz * dz > REDRAW * REDRAW then return end
    if circle.req then
        local shell = shell_by_req(circle.req)
        if shell and claim_redraw(circle, shell) then return end
        if os.clock() < (circle.redraw_next or 0) then return end
        circle.req = nil
        circle.redraw_next = os.clock() + 3
        say("circle could not be drawn again")
        return
    end
    if os.clock() < (circle.redraw_next or 0) then return end
    local u = shell_file()
    local mgr = sdk.get_managed_singleton("app.ShellManager")
    if not u or not mgr then return end
    local param = nil
    pcall(function() param = u.ShellParams._items[SHELL_ID] end)
    if not param then
        circle.redraw_fail = true
        say("circle could not be drawn again")
        return
    end
    local req = nil
    local ok, err = pcall(function()
        local info = sdk.create_instance("app.ShellRequest.ShellCreateInfo"):add_ref()
        info.ShellParamIdHash = param._ShellParamIdHash
        req = mgr:call(
            "requestCreateShell(via.GameObject, via.vec3, via.Quaternion, app.ShellRequest.ShellCreateInfo, app.ShellParamData, app.ShellRequest.EventCreateShellSuccess, app.ShellRequest.EventBeforeShellInstantiate)",
            who:get_GameObject(),
            Vector3f.new(circle.x, circle.y, circle.z),
            who:get_GameObject():get_Transform():get_Rotation(),
            info, u, nil, nil)
    end)
    circle.redraw_next = os.clock() + 1.0
    if ok and req then
        circle.req = req
    elseif not ok then
        circle.redraw_fail = true
        say("circle could not be drawn again: " .. tostring(err))
    end
end

function T.track(circle)
    if not circle or circle.dropped then return end
    if not circle.id then
        circle.id = T.next_id or 1
        T.next_id = circle.id + 1
    end
    if shell_up(circle) then
        local pos = nil
        pcall(function() pos = circle.go:get_Transform():get_Position() end)
        if pos then
            circle.x, circle.y, circle.z = pos.x, pos.y, pos.z
            local uni = capture_uni(pos.x, pos.y, pos.z)
            if uni then circle.uni = uni end
        end
        freeze_circle(circle)
    else
        local pos = local_from(circle)
        if pos then
            circle.x, circle.y, circle.z = pos.x, pos.y, pos.z
        end
        if circle.uni and not circle.said_far then
            circle.said_far = true
            say(string.format("circle kept after its model unloaded (%.0f %.0f %.0f)", circle.x or 0, circle.y or 0, circle.z or 0))
        end
    end
    if circle.uni and not circle.anchored then
        circle.anchored = true
        say(string.format("circle anchored at %.0f %.0f %.0f", circle.x or 0, circle.y or 0, circle.z or 0))
    end
end

local function hide_go(go)
    if not go then return end
    pcall(function() go:call("set_DrawSelf(System.Boolean)", false) end)
    pcall(function() go:call("set_UpdateSelf(System.Boolean)", false) end)
    pcall(function() go:get_Transform():set_LocalScale(Vector3f.new(0, 0, 0)) end)
    pcall(function()
        local effect = go:call("getComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer"))
        if not effect then return end
        effect:call("set_PlaySpeed(System.Single)", 0)
        effect:call("set_Enabled(System.Boolean)", false)
    end)
    pcall(function()
        local rate = go:call("getComponent(System.Type)", sdk.typeof("app.WorkRate"))
        if not rate then return end
        rate.NextRateValue = 0
        rate.NextApplyRate = 0
    end)
end

local function drop_children(xform, depth)
    if not xform or (depth or 0) > 6 then return end
    local child = nil
    pcall(function() child = xform:get_Child() end)
    while child do
        local nxt = nil
        pcall(function() nxt = child:get_Next() end)
        local go = component_go(child)
        hide_go(go)
        drop_children(child, (depth or 0) + 1)
        if go then
            pcall(function()
                if go.get_Valid == nil or go:get_Valid() then go:destroy(go) end
            end)
        end
        child = nxt
    end
end

function T.retire(circle)
    if not circle then return end
    circle.dropped = true
    local go = circle.go
    if not go then return end
    local addr = nil
    pcall(function()
        if go.get_Valid == nil or go:get_Valid() then addr = go:get_address() end
    end)
    if addr then
        T.dying = T.dying or {}
        T.dying[addr] = true
    end
    hide_go(go)
    pcall(function() drop_children(go:get_Transform(), 0) end)
    pcall(function() if circle.shell and circle.shell.release then circle.shell:release() end end)
    pcall(function() if go.release then go:release() end end)
    pcall(function()
        if go.get_Valid == nil or go:get_Valid() then go:destroy(go) end
    end)
    say(T.retire_why or "oldest circle removed")
    T.dying_list = T.dying_list or {}
    T.dying_list[#T.dying_list + 1] = { go = go, addr = addr, at = os.clock() }
    circle.go = nil
    circle.shell = nil
end

function T.sweep_dying()
    local list = T.dying_list
    if not list then return end
    local i = 1
    while i <= #list do
        local item = list[i]
        local go = item.go
        local valid = false
        pcall(function()
            valid = go and (go.get_Valid == nil or go:get_Valid() == true)
        end)
        if not valid then
            table.remove(list, i)
            if item.addr and T.dying then T.dying[item.addr] = nil end
        else
            hide_go(go)
            pcall(function() go:destroy(go) end)
            i = i + 1
        end
    end
end

local HEAL_HASH = 3389397243

local function owned_addresses()
    local set = {}
    local gate = _G.VioletGate
    local circles = gate and gate.circles
    if not circles then return set end
    for _, circle in ipairs(circles) do
        if circle.go and not circle.dropped then
            pcall(function()
                if circle.go.get_Valid == nil or circle.go:get_Valid() then
                    set[circle.go:get_address()] = true
                end
            end)
        end
    end
    return set
end

local function aetherlink_go(go)
    if not go then return false end
    local name = nil
    pcall(function() name = go:call("get_Name") end)
    return type(name) == "string" and name:sub(1, 11) == "Aetherlink_"
end

function T.wipe_tracked()
    T.wiping = true
    T.retire_why = "leftover circle removed"
    pcall(function()
        local pending = {}
        local gate = _G.VioletGate
        if gate and gate.circles then
            for _, circle in ipairs(gate.circles) do
                pending[#pending + 1] = circle
            end
            gate.circles = {}
        end
        if T.kept then
            for _, circle in pairs(T.kept) do
                pending[#pending + 1] = circle
            end
            T.kept = {}
        end
        for _, circle in ipairs(pending) do
            T.retire(circle)
        end
    end)
    T.retire_why = nil
    T.wiping = false
end

function T.sweep_orphans()
    if T.orphans_done then return end
    if not player() then return end
    local now = os.clock()
    if T.orphan_next and now < T.orphan_next then return end
    T.orphan_next = now + 1
    T.orphan_tries = (T.orphan_tries or 0) + 1
    local owned = owned_addresses()
    local removed = 0
    pcall(function()
        local mgr = sdk.get_managed_singleton("app.ShellManager")
        local items = mgr and mgr.ShellList and mgr.ShellList._items
        if not items then return end
        for _, shell in pairs(items) do
            if shell then
                local id = nil
                pcall(function() id = shell["<ShellParamId>k__BackingField"] end)
                local matches = id == HEAL_HASH or id == SHELL_ID or tostring(id) == tostring(HEAL_HASH)
                if matches then
                    local saddr = nil
                    pcall(function() saddr = shell:get_address() end)
                    if not (saddr and T.cleared and T.cleared[saddr]) then
                    local go = nil
                    pcall(function()
                        if shell.get_Valid and shell:get_Valid() == false then return end
                        go = shell:get_GameObject()
                    end)
                    local addr = nil
                    pcall(function()
                        if go and (go.get_Valid == nil or go:get_Valid()) then addr = go:get_address() end
                    end)
                    if go and addr and not owned[addr] and aetherlink_go(go) then
                        T.wiping = true
                        T.retire_why = "leftover circle removed"
                        pcall(T.retire, { go = go, shell = shell })
                        T.retire_why = nil
                        T.wiping = false
                        if saddr then
                            T.cleared = T.cleared or {}
                            T.cleared[saddr] = true
                        end
                        removed = removed + 1
                    end
                    end
                end
            end
        end
    end)
    T.wiping = false
    T.retire_why = nil
    if T.orphan_tries >= 90 then
        T.orphans_done = true
    end
end

if not T.reset_hook then
    T.reset_hook = true
    re.on_script_reset(function()
        local wipe = T.wipe_tracked
        if wipe then pcall(wipe) end
    end)
    re.on_frame(function()
        if T.sweep_dying then pcall(T.sweep_dying) end
        local sweep = T.sweep_orphans
        if sweep then pcall(sweep) end
    end)
end

function T.restore(gate)
    local circles = gate and gate.circles
    if not circles then return end
    T.kept = T.kept or {}
    local present = {}
    for _, circle in ipairs(circles) do
        if circle.id and not circle.dropped then
            present[circle.id] = true
            T.kept[circle.id] = circle
        end
    end
    local now = os.clock()
    for id, circle in pairs(T.kept) do
        local age = now - (circle.born or now)
        if circle.dropped or age >= KEEP then
            T.retire(circle)
            T.kept[id] = nil
        elseif not present[id] then
            circle.go = nil
            circle.shell = nil
            circles[#circles + 1] = circle
            present[id] = true
        end
    end
    local i = 1
    while i <= #circles do
        local circle = circles[i]
        local age = now - (circle.born or now)
        if circle.dropped or age >= KEEP then
            T.retire(circle)
            table.remove(circles, i)
            if circle.id then T.kept[circle.id] = nil end
        else
            i = i + 1
        end
    end
end

function T.bind(gate)
    if not gate or gate.tick == T.outer then return end
    local inner = gate.tick
    function T.outer()
        local current = _G.VioletGate
        if current and current.circles then
            for _, circle in ipairs(current.circles) do
                T.track(circle)
            end
        end
        if inner then inner() end
        if current then T.restore(current) end
    end
    gate.tick = T.outer
end

local function fade_warp(who, dest, rot)
    local uni = dest.uni or capture_uni(dest.x, dest.y + 0.2, dest.z)
    if not uni then error("no world position for the far circle") end
    local manager = sdk.get_managed_singleton("app.TimeSkipManager")
    local clock = sdk.get_managed_singleton("app.TimeManager")
    if not manager then error("TimeSkipManager missing") end
    local hour, minute, day = 12, 0, 1
    pcall(function()
        if clock then
            hour = clock:get_InGameHour()
            minute = clock:get_InGameMinute()
            day = clock:get_InGameDay()
        end
    end)
    manager:call("requestPlayerWarp", hour, minute, day, uni, rot, nil, true, true)
end

local function ground_under(x, y, z)
    local ok, func = pcall(require, "_SharedCore/Functions")
    if not ok or not func or not func.cast_ray then return nil end
    local from = Vector3f.new(x, y + 0.35, z)
    local to = Vector3f.new(x, y - 3.0, z)
    for layer = 0, 15 do
        local cast_ok, hits = pcall(func.cast_ray, from, to, layer, 0)
        if cast_ok and hits then
            for _, hit in ipairs(hits) do
                local p = hit[2]
                if p and p.y and p.y <= y + 0.5 and p.y >= y - 3.0 then
                    return true
                end
            end
        end
    end
    return false
end

function T.catch(who)
    local guard = T.guard
    if not guard then return end
    if os.clock() > guard.until_t then
        T.guard = nil
        return
    end
    local spot = guard.uni and local_from({ uni = guard.uni }) or nil
    local x = spot and spot.x or guard.x
    local y = spot and spot.y or guard.y
    local z = spot and spot.z or guard.z
    local ready = ground_under(x, y, z)
    if ready then
        T.guard = nil
        say("ground loaded under the circle")
        return
    end
    if ready == nil then return end
    place(who, Vector3f.new(x, y + 0.2, z), guard.rot)
    if not guard.said then
        guard.said = true
        say("held on the circle until the ground loaded")
    end
end

local function report_gap()
    local who = player()
    if not who then return end
    local tf = who:get_GameObject():get_Transform()
    local body = tf:get_Position()
    local hip = tf:getJointByName("Hip"):get_Position()
    local dx, dy, dz = hip.x - body.x, hip.y - body.y, hip.z - body.z
    local gap = math.sqrt(dx * dx + dy * dy + dz * dz)
    if gap < 2.5 then
        say(string.format("mesh is with the body (%.1f m)", gap))
    else
        say(string.format("mesh still behind (%.1f m)", gap))
    end
end

local function dump_look_once()
    if T.dumped_look7 then return end
    T.dumped_look7 = true
    pcall(function()
        local td = sdk.find_type_definition("app.ui020701")
        local names = {}
        local guard = 0
        while td and guard < 4 do
            guard = guard + 1
            names[#names + 1] = td:get_full_name()
            local bits = {}
            for _, method in ipairs(td:get_methods() or {}) do
                bits[#bits + 1] = method:get_name()
            end
            say(td:get_name() .. " methods " .. table.concat(bits, ", "))
            if td:get_name() == "ui020701" then
                for _, method in ipairs(td:get_methods() or {}) do
                    local name = method:get_name()
                    local okm, err = pcall(function()
                        local parts = {}
                        local params = method:get_param_types()
                        if params then
                            for i = 1, method:get_num_params() do
                                local param = params[i] or params[i - 1]
                                parts[#parts + 1] = param and param:get_full_name() or "?"
                            end
                        end
                        local ret = method:get_return_type()
                        say(name .. "(" .. table.concat(parts, ", ") .. ") -> " .. (ret and ret:get_full_name() or "void"))
                    end)
                    if not okm then say(name .. " signature failed " .. tostring(err)) end
                end
            end
            td = td:get_parent_type()
        end
        say("ui020701 parents " .. table.concat(names, " <- "))
    end)
end

local function dump_flow_once()
    if T.dumped_flow3 then return end
    T.dumped_flow3 = true
    pcall(function()
        local td = sdk.find_type_definition("app.ui020701.FlowId")
        local bits = {}
        for _, field in ipairs(td:get_fields() or {}) do
            if field:is_static() then
                bits[#bits + 1] = field:get_name() .. "=" .. tostring(field:get_data(nil))
            end
        end
        say("prompt flow " .. table.concat(bits, ", "))
        if json and json.dump_file then
            json.dump_file("violet_prompt_flow.json", bits)
        end
    end)
end
dump_flow_once()
return function(gate)
    if T.sweep_dying then T.sweep_dying() end
    release_game_prompt()
    icon_sprite()
    dump_look_once()
    dump_flow_once()
    scan_hum()
    if gate and gate.circles then
        for _, circle in ipairs(gate.circles) do
            T.track(circle)
        end
        T.bind(gate)
    end
    if gate then T.pin_all(gate) end
    restore_skill_label(gate)
    if T.report_at and os.clock() >= T.report_at then
        T.report_at = nil
        pcall(report_gap)
    end
    if not gate then return end
    local circles = gate.circles
    if not circles or T.job then
        T.prompt_mark = nil
        return
    end
    local who = player()
    if not who then return end
    local tf = who:get_GameObject():get_Transform()
    local pos = tf:get_Position()
    local here = nil
    for n, circle in ipairs(circles) do
        local dx, dy, dz = pos.x - circle.x, pos.y - circle.y, pos.z - circle.z
        if dx * dx + dy * dy + dz * dz <= STAND * STAND then
            here = n
            break
        end
    end
    local standing = here
        and circle_ready(circles[here])
        and not still_kneeling(who)
        and not game_wants_interact()
    T.prompt_mark = standing and circles[here] or nil
    if T.prompt_mark then pcall(draw_icon_prompt, T.prompt_mark) end
    if not standing then
        for _, circle in ipairs(circles) do
            circle.prompted = nil
        end
    end
    if here and not standing and not T.hint_why then
        T.hint_why = true
        say(string.format(
            "prompt hidden ready=%s kneel=%s examine=%s",
            tostring(circle_ready(circles[here])),
            tostring(still_kneeling(who)),
            tostring(game_wants_interact())))
    elseif standing then
        T.hint_why = false
    end
    if #circles < 2 or not here then return end
    local dest = circles[(here % #circles) + 1]
    if not dest or not circle_ready(circles[here]) or not circle_ready(dest) or still_kneeling(who) or game_wants_interact() then
        return
    end
    if os.clock() < (gate.next_ok or 0) then return end
    if not pressed() then return end
    local rot = tf:get_Rotation()
    local dx, dy, dz = dest.x - pos.x, dest.y - pos.y, dest.z - pos.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if USE_FADE and dist >= FAR then
        local ok, err = pcall(fade_warp, who, dest, rot)
        if not ok then
            say("Move failed: " .. tostring(err))
            return
        end
        say(string.format("B travel fade %.0f m", dist))
        gate.next_ok = os.clock() + 4
        return
    end
    T.job = {
        x = dest.x,
        y = dest.y + 0.2,
        z = dest.z,
        rot = Quaternion.new(rot.w, rot.x, rot.y, rot.z),
        frames = HOLD_FRAMES,
        first = true,
    }
    if dist >= 120 then
        T.guard = {
            uni = dest.uni,
            x = dest.x,
            y = dest.y,
            z = dest.z,
            rot = Quaternion.new(rot.w, rot.x, rot.y, rot.z),
            until_t = os.clock() + 8,
        }
    end
    gate.next_ok = os.clock() + 1.5
end

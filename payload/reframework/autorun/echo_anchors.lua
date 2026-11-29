-- Echo Anchors
-- SkillMaker cast plants a mist anchor (max 2). Stand on one and press B to warp to the other.
-- Warp sets the universal position. Ferrystone activateFlow crashes this build.

local hk = require("Hotkeys/Hotkeys")

local MAX = 2
local STAND_R = 5.0
local STAND_Y = 12.0
local COOLDOWN = 1.0
local CHANNEL = 10.0
local REFRESH = 4.5
local COLOR = { 0.75, 0.35, 1.0, 0.9 }
local SCALE = Vector3f.new(1.05, 0.9, 1.05)

local PATH_A = "AppSystem/shell/userdata/humanshellparamdata_job09.user"
local PATH_B = "AppSystem/ch/ch230/userdata/shell/ch230shellparamdata_job09.user"
local SPECS = {
    { path = PATH_A, id = 8 },
    { path = PATH_B, id = 7 },
    { path = PATH_A, id = 7 },
    { path = PATH_B, id = 8 },
}

hk.setup_hotkeys({ ["Echo Anchor Warp"] = "B (Circle)" }, { ["Echo Anchor Warp"] = "B (Circle)" })

local anchors = {}
local next_id = 1
local keep = {}
local ud_cache = {}
local patches = {}
local channel = nil
local cd_until = 0.0
local status, status_t = "", 0.0
local skip_ferry_item = false
local last_t = os.clock()

local function clock() return os.clock() end
local function say(msg, secs)
    status, status_t = msg or "", clock() + (secs or 1.4)
end

local function ok_obj(o)
    local good = false
    pcall(function()
        good = o and sdk.is_managed_object(o) and o.get_Valid and o:get_Valid()
    end)
    return good
end

local function player()
    local p
    pcall(function()
        local m = sdk.get_managed_singleton("app.CharacterManager")
        p = m and (m.get_ManualPlayer and m:get_ManualPlayer() or m:get_field("<ManualPlayer>k__BackingField"))
    end)
    return ok_obj(p) and p or nil
end

local function shell_mgr()
    return sdk.get_managed_singleton("app.ShellManager")
end

local function ferry()
    return sdk.get_managed_singleton("app.FerrystoneFlowController")
end

local function udata(path)
    if ud_cache[path] ~= nil then return ud_cache[path] or nil end
    local u
    pcall(function() u = sdk.create_userdata("app.ShellParamData", path) end)
    ud_cache[path] = u or false
    return ud_cache[path] or nil
end

local function pos_of(chr)
    local p
    pcall(function() p = chr:get_Transform():get_Position() end)
    return p
end

local function write_vt(parent, offset, value)
    local value_type = value.type or (value.get_type_definition and value:get_type_definition())
    for i = 0, value_type:get_valuetype_size() - 1 do
        parent:write_byte(offset + i, value:read_byte(i))
    end
end

local function parse_pos(position, type_def)
    local x, y, z = tostring(position):match("([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)%s*,%s*([%-]?%d+%.?%d*)")
    if not x then return nil end
    local vec = ValueType.new(type_def or sdk.find_type_definition("via.vec3"))
    vec.x, vec.y, vec.z = tonumber(x), tonumber(y), tonumber(z)
    return vec
end

local function universal_string(chr)
    local s
    pcall(function()
        local up = chr:get_Transform():get_UniversalPosition()
        if up and up.ToString then s = up:ToString() end
    end)
    local p = pos_of(chr)
    if (not s or s == "") and p then
        s = string.format("%.6f, %.6f, %.6f", p.x, p.y, p.z)
    end
    return s, p
end

local function patch_base(base)
    if not base then return end
    base.UseLifeTime = false
    if base.LifeTime ~= nil then base.LifeTime = 999999.0 end
    base.UseSetLand = true
    base.UseScale = true
    base.Scale = SCALE
end

local function take_param(spec)
    local key = spec.path .. "#" .. tostring(spec.id)
    local held = patches[key]
    if held then
        held.n = held.n + 1
        patch_base(held.base)
        return held.param, udata(spec.path)
    end
    local u = udata(spec.path)
    local param = u and u.ShellParams and u.ShellParams._items and u.ShellParams._items[spec.id]
    local base = param and param._ShellParameterBase and param._ShellParameterBase.ShellBaseParam
    if not param or not base then return nil, nil end
    patch_base(base)
    patches[key] = { param = param, base = base, n = 1 }
    return param, u
end

local function free_param(spec)
    if not spec then return end
    local key = spec.path .. "#" .. tostring(spec.id)
    local held = patches[key]
    if not held then return end
    held.n = held.n - 1
    if held.n <= 0 then patches[key] = nil end
end

local function kill_shell(shell)
    if shell then keep[shell] = nil end
    if not ok_obj(shell) then return end
    pcall(function()
        local go = shell:get_GameObject()
        go:destroy(go)
    end)
end

local function shell_by_req(req)
    local found
    pcall(function()
        local mgr = shell_mgr()
        local dict = mgr and mgr["<InstantiatedShellDict>k__BackingField"]
        if dict and dict:ContainsKey(req) then
            local w = dict[req]
            found = w and w["<Shell>k__BackingField"]
        end
    end)
    return found
end

local function claimed(shell, except)
    for _, a in ipairs(anchors) do
        if a ~= except and a.shell == shell then return true end
    end
    return false
end

local function choose_spec(anchor)
    if anchor.spec then return anchor.spec end
    local used = {}
    for _, a in ipairs(anchors) do
        if a ~= anchor and a.spec then
            used[a.spec.path .. "#" .. a.spec.id] = true
        end
    end
    for _, s in ipairs(SPECS) do
        if not used[s.path .. "#" .. s.id] then
            anchor.spec = s
            return s
        end
    end
    anchor.spec = SPECS[1]
    return anchor.spec
end

local function keep_alive(shell, hard)
    if not ok_obj(shell) then return end
    pcall(function()
        local param = shell.get_ShellParameter and shell:get_ShellParameter()
        local base = param and param.ShellBaseParam
        if base then
            base.UseLifeTime = false
            if base.LifeTime ~= nil then base.LifeTime = 999999.0 end
            base.UseSetLand = false
            base.UseScale = true
            base.Scale = SCALE
        end
        local timer = shell["<LiveTimer>k__BackingField"]
        if timer then
            timer._FinishFrame = math.huge
            if hard then timer._ElapsedFrame = 0 end
        end
        if hard and shell["<ElapsedTime>k__BackingField"] ~= nil then
            shell["<ElapsedTime>k__BackingField"] = 0.0
        end
        shell["<ColliderStep>k__BackingField"] = 99999
        pcall(function() shell["<RequestFinishReason>k__BackingField"] = 0 end)
        local go = shell:get_GameObject()
        if go then
            if go.set_Draw then go:set_Draw(true) end
            if go.set_Enabled then go:set_Enabled(true) end
            go:get_Transform() -- touch
        end
        keep[shell] = true
    end)
end

local function tint(shell)
    if not ok_obj(shell) then return end
    pcall(function()
        local c = ValueType.new(sdk.find_type_definition("via.Color"))
        c:call(".ctor(via.vec4)", Vector4f.new(COLOR[1], COLOR[2], COLOR[3], COLOR[4]))
        local efx = shell["<EffectManager2>k__BackingField"]
        if not efx or not efx.CreatedEffectDataList then return end
        for _, data in pairs(efx.CreatedEffectDataList._items or {}) do
            if not data or not data.list then break end
            for _, effect in pairs(data.list._items or {}) do
                if effect and not effect.IsFinished then
                    pcall(function() effect:setRootColor(c) end)
                    pcall(function() if effect.restart then effect:restart() end end)
                end
            end
        end
    end)
end

local function pin(shell, a)
    if not ok_obj(shell) or not a then return end
    pcall(function()
        shell:get_GameObject():get_Transform():set_Position(Vector3f.new(a.x, a.y, a.z))
    end)
end

local function adopt(anchor, shell)
    anchor.shell = shell
    anchor.req = nil
    pcall(function() shell:get_GameObject():set_Name("EchoAnchor_" .. tostring(anchor.id)) end)
    pin(shell, anchor)
    keep_alive(shell, true)
    tint(shell)
    anchor.next_fx = clock() + REFRESH
end

local function spawn(anchor)
    local pl = player()
    local mgr = shell_mgr()
    local spec = choose_spec(anchor)
    local param, u = take_param(spec)
    if not pl or not mgr or not param or not u then return end
    local req
    pcall(function()
        local info = sdk.create_instance("app.ShellRequest.ShellCreateInfo"):add_ref()
        info.ShellParamIdHash = param._ShellParamIdHash
        req = mgr:call(
            "requestCreateShell(via.GameObject, via.vec3, via.Quaternion, app.ShellRequest.ShellCreateInfo, app.ShellParamData, app.ShellRequest.EventCreateShellSuccess, app.ShellRequest.EventBeforeShellInstantiate)",
            pl:get_GameObject(),
            Vector3f.new(anchor.x, anchor.y, anchor.z),
            pl:get_Transform():get_Rotation(),
            info, u, nil, nil
        )
    end)
    if not req then
        free_param(spec)
        return
    end
    anchor.req = req
    anchor.req_t = clock()
    anchor.holding = true
    local shell = shell_by_req(req)
    if ok_obj(shell) and not claimed(shell, anchor) then
        adopt(anchor, shell)
        say(string.format("Anchor %d planted (%d/%d)", anchor.id, #anchors, MAX), 1.2)
    end
end

local function drop(anchor)
    if not anchor then return end
    if ok_obj(anchor.shell) then kill_shell(anchor.shell) end
    if anchor.holding and anchor.spec then free_param(anchor.spec) end
    anchor.shell, anchor.req, anchor.holding, anchor.spec = nil, nil, nil, nil
end

local function tick_anchor(anchor, i)
    local t = clock()
    if anchor.req and not ok_obj(anchor.shell) then
        local shell = shell_by_req(anchor.req)
        if ok_obj(shell) and not claimed(shell, anchor) then
            adopt(anchor, shell)
        elseif t - (anchor.req_t or t) > 2.5 then
            anchor.req = nil
        else
            return
        end
    end

    if anchor.shell and (not ok_obj(anchor.shell) or (anchor.shell.get_IsFinished and anchor.shell:get_IsFinished())) then
        kill_shell(anchor.shell)
        anchor.shell = nil
    end

    if ok_obj(anchor.shell) then
        pin(anchor.shell, anchor)
        if not anchor.next_fx or t >= anchor.next_fx then
            keep_alive(anchor.shell, true)
            tint(anchor.shell)
            anchor.next_fx = t + REFRESH + (i - 1) * 0.35
        else
            keep_alive(anchor.shell, false)
        end
        return
    end

    if anchor.next_spawn and t < anchor.next_spawn then return end
    anchor.next_spawn = t + 0.35
    spawn(anchor)
end

local function under(chr)
    local p = pos_of(chr)
    if not p then return nil end
    local best, best_d
    for i, a in ipairs(anchors) do
        local dx, dz = p.x - a.x, p.z - a.z
        local d2 = dx * dx + dz * dz
        local dy = math.abs((p.y or 0) - (a.y or 0))
        if d2 <= STAND_R * STAND_R and dy <= STAND_Y then
            if not best_d or d2 < best_d then best, best_d = i, d2 end
        end
    end
    return best
end

local function warp_to(anchor)
    local pl = player()
    local f = ferry()
    if not pl or not f or not anchor or not anchor.pos then return false end
    local ok = false
    pcall(function()
        local pl_go = pl:get_GameObject()
        local transform = pl_go and pl_go:get_Transform()
        local tp = parse_pos(anchor.pos, sdk.find_type_definition("via.vec3"))
        if not transform or not tp then error("bad anchor position") end
        local setter = transform:get_type_definition():get_method("set_UniversalPosition(via.vec3)")
        if not setter then error("set_UniversalPosition missing") end
        setter:call(transform, tp)
        ok = true
    end)
    return ok
end

local function do_warp(from_i)
    local t = clock()
    if t < cd_until then
        say("Cooldown", 0.7)
        return false
    end
    if #anchors < 2 then
        say("Need two anchors", 1.2)
        return false
    end
    local to_i = (from_i % #anchors) + 1
    local dest = anchors[to_i]
    if not dest then return false end
    if not warp_to(dest) then
        say("Warp failed", 1.5)
        return false
    end
    cd_until = t + COOLDOWN
    channel = nil
    say(string.format("Warped %d -> %d", anchors[from_i].id, dest.id), 1.3)
    log.info(string.format("[EchoAnchors] warp %d -> %d", anchors[from_i].id, dest.id))
    return true
end

_G.EchoAnchors_Plant = function(owner)
    if not owner then return false end
    local pos_str, p = universal_string(owner)
    if not p or not pos_str then
        say("No position", 1.2)
        return false
    end

    for _, a in ipairs(anchors) do
        local dx, dz = p.x - a.x, p.z - a.z
        if dx * dx + dz * dz <= 6.25 then
            a.x, a.y, a.z = p.x, p.y, p.z
            a.pos = pos_str
            if ok_obj(a.shell) then
                pin(a.shell, a)
                keep_alive(a.shell, true)
                tint(a.shell)
            else
                a.next_spawn = nil
            end
            say(string.format("Anchors %d/%d", #anchors, MAX), 1.1)
            return true
        end
    end

    while #anchors >= MAX do
        drop(table.remove(anchors, 1))
    end

    local a = {
        id = next_id,
        x = p.x, y = p.y, z = p.z,
        pos = pos_str,
    }
    next_id = next_id + 1
    table.insert(anchors, a)
    spawn(a)
    say(string.format("Anchors %d/%d", #anchors, MAX), 1.3)
    log.info(string.format("[EchoAnchors] plant #%d (%d total)", a.id, #anchors))
    return true
end

pcall(function()
    sdk.hook(sdk.find_type_definition("app.ItemManager"):get_method("deleteItem"), function(args)
        if skip_ferry_item then
            skip_ferry_item = false
            if sdk.to_int64(args[3]) == 80 then
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end
    end, nil)
end)

pcall(function()
    local m = sdk.find_type_definition("app.Shell"):get_method("checkFinish")
    if not m then return end
    sdk.hook(m,
        function(args)
            local shell = sdk.to_managed_object(args[2])
            if shell and keep[shell] then
                keep_alive(shell, false)
                thread.get_hook_storage().echo_keep = true
            else
                thread.get_hook_storage().echo_keep = nil
            end
        end,
        function(retval)
            if thread.get_hook_storage().echo_keep then return sdk.to_ptr(false) end
            return retval
        end
    )
end)

re.on_frame(function()
    local t = clock()
    local dt = math.min(0.1, math.max(0, t - last_t))
    last_t = t

    for i, a in ipairs(anchors) do
        tick_anchor(a, i)
    end

    local pl = player()
    if pl and #anchors >= 2 then
        local i = under(pl)
        if not i then
            channel = nil
        else
            if not channel or channel.i ~= i then
                channel = { i = i, t = 0 }
            end
            channel.t = channel.t + dt
            if channel.t >= CHANNEL then
                do_warp(i)
            else
                say(string.format("Channel %.1f/%.0fs  (or B)", channel.t, CHANNEL), 0.2)
            end
        end
    end

    local pressed = false
    pcall(function()
        pressed = hk.check_hotkey("Echo Anchor Warp", 1) or hk.check_hotkey("Echo Anchor Warp", nil, true)
    end)
    if pressed and pl then
        local i = under(pl)
        if i then do_warp(i) else say("Stand on an anchor", 1.1) end
    end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Echo Anchors") then return end
    imgui.text(string.format("Anchors: %d / %d", #anchors, MAX))
    for _, a in ipairs(anchors) do
        imgui.text(string.format("  #%d  (%.1f, %.1f, %.1f)  %s",
            a.id, a.x, a.y, a.z, ok_obj(a.shell) and "FX" or "no FX"))
    end
    if status ~= "" and clock() < status_t then
        imgui.text_colored(status, 0xFF66FFCC)
    end
    if imgui.button("Warp##Echo") then
        local pl = player()
        local i = pl and under(pl)
        if i then do_warp(i) end
    end
    imgui.same_line()
    if imgui.button("Clear##Echo") then
        for _, a in ipairs(anchors) do drop(a) end
        anchors = {}
        channel = nil
        say("Cleared", 1.0)
    end
    hk.hotkey_setter("Echo Anchor Warp")
    imgui.tree_pop()
end)

log.info("[EchoAnchors] loaded")

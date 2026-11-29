-- Uses Callbacks
-- The kneel is Job04_PlantPowder. That same action places a powder charge.
-- Block the charge's shell for a few seconds. The healing circle is a different shell and is left alone.

local WINDOW = 6.0
local HEAL_FILE = "AppSystem/ch/ch226/userdata/ch226shellparamdata_jobmagic.user"
local HEAL_ID = 17

local gate = _G.SowKneel
if not gate then
    gate = { until_clock = 0, hooked = false, sweep = false, owner = nil, heal = false, seen = {} }
    _G.SowKneel = gate
end

local function address(obj)
    local a = nil
    pcall(function() a = obj:get_address() end)
    return a
end

local function heal_hash()
    if gate.heal ~= false then return gate.heal end
    local hash = nil
    pcall(function()
        local data = sdk.create_userdata("app.ShellParamData", HEAL_FILE)
        hash = data.ShellParams._items[HEAL_ID]._ShellParamIdHash
    end)
    gate.heal = hash
    return hash
end

local function shell_items()
    local items = nil
    pcall(function()
        items = sdk.get_managed_singleton("app.ShellManager").ShellList._items
    end)
    return items
end

local function remember_existing()
    gate.seen = {}
    local items = shell_items()
    if not items then return end
    for _, shell in pairs(items) do
        local a = shell and address(shell)
        if a then gate.seen[a] = true end
    end
end

local function near_owner(shell)
    local ok, dist = pcall(function()
        local sp = shell:get_GameObject():get_Transform():get_Position()
        local op = Owner:get_GameObject():get_Transform():get_Position()
        return (sp - op):length()
    end)
    return ok and type(dist) == "number" and dist < 8
end

local function drop_powder()
    local items = shell_items()
    if not items then return end
    local heal = heal_hash()
    for _, shell in pairs(items) do
        if shell then
            local a = address(shell)
            local id = nil
            pcall(function() id = shell["<ShellParamId>k__BackingField"] end)
            local keep = (a and gate.seen[a]) or (heal ~= nil and id == heal)
            if not keep and near_owner(shell) then
                pcall(function()
                    local go = shell:get_GameObject()
                    go:destroy(go)
                end)
                if a then gate.seen[a] = true end
            end
        end
    end
end

local function powder_path(udata)
    local path = ""
    pcall(function() path = tostring(udata:get_Path() or "") end)
    path = path:lower()
    if path:find("jobmagic", 1, true) then return false end
    return path:find("job04", 1, true) ~= nil or path:find("powder", 1, true) ~= nil
end

if not gate.hooked then
    gate.hooked = true
    pcall(function()
        local td = sdk.find_type_definition("app.ShellManager")
        for _, method in ipairs(td:get_methods()) do
            if method:get_name() == "requestCreateShell" then
                sdk.hook(method, function(args)
                    local now = _G.SowKneel
                    if not now or os.clock() > now.until_clock then return end
                    local owner = sdk.to_managed_object(args[3])
                    if now.owner and owner and address(owner) ~= now.owner then return end
                    local udata = sdk.to_managed_object(args[7])
                    if udata and powder_path(udata) then
                        return sdk.PreHookResult.SKIP_ORIGINAL
                    end
                end, nil)
            end
        end
    end)
end

if not gate.sweep then
    gate.sweep = true
    re.on_frame(function()
        local now = _G.SowKneel
        if not now or os.clock() > now.until_clock then return end
        pcall(drop_powder)
    end)
end

if not Node._sow_armed then
    Node._sow_armed = true
    pcall(function() gate.owner = Owner:get_GameObject():get_address() end)
    remember_existing()
    heal_hash()
end
gate.until_clock = os.clock() + WINDOW

local function is_motion(action)
    local ok, yes = pcall(function()
        local td = action:get_type_definition()
        return td:is_a("app.JobActionMotion")
            or td:is_a("via.motion.Fsm2ActionPlayMotion")
            or td:is_a("app.UseHumanAction")
    end)
    return ok and yes == true
end

pcall(function()
    local fsm = Owner:get_ActionManager().Fsm
    local node = sm32.tree_node(sm32.fsm_tree(fsm, 0), "Job04_PlantPowder")
    if not node then return end
    local list = node:get_actions()
    if not list or not list[1] then list = node:get_unloaded_actions() end
    if not list then return end
    local motion_i = 1
    for i, action in ipairs(list) do
        if is_motion(action) then motion_i = i break end
    end
    for i, action in ipairs(list) do
        if i ~= motion_i then
            pcall(function() action:set_Enabled(false) end)
        end
    end
end)

drop_powder()

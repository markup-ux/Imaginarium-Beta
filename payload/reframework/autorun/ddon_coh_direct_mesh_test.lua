-- REFramework owns these callbacks. A refreshed implementation replaces both
-- handlers together, so reloads do not add frame callbacks or duplicate panels.
local module_path = "coh-direct-fx/mesh_test_live.lua"
local poll_interval = 1
local read_limit = 128 * 1024
local active, active_source, attempted, problem
local next_poll = 0

local function report_problem(message)
    if problem ~= message then
        problem = message
        log.error("[CoH Direct FX] Mesh test reload: " .. message)
    end
end

local function refresh()
    local file, reason = io.open(module_path, "rb")
    if not file then
        report_problem(reason or "Mesh test file is unavailable.")
        return
    end
    local source = file:read(read_limit + 1)
    file:close()
    if not source or #source > read_limit then
        report_problem("Mesh test file is empty or exceeds the size limit.")
        return
    end
    if source == active_source then
        attempted, problem = source, nil
        return
    end
    if source == attempted then return end
    attempted = source

    local chunk, compile_error = load(source, "@" .. module_path, "t")
    if not chunk then
        report_problem(compile_error)
        return
    end
    local ok, candidate = pcall(chunk)
    if not ok then
        report_problem(tostring(candidate))
        return
    end
    if type(candidate) ~= "table" or type(candidate.on_frame) ~= "function"
        or type(candidate.on_draw_ui) ~= "function" then
        report_problem("Mesh test file must return frame and UI handlers.")
        return
    end
    active, active_source, problem = candidate, source, nil
    log.info("[CoH Direct FX] Live mesh test loaded.")
end

re.on_frame(function()
    local now = os.clock()
    if now >= next_poll then
        next_poll = now + poll_interval
        refresh()
    end
    if active then active.on_frame() end
end)

re.on_draw_ui(function()
    if active then active.on_draw_ui() end
    if problem and imgui.tree_node("CoH Direct FX - reload status") then
        imgui.text(problem)
        imgui.tree_pop()
    end
end)

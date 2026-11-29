-- In-game test handlers register against exact Homecoming power IDs.
local M = {}
local handlers = {}
local revision = 0

function M.register(id, activate)
    assert(type(id) == "string" and type(activate) == "function")
    handlers[id:lower()] = activate
    revision = revision + 1
end

function M.available(id)
    return handlers[id:lower()] ~= nil
end

function M.revision()
    return revision
end

function M.activate(id)
    local handler = handlers[id:lower()]
    if not handler then return false, "This power has no DD2 test implementation." end
    return handler()
end

return M

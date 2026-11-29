local M = {ready = false}
local pending = {}

function M.start(origin, character)
    if not M.ready then return false end
    return M.start_group({{kind = "ice_root", origin = origin, character = character}})
end

function M.start_group(meshes)
    if not M.ready or #meshes == 0 then return false end
    pending[#pending + 1] = {meshes = meshes}
    return true
end

function M.start_particles(effect, subject, duration, forward)
    if not M.ready then return false end
    pending[#pending + 1] = {effect = effect, subject = subject, duration = duration, forward = forward}
    return true
end

function M.stop_channel(channel)
    pending[#pending + 1] = {stop_channel = channel}
end

function M.stop()
    pending = {{stop = true}}
end

function M.take()
    local request = pending
    pending = {}
    return request
end

return M

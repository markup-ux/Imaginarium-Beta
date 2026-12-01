local clock = {}
local definition = sdk.find_type_definition("app.TimeManager")
local update = definition and definition:get_method("update()")
local set_time = definition and definition:get_method("setTimeLook(System.Int32, System.Int32, System.Int32, System.Boolean)")
local pending, reading, result, status
local presets = {{"Morning", 6}, {"Noon", 12}, {"Dusk", 18}, {"Midnight", 0}}

local next_read = 0
local function tick(manager)
    local now = os.clock()
    if not pending and now < next_read then return end
    next_read = now + .25
    local characters = sdk.get_managed_singleton("app.CharacterManager")
    local player = characters and characters:get_ManualPlayer()
    local day = player and player:get_Valid() and manager:get_InGameDay()
    if not day or day <= 0 then
        pending, reading, result = nil, nil, nil
        return
    end
    local hour = manager:get_InGameHourLook()
    local skipper = sdk.get_managed_singleton("app.TimeSkipManager")
    reading = {can_set = not manager:get_IsTimeLock() and not (skipper and skipper:get_IsExecute())}
    if pending then
        local target = pending
        pending, result = nil, nil
        if not reading.can_set then
            status = "The game clock is locked."
            return
        end
        local minute = 0
        if target == "world" then target, minute = manager:get_InGameHour(), manager:get_InGameMinute() end
        -- A negative day keeps the photo clock free of an explicit day override.
        set_time:call(manager, target, minute, -1, false)
        result = {hour = target, day = day, expires = now + 3}
    elseif result then
        if day == result.day and math.floor(hour) == result.hour then
            status = nil
            log.info(("[Holiday Photo Lighting] Lighting hour set to %02d on game day %d."):format(result.hour, day))
            result = nil
        elseif now >= result.expires then
            status = "The game did not apply the requested lighting time."
            log.warn(("[Holiday Photo Lighting] Lighting hour %02d read back as %.2f on game day %d.")
                :format(result.hour, hour, day))
            result = nil
        end
    end
end

if set_time and update then
    sdk.hook(update, function(args)
        local ok, reason = pcall(tick, sdk.to_managed_object(args[2]))
        if not ok then
            pending, reading, result = nil, nil, nil
            if status ~= "Time of day is unavailable." then
                log.error("[Holiday Photo Lighting] Clock: " .. tostring(reason))
            end
            status = "Time of day is unavailable."
        end
    end)
end

function clock.draw()
    imgui.text("Time of day (showcase lighting)")
    local ready = set_time and update and reading and reading.can_set
    imgui.begin_disabled(not ready)
    for i, preset in ipairs(presets) do
        if i > 1 then imgui.same_line() end
        if imgui.button(preset[1] .. "##HolidayTime") and ready then
            pending, status = preset[2], nil
        end
    end
    if imgui.button("Match game clock") and ready then pending, status = "world", nil end
    imgui.end_disabled()
    if status then imgui.text(status) end
end

return clock

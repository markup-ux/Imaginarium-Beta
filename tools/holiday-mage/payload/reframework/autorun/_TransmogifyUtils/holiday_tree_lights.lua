local trees = {}
local native = require("_TransmogifyUtils/holiday_tree_native")
local settings_file = "holiday_photo_tree_lights.json"
local settings = json.load_file(settings_file) or {}
local placement = json.load_file("holiday_photo_tree_anchors.json") or {}
local enabled = settings.stage == true
local nearby = "Tree lights will appear near the Sacred Arbor arch"
local status = enabled and nearby or "Tree lights cleared"
local run, active_scene, active_offset, active_mode
local next_check = 0
local appearance_dirty = false
local pending_emissiveness
local max_emissiveness = 600
local rear_patterns = {"Steady", "Soft twinkle", "Chase", "Slow fade", "Alternating"}

local function setting_value(key, default, low, high)
    local value = settings[key]
    if type(value) ~= "number" or value ~= value then return default end
    return math.max(low, math.min(high, value))
end

settings.transparency = setting_value("transparency", 0, 0, 100)
settings.brightness = setting_value("brightness", 100, 0, 100)
settings.hue_shift = setting_value("hue_shift", 0, -180, 180)
settings.spill = setting_value("spill", 35, 0, 100)
settings.bulb_size = setting_value("bulb_size", 100, 50, 200)
settings.emissiveness = 25 * math.floor(setting_value("emissiveness", 100, 0, max_emissiveness) / 25 + .5)
settings.rear_pattern = math.floor(setting_value("rear_pattern", 2, 1, #rear_patterns))

local function apply_appearance()
    native.set_appearance(settings.transparency, settings.brightness, settings.hue_shift, settings.spill, settings.bulb_size)
end

apply_appearance()
native.set_rear_pattern(settings.rear_pattern)
if settings.emissiveness ~= 100 then native.set_emissiveness(settings.emissiveness) end

local function apply_emissiveness()
    if not pending_emissiveness then return end
    settings.emissiveness = 25 * math.floor(pending_emissiveness / 25 + .5)
    pending_emissiveness = nil
    native.set_emissiveness(settings.emissiveness)
    appearance_dirty = true
end

local function save_settings()
    json.dump_file(settings_file, settings)
    appearance_dirty = false
end

local function release()
    native.clear(run)
    run, active_scene, active_offset, active_mode = nil, nil, nil, nil
end

local function vec(value) return Vector3f.new(value.x, value.y, value.z) end

local function near_tree_lights(location, mode, range)
    local function in_range(site)
        local dx, dy, dz = location.x - site[1], location.y - site[2], location.z - site[3]
        return dx*dx + dy*dy + dz*dz <= range*range
    end
    if in_range(placement.site) then return true end
    for _, site in ipairs(mode.sites or {}) do
        if in_range(site) then return true end
    end
    return false
end

function trees.update(scene, transform)
    local now = os.clock()
    next_check = now + .5
    if not scene or not transform then
        release()
        return
    end
    if not placement.site then
        status = "Tree light placement data is missing"
        return
    end
    local location = vec(transform:get_UniversalPosition())
    local mode = native.mode(now)
    if not mode then
        release()
        status = "3D tree light layout is unavailable"
        return
    end
    -- Let the renderer cull the 3D bulbs with the scene. The broad staging window
    -- prevents a close gameplay cutoff while the tree geometry is still in view.
    local range = mode.sites and (run and 240 or 220) or (run and 32 or 28)
    if not near_tree_lights(location, mode, range) then
        release()
        status = nearby
        return
    end
    local offset = location - vec(transform:get_Position())
    if not run or active_scene ~= scene or active_mode ~= mode then
        release()
        run, active_scene, active_offset, active_mode = native.start(mode), scene, offset, mode
    elseif (offset - active_offset):length() > .05 then
        native.rebase(run, scene)
        active_offset = offset
    end
    native.update(run, scene, now, location)
    status = run.ready and ("%d native 3D bulbs"):format(mode.count) or "Loading 3D tree lights"
end

function trees.is_active() return enabled and (run ~= nil or os.clock() >= next_check) end
function trees.clear()
    release()
    apply_emissiveness()
    if appearance_dirty then save_settings() end
end

function trees.abort()
    release()
    enabled = false
    status = "3D tree lights unavailable"
end

local function set_enabled(value)
    enabled = value
    settings.stage = value
    save_settings()
    next_check = 0
    if value then
        status = nearby
    else
        release()
        status = "Tree lights cleared"
    end
end

function trees.draw()
    imgui.text(status)
    if imgui.button("Stage tree lights") then set_enabled(true) end
    imgui.same_line()
    if imgui.button("Clear tree lights") then set_enabled(false) end
    local changed, transparency = imgui.slider_float("Tree bulb transparency", settings.transparency, 0, 100, "%.0f%%")
    local active = imgui.is_item_active()
    local brightness_changed, brightness = imgui.slider_float("Tree light brightness", settings.brightness, 0, 100, "%.0f%%")
    active = imgui.is_item_active() or active
    local hue_changed, hue = imgui.slider_float("Tree light hue shift", settings.hue_shift, -180, 180, "%+.0f°")
    active = imgui.is_item_active() or active
    local spill_changed, spill = imgui.slider_float("Bark light spill", settings.spill, 0, 100, "%.0f%%")
    active = imgui.is_item_active() or active
    local size_changed, size = imgui.slider_float("Tree bulb size", settings.bulb_size, 50, 200, "%.0f%%")
    active = imgui.is_item_active() or active
    local emission_changed, emissiveness = imgui.slider_float("Tree bulb emissiveness",
        pending_emissiveness or settings.emissiveness, 0, max_emissiveness, "%.0f%%")
    local adjusting_emissiveness = imgui.is_item_active()
    if emission_changed then pending_emissiveness = emissiveness end
    if not adjusting_emissiveness then apply_emissiveness() end
    if changed or brightness_changed or hue_changed or spill_changed or size_changed then
        settings.transparency, settings.brightness, settings.hue_shift = transparency, brightness, hue
        settings.spill = spill
        settings.bulb_size = size
        apply_appearance()
        appearance_dirty = true
    end
    local pattern_changed, pattern = imgui.combo("Rear tree light pattern", settings.rear_pattern, rear_patterns)
    if pattern_changed then
        settings.rear_pattern = pattern
        native.set_rear_pattern(pattern)
        appearance_dirty = true
    end
    if appearance_dirty and not active and not adjusting_emissiveness then save_settings() end
end

return trees

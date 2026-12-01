local npc = {}
local aim = require("DragonCore.game.aim")
local settings_file = "holiday_showcase_npc.json"
local selection = json.load_file(settings_file)
local selected_character, parked, status, next_scan, next_move, warp_option
local ground_probes = {{.35, 0}, {-.35, 0}, {0, .35}, {0, -.35}}
local parking_distances = {8, 11, 14, 17}
local parking_angles = {0, -.65, .65, -1, 1}

local function warp(character, position, rotation)
    if warp_option == nil then
        local option = sdk.find_type_definition("app.CharacterWarpOption")
        local reset = option and option:get_field("ResetPosRotContext")
        warp_option = reset and reset:get_data(nil)
    end
    assert(warp_option ~= nil, "Character warp option unavailable")
    character:call("warp(via.vec3, via.Quaternion, app.CharacterWarpOption)", position, rotation, warp_option)
end

local function ground_at(point)
    local ground = aim.terrain_hit(point + Vector3f.new(0, 1.5, 0), point - Vector3f.new(0, 1.5, 0))
    if not ground then return end
    for _, offset in ipairs(ground_probes) do
        local foot = ground + Vector3f.new(offset[1], 0, offset[2])
        if not aim.terrain_hit(foot + Vector3f.new(0, .25, 0), foot - Vector3f.new(0, .25, 0)) then return end
    end
    if not aim.terrain_hit(ground + Vector3f.new(0, .1, 0), ground + Vector3f.new(0, 2, 0)) then
        return ground + Vector3f.new(0, .04, 0)
    end
end

local function parking_spot(player_position, camera, back_x, back_z)
    local eye = camera[3]
    for _, distance in ipairs(parking_distances) do
        for _, angle in ipairs(parking_angles) do
            local x = eye.x + distance * (back_x * math.cos(angle) - back_z * math.sin(angle))
            local z = eye.z + distance * (back_z * math.cos(angle) + back_x * math.sin(angle))
            local separation = (x - player_position.x)^2 + (z - player_position.z)^2
            if separation >= 7^2 and separation <= 24^2 then
                local ground = ground_at(Vector3f.new(x, player_position.y, z))
                if ground then return ground end
            end
        end
    end
end

local function nearby(scene, player)
    local characters = scene:call("findComponents(System.Type)", sdk.typeof("app.Character"))
    local items = {}
    if not characters then return items end
    -- findComponents returns a managed array. REFramework doesn't always expose its array wrapper.
    local elements = characters.get_elements and characters:get_elements()
    local count = elements and #elements or (characters:call("get_Length") or 0)
    local origin = player:get_Transform():get_Position()
    for index = 1, count do
        local character
        if elements then
            character = elements[index]
        else
            character = characters:call("GetValue(System.Int32)", index - 1)
        end
        if character and character ~= player and character:get_Valid() then
            local transform = character:get_Transform()
            local object = character:get_GameObject()
            if transform and object then
                local position = transform:get_Position()
                local distance = (position - origin):length()
                if distance <= 25 then
                    items[#items + 1] = {character = character, position = position, distance = distance,
                        id = tostring(character:get_CharaID()), name = object:get_Name()}
                end
            end
        end
    end
    return items
end

local function pick(player, scene)
    local display = imgui.get_display_size()
    if not display or display.x < 1 or display.y < 1 then return end
    local center_x, center_y = display.x * .5, display.y * .5
    local best_score, best = (math.min(display.x, display.y) * .12)^2
    for _, item in ipairs(nearby(scene, player)) do
        local p = item.position
        local chest = draw.world_to_screen(Vector3f.new(p.x, p.y + 1.2, p.z))
        if chest then
            local score = (chest.x - center_x)^2 + (chest.y - center_y)^2 + item.distance
            if score < best_score then best_score, best = score, item end
        end
    end
    return best
end

function npc.stop()
    selected_character, next_scan = nil, nil
    next_move = nil
    if not parked then return true end
    local ok, reason = pcall(function()
        if parked.character:get_Valid() then warp(parked.character, parked.position, parked.rotation) end
    end)
    if not ok then
        status = "Could not restore the character yet."
        return false, reason
    end
    parked = nil
    status = "Character returned to their original spot."
    return true
end

local function resolve(orbit, now)
    if not orbit or type(selection) ~= "table" or not selection.id then return end
    if selected_character and not selected_character:get_Valid() then
        npc.stop()
    end
    if selected_character then return end
    if next_scan and now < next_scan then return end
    next_scan = now + 1
    for _, item in ipairs(nearby(orbit.scene, orbit.player)) do
        if item.id == selection.id and item.name == selection.name then
            selected_character = item.character
            return
        end
    end
end

function npc.update(orbit)
    if not orbit then
        if parked then
            local ok, reason = npc.stop()
            if not ok then error(reason, 0) end
        end
        return
    end
    local now = os.clock()
    resolve(orbit, now)
    if not selected_character or (next_move and now < next_move) then return end
    local transform = selected_character:get_Transform()
    if not transform then return end
    local matrix = orbit.camera:get_WorldMatrix()
    local eye, back = matrix[3], matrix[2]
    local length = math.sqrt(back.x^2 + back.z^2)
    if length < .01 then return end
    local back_x, back_z = back.x / length, back.z / length
    local original = transform:get_Position()
    if parked then
        local depth = (original.x - eye.x) * back_x + (original.z - eye.z) * back_z
        if depth >= 0 then return end
        local screen = draw.world_to_screen(original + Vector3f.new(0, 1, 0))
        local display = imgui.get_display_size()
        if not screen or not display or screen.x < -24 or screen.x > display.x + 24 or
            screen.y < -24 or screen.y > display.y + 24 then return end
    end
    next_move = now + 1
    local destination = parking_spot(orbit.player:get_Transform():get_Position(), matrix, back_x, back_z)
    if not destination then
        status = "No nearby ground out of the shot. Try changing the camera angle."
        return
    end
    local rotation = transform:get_Rotation()
    local record = parked or {character = selected_character, position = original, rotation = rotation}
    local ok, reason = pcall(warp, selected_character, destination, rotation)
    if not ok then
        status = "Could not move the showcase character."
        error(reason, 0)
    end
    parked = record
    status = "Character moved out of the showcase shot."
end

function npc.draw(player, scene)
    if imgui.button("Move centered character out of shot") then
        local ok, item = pcall(function()
            if player and scene then return pick(player, scene) end
        end)
        if ok and item then
            if npc.stop() then
                selection = {id = item.id, name = item.name}
                selected_character = item.character
                json.dump_file(settings_file, selection)
                status = "Character selected for the showcase."
                log.info(("[Holiday Photo Lighting] Selected showcase character %s (%s)."):format(item.name, item.id))
            end
        else
            status = "Center the character in the game view, then try again."
            if not ok then log.warn("[Holiday Photo Lighting] Character selection: " .. tostring(item)) end
        end
    end
    if type(selection) == "table" and selection.id then
        imgui.same_line()
        if imgui.button("Clear showcase character") and npc.stop() then
            selection = nil
            json.dump_file(settings_file, {})
            status = "Showcase character selection cleared."
        end
    end
    if status then imgui.text(status) end
end

return npc

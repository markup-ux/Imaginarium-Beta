local motion_id = 1
local probes = {
    {label = "Rex Elementa motion", bank = 21441, last = 253,
        resource = "animation\\ddon_reborn\\rex_elementa_probe.motlist"},
}

local fire_cues = {
    {phase = "charge", file = "vfx/effects/ddon_reborn/rex_fire_charge.efx", frame = 16, follow = true, lifetime = 2.350000, scale = 0.15},
    {phase = "release", file = "vfx/effects/ddon_reborn/rex_fire_release.efx", frame = 157, follow = false, lifetime = 0.900000, scale = 0.8},
}
-- This optional diagnostic uses original DDON sprite frames in native DD2
-- emitter templates to verify resource playback and phase timing.
local runtime, actor_fx
local HAND = "R_Arm_Hand"
local midpoint_fx, midpoint_math, midpoint_charge
local midpoint_hooked = false

local function hide_cast_weapons(test, player)
    test.hidden_weapons = {}
    local weapons = {player:get_RightWeapon(), player:get_LeftWeapon()}
    for hand = 1, 2 do
        local weapon = weapons[hand]
        if weapon and weapon:get_Valid() and weapon:get_IsDrawed() then
            local object = weapon:get_GameObject()
            if object and object:get_DrawSelf() then
                test.hidden_weapons[#test.hidden_weapons + 1] = {weapon = weapon, object = object}
                object:set_DrawSelf(false)
            end
        end
    end
end

local function restore_cast_weapons(test)
    for _, hidden in ipairs(test.hidden_weapons) do
        local ok, err = pcall(function()
            if hidden.weapon:get_Valid() and hidden.weapon:get_GameObject() == hidden.object then
                hidden.object:set_DrawSelf(true)
            end
        end)
        if not ok then
            log.error("[DDON Reborn probe] Could not restore weapon visibility: " .. tostring(err))
        end
    end
end

local function palm(transform, side)
    local wrist = transform:getJointByName(side .. "_Arm_Hand")
    if not wrist then return nil end
    local position = wrist:get_Position()
    local middle = transform:getJointByName(side .. "_Hand_MiddleF_1")
    return middle and position + (middle:get_Position() - position) * .58 or position
end

local function hand_midpoint(actor, offset)
    local transform = actor.game_object:get_Transform()
    local right, left = palm(transform, "R"), palm(transform, "L")
    local position = right and left and (right + left) * .5 or right or left
    assert(position, "The Arisen's hand joints are unavailable.")
    local rotation = transform:get_Rotation()
    if offset then position = position + midpoint_math.rotate(offset, rotation) end
    return position, rotation
end

local function stop_midpoint_charge()
    if not midpoint_charge then return end
    midpoint_fx.stop(midpoint_charge.handle)
    midpoint_charge = nil
end

local function follow_midpoint()
    local charge = midpoint_charge
    if not charge then return end
    if not midpoint_fx.playing(charge.handle) then
        midpoint_charge = nil
        return
    end
    local actor = runtime.player()
    if actor ~= charge.actor or not actor:valid() then
        stop_midpoint_charge()
        return
    end
    local ok, reason = pcall(function()
        local position, rotation = hand_midpoint(actor, charge.offset)
        charge.handle.tr:set_Position(position)
        charge.handle.tr:set_Rotation(rotation)
    end)
    if not ok then
        stop_midpoint_charge()
        log.error(("[DDON Reborn probe] Hand midpoint update failed: %s."):format(tostring(reason)))
    end
end

local function play_midpoint_charge(actor, path, scale, lifetime, tuning)
    midpoint_fx = midpoint_fx or require("DragonCore.game.effectplayer")
    stop_midpoint_charge()
    local offset
    if tuning.right ~= 0 or tuning.up ~= 0 or tuning.forward ~= 0 then
        midpoint_math = midpoint_math or require("DragonCore.game.mathx")
        offset = Vector3f.new(tuning.right, tuning.up, tuning.forward)
    end
    local position, rotation = hand_midpoint(actor, offset)
    local handle, reason = midpoint_fx.play(path,
        {position = position, rotation = rotation, lifetime = lifetime, scale = scale})
    assert(handle, reason)
    midpoint_charge = {actor = actor, handle = handle, offset = offset}
    if not midpoint_hooked then
        re.on_application_entry("LateUpdateBehavior", follow_midpoint)
        midpoint_hooked = true
    end
    return handle
end

local function prepare_fire()
    runtime = require("DragonCore.game.runtime")
    actor_fx = require("DragonCore.game.actor_fx")
    local player = runtime.player()
    assert(player and player:valid() and player.play_effect_file,
        "The Fire texture test needs an active Arisen and DragonCore 1.2.8 or newer.")
    assert(type(actor_fx.defer) == "function", "DragonCore effect queue is unavailable.")
end

local function observe_fire(test)
    local cue_index = test.next_fx or 1
    while fire_cues[cue_index] do
        local current = fire_cues[cue_index]
        local tuning = current.phase == "charge" and test.probe and test.probe.hand_tuning
        local flash = current.phase == "release" and test.probe and test.probe.release_flash
        local frame = tuning and tuning.frame or current.frame
        if test.frame < frame then break end
        local scale = tuning and tuning.scale or flash and flash.scale or current.scale
        local file = tuning and tuning.file or flash and flash.file or current.file
        local size_label = tuning and tuning.size_label
        local lifetime = tuning and (tuning.release - frame) / tuning.rate or flash and flash.lifetime or current.lifetime
        local expected = runtime.player()
        actor_fx.defer(function()
            local actor = runtime.player()
            if not actor or actor ~= expected or not actor:valid() then return end
            local ok, result = pcall(function()
                if tuning then
                    return play_midpoint_charge(actor, file, scale, lifetime, tuning)
                end
                if current.phase == "release" then
                    stop_midpoint_charge()
                    if flash and flash.off then return true end
                end
                return actor:play_effect_file(file,
                    {joint = HAND, follow = current.follow, lifetime = lifetime, scale = scale})
            end)
            if ok and flash and flash.off then
                log.info(("[DDON Reborn probe] Fire release flash skipped at frame %d."):format(frame))
            elseif ok and result then
                local size = size_label or flash and flash.label or ("scale %.2f"):format(scale)
                log.info(("[DDON Reborn probe] Fire %s requested at frame %d (%s)."):format(current.phase, frame, size))
            else
                log.error(("[DDON Reborn probe] Fire %s effect did not load: %s."):format(current.phase, tostring(result)))
            end
        end)
        cue_index = cue_index + 1
    end
    test.next_fx = cue_index
end
probes[2] = {label = "Rex Fire atlas test", bank = probes[1].bank, last = 253, resource = probes[1].resource, prepare = prepare_fire, frame_observed = observe_fire}
local orb_file, orb_frame = "vfx/effects/ddon_reborn/rex_fire_placed.efx", 205
local halo_file = nil
local boon_glow_file = "vfx/effects/ddon_reborn/rex_fire_release_2_2.efx"
local halo_scale = 0.95
-- Visual probe for the DDON Fire orb using a DD2 emitter template.
local DEFAULT_ORB_LIFETIME = 5
local FIRE_BOON = "fire_boon"
local effectplayer, mathx, orb_handle, halo_handle, orb_cycle
local boon_glow
local orb_hooked = false

local function pace_orb(handle, speed)
    local ok, applied = pcall(function()
        local setter = handle.ep:get_type_definition():get_method("set_PlaySpeed(System.Single)")
        if not setter then return false end
        setter:call(handle.ep, speed)
        return true
    end)
    if ok and applied then
        log.info(("[DDON Reborn probe] Orb animation speed %.2f."):format(speed))
    else
        log.info("[DDON Reborn probe] Native orb animation speed is unavailable on this build.")
    end
end

local function clear_orb()
    orb_cycle = nil
    if orb_handle then
        effectplayer.stop(orb_handle)
        orb_handle = nil
    end
    if halo_handle then
        effectplayer.stop(halo_handle)
        halo_handle = nil
    end
    if boon_glow then
        effectplayer.stop(boon_glow)
        boon_glow = nil
    end
end

local function check_fire_boon(cycle, actor, now)
    if cycle.boon_confirmed then return end
    if cycle.boon_pending then
        if actor:status_active(FIRE_BOON) == true then
            cycle.boon_confirmed, cycle.boon_pending = true, nil
            log.info("[DDON Reborn probe] Orb Fire Boon confirmed on the Arisen.")
            local ok, handle, reason = pcall(effectplayer.play, boon_glow_file,
                {position = cycle.position, rotation = cycle.rotation, scale = cycle.scale,
                 lifetime = math.min(.65, cycle.ends - now)})
            if ok and handle then
                boon_glow = handle
            else
                log.error(("[DDON Reborn probe] Fire Boon glow did not load: %s."):format(tostring(reason or handle)))
            end
        elseif now >= cycle.boon_pending then
            cycle.boon_pending = nil
            log.info("[DDON Reborn probe] Orb Fire Boon request was not confirmed.")
        end
        return
    end
    local player_position = actor.game_object:get_Transform():get_Position()
    local dx, dz = player_position.x - cycle.position.x, player_position.z - cycle.position.z
    local inside = dx * dx + dz * dz <= cycle.radius * cycle.radius
        and math.abs(player_position.y + .8 - cycle.position.y) <= .85
    local entered = inside and not cycle.inside
    cycle.inside = inside
    if not entered then return end
    if actor:status_active(FIRE_BOON) == true then
        log.info("[DDON Reborn probe] The Arisen already has Fire Boon.")
    elseif actor:status_apply(FIRE_BOON) then
        cycle.boon_pending = now + .50
    end
end

local function tick_orb()
    local cycle = orb_cycle
    if not cycle then return end
    local actor = runtime.player()
    local now = os.clock()
    local expired = now >= cycle.ends
    if expired or actor ~= cycle.actor or not actor:valid() then
        clear_orb()
        if expired then
            log.info(("[DDON Reborn probe] Placed Fire orb expired after %d seconds."):format(cycle.lifetime))
        end
        return
    end
    if cycle.grants_boon then
        local ok, reason = pcall(check_fire_boon, cycle, actor, now)
        if not ok then
            cycle.grants_boon = false
            log.error(("[DDON Reborn probe] Orb Fire Boon check failed: %s."):format(tostring(reason)))
        end
    end
    if cycle.pulse ~= 0 and effectplayer.playing(orb_handle) then
        local amplitude = math.sin((now - cycle.started) * 2 * math.pi / cycle.period) * cycle.pulse
        local scale = cycle.scale * (1 + amplitude)
        local ok = pcall(function()
            orb_handle.tr:set_LocalScale(Vector3f.new(scale, scale, scale))
        end)
        if not ok then
            cycle.pulse = 0
            log.error("[DDON Reborn probe] Orb pulse could not update its scale.")
        end
    end
end

local function prepare_orb()
    prepare_fire()
    effectplayer = require("DragonCore.game.effectplayer")
    mathx = require("DragonCore.game.mathx")
    clear_orb()
    if not orb_hooked then
        re.on_application_entry("LateUpdateBehavior", tick_orb)
        orb_hooked = true
    end
end

local function observe_orb(test)
    observe_fire(test)
    if test.orb_queued or test.frame < orb_frame then return end
    test.orb_queued = true
    local expected = runtime.player()
    actor_fx.defer(function()
        local actor = runtime.player()
        if not actor or actor ~= expected or not actor:valid() then return end
        local ok, handle, reason = pcall(function()
            local transform = actor.game_object:get_Transform()
            local rotation = transform:get_Rotation()
            local forward = mathx.rotate(Vector3f.new(0, 0, 1), rotation)
            local position = transform:get_Position() + Vector3f.new(forward.x * 1.8, .95, forward.z * 1.8)
            local tuning = test.probe and test.probe.orb_tuning
            local variant = tuning and tuning.variant
            local scale = tuning and tuning.scale or .5
            local lifetime = tuning and tuning.duration or DEFAULT_ORB_LIFETIME
            local file = variant and (variant.outer_files[tuning.outer] or variant.file) or orb_file
            local orb, err = effectplayer.play(file,
                {position = position, rotation = rotation, scale = scale, lifetime = lifetime})
            if not orb then return nil, err end
            orb_handle = orb
            local now = os.clock()
            orb_cycle = {actor = actor, started = now, ends = now + lifetime, lifetime = lifetime, scale = scale,
                pulse = tuning and tuning.pulse or 0, period = tuning and tuning.period or 1,
                position = position, rotation = rotation, radius = math.max(.35, .9 * scale + .20),
                grants_boon = tuning ~= nil}
            if tuning then
                pace_orb(orb, tuning.speed)
                log.info(("[DDON Reborn probe] Cage color %s, orb size %.2f, pulse period %.2fs."):format(
                    variant and variant.label or "Fire orange", scale, tuning.period))
            end
            if halo_file then
                local halo_ok, halo, halo_error = pcall(effectplayer.play, halo_file,
                    {position = position, rotation = rotation, scale = halo_scale, lifetime = lifetime})
                if halo_ok and halo then
                    halo_handle = halo
                    log.info("[DDON Reborn probe] Fire orb halo requested.")
                else
                    log.error(("[DDON Reborn probe] Fire orb halo did not load: %s."):format(tostring(halo_error or halo)))
                end
            end
            return orb, err
        end)
        if ok and handle then
            orb_handle = handle
            log.info(("[DDON Reborn probe] Placed Fire orb requested at frame %d."):format(orb_frame))
        else
            log.error(("[DDON Reborn probe] Placed Fire orb did not load: %s."):format(tostring(reason or handle)))
        end
    end)
end
probes[3] = {label = "Rex Fire placed orb test", bank = probes[1].bank, last = 253, resource = probes[1].resource, prepare = prepare_orb, frame_observed = observe_orb}
local fire_rate = 60
local hand_size_files = {"vfx/effects/ddon_reborn/rex_fire_charge_small.efx", "vfx/effects/ddon_reborn/rex_fire_charge_medium.efx", "vfx/effects/ddon_reborn/rex_fire_charge.efx"}
local cage_variants = {{label = "Fire orange", file = "vfx/effects/ddon_reborn/rex_fire_placed.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_placed.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_placed_outer_7.efx"}}, {label = "Ember red", file = "vfx/effects/ddon_reborn/rex_fire_cage_red.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_red.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_red_outer_7.efx"}}, {label = "Amber", file = "vfx/effects/ddon_reborn/rex_fire_cage_amber.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_amber.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_amber_outer_7.efx"}}, {label = "Violet", file = "vfx/effects/ddon_reborn/rex_fire_cage_violet.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_violet.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_violet_outer_7.efx"}}, {label = "Ice blue", file = "vfx/effects/ddon_reborn/rex_fire_cage_blue.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_blue.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_blue_outer_7.efx"}}, {label = "Black", file = "vfx/effects/ddon_reborn/rex_fire_cage_black.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_black.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_black_outer_7.efx"}}, {label = "Dark gray", file = "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_dark_gray.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_dark_gray_outer_7.efx"}}, {label = "Smoke", file = "vfx/effects/ddon_reborn/rex_fire_cage_smoke.efx", outer_files = {"vfx/effects/ddon_reborn/rex_fire_cage_smoke.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_2.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_3.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_4.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_5.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_6.efx", "vfx/effects/ddon_reborn/rex_fire_cage_smoke_outer_7.efx"}}}
local outer_flame_labels = {"Original purple", "Fire orange", "Ember red", "Gold", "Smoke gray", "Frost blue", "Emerald"}
local release_variants = {{"vfx/effects/ddon_reborn/rex_fire_release_1_1.efx", "vfx/effects/ddon_reborn/rex_fire_release_1_2.efx", "vfx/effects/ddon_reborn/rex_fire_release_1_3.efx", "vfx/effects/ddon_reborn/rex_fire_release_1_4.efx", "vfx/effects/ddon_reborn/rex_fire_release_1_5.efx"}, {"vfx/effects/ddon_reborn/rex_fire_release_2_1.efx", "vfx/effects/ddon_reborn/rex_fire_release_2_2.efx", "vfx/effects/ddon_reborn/rex_fire_release_2_3.efx", "vfx/effects/ddon_reborn/rex_fire_release_2_4.efx", "vfx/effects/ddon_reborn/rex_fire_release_2_5.efx"}, {"vfx/effects/ddon_reborn/rex_fire_release_3_1.efx", "vfx/effects/ddon_reborn/rex_fire_release_3_2.efx", "vfx/effects/ddon_reborn/rex_fire_release_3_3.efx", "vfx/effects/ddon_reborn/rex_fire_release_3_4.efx", "vfx/effects/ddon_reborn/rex_fire_release_3_5.efx"}, {"vfx/effects/ddon_reborn/rex_fire_release_4_1.efx", "vfx/effects/ddon_reborn/rex_fire_release_4_2.efx", "vfx/effects/ddon_reborn/rex_fire_release_4_3.efx", "vfx/effects/ddon_reborn/rex_fire_release_4_4.efx", "vfx/effects/ddon_reborn/rex_fire_release_4_5.efx"}}
-- These settings apply to the placed-orb test.
local charge, release = fire_cues[1], fire_cues[2]
local hand_tuning = {frame = charge.frame, scale = charge.scale, release = release.frame, rate = fire_rate,
    right = 0, up = 0, forward = 0}
local orb_tuning = {scale = .5, speed = .70, period = 1.20, pulse = .10, color = 1, outer = 1, duration = 5}
local release_flashes = {
    {label = "Soft", file = "vfx/effects/character/ch61/000/13_ch61_000_enchant_008_01.efx",
        scale = .30, lifetime = .42},
    {label = "Original", file = release.file, scale = release.scale, lifetime = release.lifetime},
    {label = "Off", off = true},
}
local flash_index = 1
local flash_size, flash_transparency = 1, 4

local function selected_release()
    local flash = release_flashes[flash_index]
    if flash_index ~= 1 or #release_variants == 0 then return flash end
    if flash_transparency == 6 then return {label = "Soft", off = true} end
    return {
        label = ("Soft, %d%% size, %d%% transparent"):format(flash_size * 25, (flash_transparency - 1) * 20),
        file = release_variants[flash_size][flash_transparency], scale = flash.scale, lifetime = flash.lifetime,
    }
end
local cage_labels = {}
for index, variant in ipairs(cage_variants) do cage_labels[index] = variant.label end
local size_labels = {"Small", "Medium", "Original"}
local size = #hand_size_files > 0 and 2 or nil
local SETTINGS_FILE = "ddon_reborn_rex_settings.json"
local settings_message

local function bounded(value, default, low, high)
    if type(value) ~= "number" or value ~= value or value < low or value > high then return default end
    return value
end

local function load_settings()
    local paths = fs.glob("ddon_reborn_rex_settings[.]json")
    if not paths or #paths == 0 then return end
    local ok, saved = pcall(json.load_file, SETTINGS_FILE)
    if not ok or type(saved) ~= "table" then
        settings_message = "Saved settings could not be read. Using defaults."
        return
    end
    local hand = type(saved.hand) == "table" and saved.hand or {}
    local flash = type(saved.flash) == "table" and saved.flash or {}
    local orb = type(saved.orb) == "table" and saved.orb or {}
    hand_tuning.frame = math.floor(bounded(hand.frame, charge.frame, 0, release.frame - 15))
    hand_tuning.scale = bounded(hand.scale, charge.scale, .05, .40)
    for _, axis in ipairs({"right", "up", "forward"}) do
        hand_tuning[axis] = bounded(hand[axis], 0, -.35, .35)
    end
    if size then size = math.floor(bounded(hand.size, size, 1, #hand_size_files)) end
    flash_index = math.floor(bounded(flash.mode, flash_index, 1, #release_flashes))
    if #release_variants > 0 then
        flash_size = math.floor(bounded(flash.size, flash_size, 1, #release_variants))
        flash_transparency = math.floor(bounded(flash.transparency, flash_transparency, 1, 6))
    end
    for index, label in ipairs(cage_labels) do
        if orb.color == label then orb_tuning.color = index; break end
    end
    for index, label in ipairs(outer_flame_labels) do
        if orb.outer_color == label then orb_tuning.outer = index; break end
    end
    orb_tuning.scale = bounded(orb.scale, orb_tuning.scale, .20, 1.)
    orb_tuning.speed = bounded(orb.speed, orb_tuning.speed, .30, 1.)
    orb_tuning.period = bounded(orb.period, orb_tuning.period, .60, 2.50)
    orb_tuning.pulse = bounded(orb.pulse, orb_tuning.pulse, 0, .25)
    orb_tuning.duration = math.floor(bounded(orb.duration, orb_tuning.duration, 1, 300))
end

local function save_settings()
    local data = {
        hand = {frame = hand_tuning.frame, size = size, scale = hand_tuning.scale,
            right = hand_tuning.right, up = hand_tuning.up, forward = hand_tuning.forward},
        flash = {mode = flash_index, size = flash_size, transparency = flash_transparency},
        orb = {color = cage_labels[orb_tuning.color], outer_color = outer_flame_labels[orb_tuning.outer],
            scale = orb_tuning.scale, speed = orb_tuning.speed,
            period = orb_tuning.period, pulse = orb_tuning.pulse, duration = orb_tuning.duration},
    }
    local ok, result = pcall(json.dump_file, SETTINGS_FILE, data)
    settings_message = ok and result ~= false and "Settings saved." or "Could not save settings."
end

load_settings()
if size then
    hand_tuning.file = hand_size_files[size]
    hand_tuning.size_label = size_labels[size]
end
orb_tuning.variant = cage_variants[orb_tuning.color]
probes[3].hand_tuning = hand_tuning
probes[3].orb_tuning = orb_tuning
probes[3].release_flash = selected_release()
probes[3].draw_settings = function()
    if size then
        local _, selected = imgui.combo("Hand flame size", size, size_labels)
        size = selected
        hand_tuning.file = hand_size_files[size]
        hand_tuning.size_label = size_labels[size]
    else
        local _, scale = imgui.slider_float("Hand flame scale", hand_tuning.scale, .05, .40, "%.2f")
        hand_tuning.scale = scale
    end
    local _, frame = imgui.slider_int("Hand flame start frame", hand_tuning.frame, 0, release.frame - 15)
    hand_tuning.frame = frame
    local function adjust(target, key, label, min, max, format)
        local _, value = imgui.slider_float(label, target[key], min, max, format)
        target[key] = value
    end
    adjust(hand_tuning, "right", "Hand flame right", -.35, .35, "%+.2f m")
    adjust(hand_tuning, "up", "Hand flame up", -.35, .35, "%+.2f m")
    adjust(hand_tuning, "forward", "Hand flame forward", -.35, .35, "%+.2f m")
    if imgui.button("Reset hand flame settings") then
        hand_tuning.frame, hand_tuning.scale = charge.frame, charge.scale
        hand_tuning.right, hand_tuning.up, hand_tuning.forward = 0, 0, 0
        if size then
            size = 2
            hand_tuning.file = hand_size_files[size]
            hand_tuning.size_label = size_labels[size]
        end
    end
    local _, flash = imgui.combo("Release flash", flash_index, {"Soft", "Original", "Off"})
    flash_index = flash
    if flash_index == 1 and #release_variants > 0 then
        local _, selected_size = imgui.slider_int("Release flash size", flash_size, 1, #release_variants,
            ("%d%%%%"):format(flash_size * 25))
        local _, selected_transparency = imgui.slider_int("Release flash transparency", flash_transparency, 1, 6,
            ("%d%%%%"):format((flash_transparency - 1) * 20))
        flash_size, flash_transparency = selected_size, selected_transparency
    end
    probes[3].release_flash = selected_release()
    if #cage_labels > 0 then
        local _, color = imgui.combo("Cage color", orb_tuning.color, cage_labels)
        orb_tuning.color = color
        orb_tuning.variant = cage_variants[color]
    end
    if #outer_flame_labels > 0 then
        local _, outer = imgui.combo("Outer flame color", orb_tuning.outer, outer_flame_labels)
        orb_tuning.outer = outer
    end
    adjust(orb_tuning, "scale", "Orb size", .20, 1., "%.2f")
    adjust(orb_tuning, "speed", "Orb animation speed", .30, 1., "%.2fx")
    adjust(orb_tuning, "period", "Orb pulse period", .60, 2.50, "%.2f s")
    adjust(orb_tuning, "pulse", "Orb pulse depth", 0, .25, "%.2f")
    local _, duration = imgui.slider_int("Orb duration", orb_tuning.duration, 1, 300, "%d s")
    orb_tuning.duration = duration
    if imgui.button("Save settings") then save_settings() end
    if settings_message then imgui.text(settings_message) end
end
for _, probe in ipairs(probes) do
    probe.on_start = hide_cast_weapons
    probe.on_stop = restore_cast_weapons
end

local status = "Load a save and stand idle before starting."
local queued = nil
local playing = nil
local change_motion = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"

local function stop_playing()
    local test = playing
    playing = nil
    if test and test.probe.on_stop then
        test.probe.on_stop(test)
    end
end

local function finish(message, failed)
    stop_playing()
    status = message
    if failed then
        log.error("[DDON Reborn probe] " .. message)
    else
        log.info("[DDON Reborn probe] " .. message)
    end
end

local function find_bank(component, bank_id)
    for index = 0, component:getDynamicMotionBankCount() - 1 do
        local bank = component:getDynamicMotionBank(index)
        if bank and bank:get_BankID() == bank_id then
            return bank
        end
    end
end

local function is_probe_bank(bank, resource)
    local motion_list = bank and bank:get_MotionList()
    if not motion_list then
        return false
    end
    local name = motion_list:ToString():lower():gsub("/", "\\")
    return name:find(resource, 1, true) ~= nil
end

local function play(probe)
    if probe.prepare then
        probe.prepare()
    end
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    local player = manager and manager:get_ManualPlayer()
    assert(player and player:get_Valid(), "No active Arisen. Load a save first.")
    local component = player:get_Motion()
    local layer = component and component:getLayer(0)
    assert(layer, "The active Arisen has no motion layer 0.")

    local motion = require("_NickCore/Utils/Motion")
    local bank = find_bank(component, probe.bank)
    if bank then
        assert(is_probe_bank(bank, probe.resource), "Another mod uses DDON Reborn's probe bank ID.")
    else
        motion.add_dynamic_motionbank(component, probe.resource, probe.bank)
        assert(is_probe_bank(find_bank(component, probe.bank), probe.resource),
            "The probe MOTLIST did not load. Check the DD2 resource loader log.")
    end

    playing = {probe = probe, layer = layer, ticks = 0, shown = 0, frame = 0}
    if probe.on_start then
        probe.on_start(playing, player)
    end
    status = "Waiting for the DD2 motion update."
    log.info(("[DDON Reborn probe] %s bound to dynamic bank %d."):format(probe.label, probe.bank))
end

re.on_frame(function()
    if queued and os.time() >= queued.deadline then
        local probe = queued.probe
        queued = nil
        local ok, err = pcall(play, probe)
        if not ok then
            finish(tostring(err), true)
        end
    end
end)

re.on_script_reset(stop_playing)

re.on_pre_application_entry("UpdateMotion", function()
    local test = playing
    if not test then
        return
    end
    local ok, err = pcall(function()
        test.ticks = test.ticks + 1
        local layer = test.layer
        local bank = test.probe.bank
        if test.ticks == 1 or layer:get_MotionBankID() ~= bank or layer:get_MotionID() ~= motion_id then
            layer:call(change_motion, bank, motion_id, test.frame, 0.0, 2, 0)
        end
    end)
    if not ok then
        finish(tostring(err), true)
    end
end)

re.on_application_entry("UpdateMotion", function()
    local test = playing
    if not test or test.ticks == 0 then
        return
    end
    local ok, err = pcall(function()
        local layer = test.layer
        local node = layer:get_HighestWeightMotionNode()
        local bank = node and node:get_MotionBankID()
        local id = node and node:get_MotionID()
        if bank == test.probe.bank and id == motion_id then
            test.shown = test.shown + 1
            test.frame = math.max(test.frame, layer:get_Frame())
            if test.probe.frame_observed then
                test.probe.frame_observed(test)
            end
            if test.shown == 1 then
                log.info("[DDON Reborn probe] DD2 evaluated the probe motion.")
            end
        end
        if test.frame >= test.probe.last then
            finish(("%s evaluated through frame %.1f."):format(test.probe.label, test.frame), false)
        elseif test.ticks >= math.max(240, test.probe.last * 8) or (test.ticks >= 8 and test.shown == 0) then
            finish(("%s evaluated on %d updates. Last active bank %s, motion %s."):format(
                test.probe.label, test.shown, tostring(bank), tostring(id)), test.shown == 0)
        end
    end)
    if not ok then
        finish(tostring(err), true)
    end
end)

re.on_draw_ui(function()
    if imgui.collapsing_header("DDON Reborn - Rex Elementa") then
        imgui.text(status)
        if not playing and not queued then
            for _, probe in ipairs(probes) do
                if probe.draw_settings then probe.draw_settings() end
            end
            for _, probe in ipairs(probes) do
                if imgui.button(probe.label .. " in 3 seconds") then
                    queued = {probe = probe, deadline = os.time() + 3}
                    status = "Close the overlay and watch the Arisen."
                    break
                end
            end
        end
        if queued then
            if imgui.button("Cancel") then
                queued = nil
                status = "Playback cancelled."
            end
        end
    end
end)

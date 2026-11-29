local config_path = "magick_barrier_toggle.json"
local files = fs.glob("magick_barrier_toggle[.]json")
local settings = (files and #files > 0 and json.load_file(config_path)) or {}
local enabled = settings.enabled ~= false

local barrier_type = sdk.find_type_definition("app.JobMagicUserMagicBarrier")
local job_input_type = sdk.find_type_definition("app.JobMagicUserInputProcessor")
local player_input_type = sdk.find_type_definition("app.PlayerInputProcessor")
local effect_type = sdk.find_type_definition("via.effect.script.CreatedEffectContainer")
local manager_type = sdk.find_type_definition("via.effect.script.ObjectEffectManager2")

local start = barrier_type and barrier_type:get_method("start(via.behaviortree.ActionArg)")
local update = barrier_type and barrier_type:get_method("update(via.behaviortree.ActionArg)")
local finish_stance = barrier_type and barrier_type:get_method("end(via.behaviortree.ActionArg)")
local process = job_input_type and job_input_type:get_method("processMagicBarrier")
local player_update = player_input_type and player_input_type:get_method("update()")
local scale_effect = effect_type and effect_type:get_method("setUniformScale(System.Single)")
local request_effect = manager_type and manager_type:get_method(
    "requestEffect(via.effect.script.EffectID, via.vec3, via.Quaternion, via.GameObject, System.String, via.effect.script.EffectManager.WwiseTriggerInfo)"
)

if not (start and update and finish_stance and process and player_update and scale_effect and request_effect) then
    log.error("[Magick Barrier Toggle] Required game methods or fields were not found.")
    return
end

local vocation_button = 1 << 29 -- app.CharacterInput.Action.JobSpecialAction
local barrier_scale = 2.20
local visual_scale = 1.20
local hip_offset = Vector3f.new(0, 0, 0)
local animation_release = sdk.find_type_definition("via.behaviortree.SetNodeInfo")
local state
local release_player
local manager

local function manual_player()
    manager = manager or sdk.get_managed_singleton("app.CharacterManager")
    return manager and manager:get_ManualPlayer()
end

local function clear_stance_track(current)
    local human = current.player:get_Human()
    local overwriter = human and human:get_PlayerTrackOverwriter()
    if overwriter and overwriter.AllowTrack == current.action:get_AllowTrack() and overwriter.AllowTrack then
        human:setAllowTrack(nil)
    end
end

local function return_to_locomotion(player)
    player:get_ActionManager():requestActionCore(0, "NormalLocomotion", 0)
end

local function deactivate(wait_for_release)
    local current = state
    state = nil
    if not current then return end

    local player = current.player
    if wait_for_release then release_player = player end
    if current.effect then current.effect:finishAll() end
    if current.outgoing_effect then current.outgoing_effect:finishAll() end
    if not player:get_Valid() then return end
    if not current.detached and player == manual_player() and player:get_IsGround() then
        return_to_locomotion(player)
    end
end

local function find_effect_id(effect_manager, effect)
    -- The manager groups requests by EffectID and owns the live containers.
    local entries = effect_manager and effect_manager.CreatedEffectDataList
    if not entries then return end
    for i = 0, entries:get_Count() - 1 do
        local entry = entries[i]
        if entry and entry.list then
            for k = 0, entry.list:get_Count() - 1 do
                if entry.list[k] == effect then return entry.id end
            end
        end
    end
end

local function set_body_effect(current, effect)
    current.effect = effect
    current.scaled_transforms = {}
    scale_effect:call(effect, barrier_scale)
end

local function expand_visuals(current)
    local effects = current.effect.CreatedEffects
    local entries = effects and effects._entries
    if not entries then return end

    local player_object = current.player:get_GameObject()
    for _, entry in pairs(entries) do
        local players = entry and entry.value
        if players then
            for index = 0, players:get_Count() - 1 do
                local effect_player = players[index]
                local object = effect_player and effect_player:get_Valid() and effect_player:get_GameObject()
                if object and object ~= player_object and object:get_Valid() then
                    local transform = object:get_Transform()
                    if transform and not current.scaled_transforms[transform] then
                        local scale = transform:get_LocalScale()
                        transform:set_LocalScale(Vector3f.new(
                            scale.x * visual_scale, scale.y * visual_scale, scale.z * visual_scale
                        ))
                        current.scaled_transforms[transform] = true
                    end
                end
            end
        end
    end
end

local function keep_effect_visible(current)
    local effect = current.effect
    if effect and not effect:get_isBeforeStart() then expand_visuals(current) end
    if not current.effect_id and effect then
        current.effect_id = find_effect_id(current.effect_manager, effect)
        if current.effect_id then log.info("[Magick Barrier Toggle] Captured body effect") end
    end
    if effect and not effect:get_isFinishedEmitting() and not effect:get_isFinished() then return end
    if not current.effect_id or os.clock() < current.next_effect_attempt then return end

    current.next_effect_attempt = os.clock() + 0.25
    local go = current.player:get_GameObject()
    local transform = go:get_Transform()
    local replacement = request_effect:call(
        current.effect_manager, current.effect_id, hip_offset, transform:get_Rotation(), go, "Hip", nil
    )
    if not replacement then return end

    -- Keep at most the current effect and one fading instance.
    if current.outgoing_effect then current.outgoing_effect:killAll() end
    if effect then effect:finishAll() end
    current.outgoing_effect = effect
    set_body_effect(current, replacement)
end

-- Use the native button and eligibility checks to start the initial cast.
sdk.hook(process, function(args)
    if not enabled or not (state or release_player) then return end
    local detail = sdk.to_managed_object(args[2])
    local player = detail and detail:get_Chara()
    if player and ((state and player == state.player) or player == release_player) then
        thread.get_hook_storage().blocked = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end, function(retval)
    if thread.get_hook_storage().blocked then return sdk.to_ptr(0) end
    return retval
end)

sdk.hook(start, function(args)
    if enabled then thread.get_hook_storage().action = sdk.to_managed_object(args[2]) end
end, function(retval)
    local action = thread.get_hook_storage().action
    if not action then return retval end
    local player = manual_player()
    if not state and player and action:get_field("Chara") == player then
        state = { player = player, action = action, next_effect_attempt = 0 }
    end
    return retval
end)

sdk.hook(update, function(args)
    if state and not state.effect and sdk.to_managed_object(args[2]) == state.action then
        thread.get_hook_storage().barrier = state
    end
end, function(retval)
    local current = thread.get_hook_storage().barrier
    if not current or current ~= state then return retval end

    -- The body effect and guard flag appear before the native stance reaches its loop.
    local player = current.player
    local effect = current.action:get_field("Effect")
    if effect and player:get_IsGuard() then
        current.effect_manager = player:get_ObjectEffectManager()
        current.effect_id = find_effect_id(current.effect_manager, effect)
        set_body_effect(current, effect)
    end
    return retval
end)

sdk.hook(finish_stance, function(args)
    local current = state
    if current and sdk.to_managed_object(args[2]) == current.action then
        -- Transfer the body effect before native end cleans up the staff effect.
        if current.effect and current.action:get_field("Effect") == current.effect then
            current.action:set_field("Effect", nil)
        end
        thread.get_hook_storage().barrier = current
    end
end, function(retval)
    local current = thread.get_hook_storage().barrier
    if current and current == state then
        if current.effect then
            clear_stance_track(current)
            current.detached = true
            log.info("[Magick Barrier Toggle] Returned to locomotion with barrier active")
        else
            state = nil
        end
    end
    return retval
end)

sdk.hook(player_update, function(args)
    if not (state or release_player) then return end
    local processor = sdk.to_managed_object(args[2])
    local player = processor and processor:get_Chara()
    if not player then return end
    if state and player ~= state.player and player ~= release_player then return end

    local input = player:get_Input()
    if not input then return end
    local down = input:isButtonOn(vocation_button)
    if release_player == player and not down then release_player = nil end

    local current = state
    if not current or current.player ~= player then return end
    if current.released and down then
        deactivate(true)
        return
    end
    if not down then current.released = true end
end)

re.on_application_entry("UpdateBehavior", function()
    local current = state
    if not current then return end
    local player = current.player
    if not player:get_Valid() or player ~= manual_player() or player:get_IsDead() then
        deactivate(false)
    elseif current.detached then
        keep_effect_visible(current)
    elseif current.effect then
        if not current.exit_requested then
            current.exit_requested = true
            return_to_locomotion(player)
        elseif not current.exit_forced and animation_release then
            current.exit_forced = true
            local fsm = player:get_ActionManager().Fsm
            if fsm then
                fsm:call("setCurrentNode(System.String, System.UInt32, via.behaviortree.SetNodeInfo)",
                    "NormalLocomotion", 0, ValueType.new(animation_release))
            end
        end
    end
end)

re.on_draw_ui(function()
    if imgui.tree_node("Magick Barrier Toggle") then
        local changed, checked = imgui.checkbox("Toggle with normal movement", enabled)
        if changed then
            enabled = checked
            json.dump_file(config_path, { enabled = enabled })
            if not enabled then
                deactivate(false)
                release_player = nil
            end
        end
        imgui.tree_pop()
    end
end)

re.on_script_reset(function() deactivate(false) end)
log.info("[Magick Barrier Toggle] Loaded persistent barrier with enlarged visuals")

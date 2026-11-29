-- Inert SkillMaker custom_fn marker.
-- Autorun rideable_griffon_controller.lua (v80 ANIM_RESTORE_SOAR) owns
-- cling/takeoff and scenic city soar. DecisionMaker roam is NOT used.
-- This file only pins idle command_coords while scenic flight is inactive.
-- No requestAction / summon_behavior / transform / logging storms here.

if not Summon then return end

local ok = false
pcall(function()
    ok = sdk.is_managed_object(Summon) and Summon.get_Valid and Summon:get_Valid()
end)
if not ok then return end

local store = sm_summons and sm_summons[Summon]
if type(store) ~= "table" then return end

store.ride_inf_stamina = true
store.do_no_friendlyfire = true
-- Only pin idle command when scenic flight is not active
if not store._ride_scenic then
    store._ride_cmd_pin = store._ride_cmd_pin or { ride = true }
    store.command_coords = store._ride_cmd_pin
end

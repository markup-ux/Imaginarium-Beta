-- Rideable Griffon v84 NATIVE_FLIGHT + FLIGHT_PACIFY.
--
-- After takeoff+hover hold the game's own decision maker flies the griffin.
-- No city pad, no yaw, no wall-escape aim, no AITarget rewrite.
-- Hate/threat stay empty so a ridden griffin does not shake or attack.

local RIDE_DEBUG = true
local SHOW_CLING_HUD = true

-- Easy calibration values (metres in griffon-local space).
-- Raw FB is measured from the transform origin; the normal saddle is aft, so
-- SADDLE_FB_BIAS_M shifts that ordinary grab into the neutral MID band.
-- Live anatomy calibration shows lower FB is headward and higher FB tailward.
local SADDLE_FB_BIAS_M = 2.8
local HEAD_FB_THRESHOLD_M = -1.8
local TAIL_FB_THRESHOLD_M = 5.0
-- Live v39 wing samples peak around |LR| 1.50-1.56 and spend most of the
-- wing-cling animation around 1.10-1.45, so 1.50 only detected its extremes.
local WING_LR_THRESHOLD_M = 1.25
local HEAD_FB_RELEASE_M = -1.35
local TAIL_FB_RELEASE_M = 4.60
local WING_LR_RELEASE_M = 0.80
local WING_RELEASE_GRACE_SECS = 0.65

local CLING_WAIT_SECS = 5.0
local CLING_LOST_GRACE_SECS = 0.60
local NATIVE_LIFT_SECS = 4.5
local TAKEOFF_TO_HOVER_SECS = 1.25
-- Brief PatrolToHover / HoverWait hold so soar does not hard-cut mid-blend.
local HOVER_HOLD_SECS = 1.40
local TAKEOFF_SETTLE_TIMEOUT_SECS = 8.0
local CRUISE_STABILIZE_SECS = 2.00
local CRUISE_Y_TOLERANCE_M = 6.0
local MAX_Y_CORRECT_STEP_M = 2.5
-- Soft ceiling: only after intentional clearance climb settles. Prefer aim
-- correction; rare clamp if still rising with no obstacle climb pending.
local LEVEL_RISE_ARM_SECS = 2.5
local LEVEL_SOFT_AIM_BELOW_M = 10.0
local LEVEL_SOFT_AIM_REFRESH_SECS = 0.70
local LEVEL_CLAMP_ARM_SECS = 3.0
local LEVEL_CLAMP_COOLDOWN_SECS = 2.0
local LEVEL_CLAMP_MIN_STEP_M = 5.0
local SOAR_STALL_SECS = 4.50
local SOAR_MIN_XZ_SPEED = 0.85
-- v83: stay on Ch253SoaringFlight for the whole cruise. Small ahead lead;
-- gentle city bias yaws via AITarget (no bank / waypoint pack swaps).
local SOAR_AHEAD_LEAD_M = 55.0
local WALL_STUCK_SECS = 1.4
local WALL_STUCK_SPEED = 1.2
local WALL_CLIMB_M = 50.0
local WALL_SIDE_M = 22.0
local WALL_HOLD_SECS = 3.0
local SOAR_CITY_BLEND = 0.28
-- Takeoff must not aim at the city pad. PatrolToHover chases that point and,
-- from a low shoreline, the chase is a forward dive into the brine.
local TAKEOFF_CLIMB_LEAD_M = 40.0
local TAKEOFF_CLIMB_ABOVE_M = 70.0
local LIFT_FLOOR_DROP_M = 8.0
local SOAR_LEAD_MIN_M = 40.0
local SOAR_LEAD_MAX_M = 150.0
-- Legacy waypoint constants kept for soft-city distance math only.
local WAYPOINT_STEP_M = 90.0
local WAYPOINT_ARRIVE_M = 38.0
local WAYPOINT_LEAD_MIN_M = 55.0
local WAYPOINT_LEAD_MAX_M = 110.0
local DEFAULT_CRUISE_CLEARANCE_M = 165.0
local DEFAULT_CRUISE_Y_CAP_M = 380.0
local CLEARANCE_PAD_BONUS_M = 80.0
-- Bank packs disabled in v83 (caused teleport / anim thrash in v82 logs).
local BANK_TURN_DEG = 999.0
local BANK_HOLD_SECS = 1.35
local BANK_COOLDOWN_SECS = 99.0
local ALLOW_BANK_PACKS = false
local ALLOW_WAYPOINT_PACK_SWAP = false
local ALLOW_OBSTACLE_HOVER_PACK = false
local ALLOW_CRUISE_SET_POSITION = false
local OBSTACLE_SAMPLE_SECS = 2.0
local OBSTACLE_ARM_SECS = 2.5
local OBSTACLE_MIN_PROGRESS_M = 2.5
local OBSTACLE_MAX_TRAVEL_M = 3.0
local DETOUR_LATERAL_M = 45.0
local DETOUR_TIMEOUT_SECS = 4.0
local OBSTACLE_CLIMB_STEP_M = 35.0
local OBSTACLE_CLIMB_MAX_EXTRA_M = 120.0
-- Cruise: never transform-bump through geometry. Approach may soft-correct Y.
local PATH_ASSIST_INTERVAL = 0.40
local PATH_ASSIST_M_PER_SEC = 10.0
local PATH_ASSIST_MAX_STEP_M = 3.0
local ALTITUDE_LOCK_TOLERANCE_M = 2.0
local ROUTES_PATH = "SkillMaker/ride_griffon_routes.json"

local UPDATE_INTERVAL = 0.05
local MAX_CONTROLLERS_PER_UPDATE = 1
local MOTION_INTERVAL = 0.10
-- Smooth AITarget refresh; never jump packs with each retarget.
local TARGET_UPDATE_SECS = 0.55
local PATH_REISSUE_SECS = 18.0
local PACIFY_INTERVAL = 0.20
local PREFLIGHT_AI_CLEAR_SECS = 1.0
local PHASE_RECOVER_COOLDOWN_SECS = 3.0
local APPROACH_TRIGGER_M = 125.0
local APPROACH_STAGE_M = 34.0
local APPROACH_HOVER_SECS = 1.25
local APPROACH_TIMEOUT_SECS = 20.0
-- Skip a pad already inside/near the current city so takeoff cannot "arrive"
-- instantly and glitch the soar chain. Mid of the 250–400 m band.
-- Wide enough that standing in the town counts as already there.
local CITY_TOO_CLOSE_M = 500.0
local LAND_DROP_M_PER_SEC = 8.0
local LAND_XZ_M_PER_SEC = 10.0
local LAND_GROUND_OFFSET_M = 0.35
local LANDED_LOCK_SECS = 3.0
local FALL_GRACE_SECS = 7.0

-- Exact ActInter packs from EnemyBehaviors.json ch253 live/common + FlightCommon.
local FLIGHT_PACK = {
    takeoff = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/000/live/ch253000patroltakeoff.user",
    to_hover = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/000/live/ch253000patroltohover.user",
    -- v83 primary cruise: FlightPathTraceTarget / Ch253SoaringFlight only.
    soar = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/common/ch253fly_soaring.user",
    -- Kept as rare fallback if soar userdata fails to load — not for thrash swaps.
    waypoint = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/common/ch253com_waypointflighttotarget.user",
    bank_l = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/common/ch253fly_bankflightl.user",
    bank_r = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/common/ch253fly_bankflightr.user",
    -- Disabled in v83 (battlefield teleport source).
    obstacle_hover = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/000/live/ch253000battlefieldchangehoverforobstacle.user",
    air_path = "AppSystem/AI/ActionInterface/ActInterPackData/Monster/FlightCommon/Monster_AirPathTraceTarget.user",
    air_wait = "AppSystem/AI/ActionInterface/ActInterPackData/Monster/FlightCommon/monster_airwait.user",
    hover_to_land = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/common/ch253com_hovertolanding.user",
    land = "AppSystem/AI/ActionInterface/ActInterPackData/Monster/FlightCommon/monster_hoverlanding.user",
    patrol_land = "AppSystem/AI/ActionInterface/ActInterPackData/ch253/000/live/ch253000patrollandding.user",
    -- Legacy stall fallback — avoided (flap spam / wall shove).
    fallback = "AppSystem/AI/ActionInterface/ActInterPackData/Monster/FlightCommon/monster_hoverforward.user",
}

-- After takeoff settle: one soft seed, then DecisionMaker owns aerial roam.
local NATIVE_ROAM_RESEED_SECS = 12.0
local NATIVE_ROAM_AHEAD_M = 160.0
local NATIVE_ROAM_VIOLENT_COOLDOWN = 0.75

local CLING_POS_LOG_INTERVAL = 0.35
local CRUISE_LOG_INTERVAL = 1.00
local ACT_TRACE_INTERVAL = 0.75
local TELEMETRY_INTERVAL = 1.00
local LOG_MAX_BYTES = 200000
local LOG_PATH = "reframework/data/SkillMaker/ride_griffon_debug.log"
local LOG_PATH_ALT = "SkillMaker/ride_griffon_debug.log"
local LIVE_GRIFFON_PATH = "reframework/data/SkillMaker/cursor_live_griffon.txt"
local LIVE_GRIFFON_LOG = "reframework/data/SkillMaker/cursor_live_griffon.log"
local LIVE_SAMPLE_SECS = 0.40
local LIVE_LOG_MAX = 220000

local PHASE = {
    IDLE = "IDLE",
    CLING_WAIT = "CLING_WAIT",
    TAKEOFF = "TAKEOFF",
    CRUISE = "CRUISE",
    APPROACH = "APPROACH",
    LAND = "LAND",
    DONE = "DONE",
}

local function atan2(y, x)
    if math.atan2 then return math.atan2(y, x) end
    if x > 0.0 then return math.atan(y / x) end
    if x < 0.0 then
        return math.atan(y / x) + (y >= 0.0 and math.pi or -math.pi)
    end
    if y > 0.0 then return math.pi * 0.5 end
    if y < 0.0 then return -math.pi * 0.5 end
    return 0.0
end

local state = {}
local scene = nil
local log_bytes = 0
local hud_text = nil

-- Address lookup lets SkillMaker's very hot relationship hook identify
-- rideable/player pairs without converting managed objects thousands of times.
_G._RideGriffonAddresses = state

local function log_line(msg)
    if not RIDE_DEBUG then return end
    local now = os.clock()
    local line = string.format("%.3f %s\n", now, tostring(msg))
    if log_bytes > LOG_MAX_BYTES then
        pcall(function()
            local f = io.open(LOG_PATH, "w")
            if f then f:write(string.format("%.3f LOG_TRUNCATED\n", now)); f:close() end
        end)
        log_bytes = 64
    end
    log_bytes = log_bytes + #line
    local ok, f = pcall(io.open, LOG_PATH, "a")
    if ok and f then
        f:write(line); f:close()
    else
        ok, f = pcall(io.open, LOG_PATH_ALT, "a")
        if ok and f then f:write(line); f:close() end
    end
end

pcall(function()
    local f = io.open(LOG_PATH, "r")
    if f then
        local sz = f:seek("end"); f:close()
        if type(sz) == "number" then log_bytes = sz end
    end
end)

log_line("AUTORUN rideable-griffon v84 FREE_FLIGHT LOADED cruise=soar_ahead grabHold=HoverWait combat=off")
log_line(string.format(
    "===== v84 NATIVE_FLIGHT+PACIFY clingWait=%.1fs takeoff=%.1fs toHover=%.1fs hoverHold=%.1fs settleMax=%.1fs cityRoute=off decisionMaker=on_after_takeoff flightPacify=true noCruiseSetPos=true emptyHate=true noYaw=true noWallEscape=true =====",
    CLING_WAIT_SECS, NATIVE_LIFT_SECS, TAKEOFF_TO_HOVER_SECS, HOVER_HOLD_SECS,
    TAKEOFF_SETTLE_TIMEOUT_SECS))

local function valid_chr(chr)
    if chr == nil then return false end
    local ok, good = pcall(function()
        return sdk.is_managed_object(chr) and chr.get_Valid ~= nil and chr:get_Valid() == true
    end)
    return ok and good == true
end

local function get_scene()
    if scene then return scene end
    pcall(function()
        local sm = sdk.get_native_singleton("via.SceneManager")
        local td = sdk.find_type_definition("via.SceneManager")
        scene = sdk.call_native_func(sm, td, "get_CurrentScene()")
            or sdk.call_native_func(sm, td, "get_CurrentScene")
    end)
    return scene
end

local function get_player()
    local pl = nil
    pcall(function()
        pl = _G.SM_Player
        if not valid_chr(pl) then
            local mgr = sdk.get_managed_singleton("app.CharacterManager")
            pl = mgr and mgr:get_ManualPlayer()
        end
    end)
    return valid_chr(pl) and pl or nil
end

local routes = nil
local function load_routes()
    if routes then return routes end
    local ok, data = pcall(json.load_file, ROUTES_PATH)
    routes = (ok and type(data) == "table") and data or { cities = {} }
    log_line(string.format("ROUTES_LOAD ok=%s cities=%d path=%s",
        tostring(ok), type(routes.cities) == "table" and #routes.cities or 0,
        ROUTES_PATH))
    return routes
end

local fall_grace_until = tonumber(_G._RideGriffonFallGraceUntil) or 0.0
local fall_grace_defaults = _G._RideGriffonFallGraceDefaults

local function begin_fall_grace(seconds, reason)
    local pl = get_player()
    local was_active = fall_grace_until > os.clock()
    local ok = pcall(function()
        if not pl then error("no_player") end
        local calc = pl["<FallDamageParamCalc>k__BackingField"]
        local param = calc and calc["<Param>k__BackingField"]
        if not param then error("no_fall_param") end
        if not fall_grace_defaults then
            fall_grace_defaults = {
                human = param.HeightDamageForHuman,
                small = param.HeightDamageForSmall,
                large = param.HeightDamageForLarge,
            }
            _G._RideGriffonFallGraceDefaults = fall_grace_defaults
        end
        param.HeightDamageForHuman = 1000.0
        param.HeightDamageForSmall = 1000.0
        param.HeightDamageForLarge = 1000.0
        fall_grace_until = math.max(fall_grace_until, os.clock() + (seconds or FALL_GRACE_SECS))
        _G._RideGriffonFallGraceUntil = fall_grace_until
    end)
    if not was_active or not tostring(reason):find("_tick", 1, true) then
        log_line(string.format("FALL_GRACE_BEGIN ok=%s seconds=%.1f reason=%s",
            tostring(ok), seconds or FALL_GRACE_SECS, tostring(reason)))
    end
end

local function tick_fall_grace(now)
    if fall_grace_until <= 0.0 or now < fall_grace_until then return end
    fall_grace_until = 0.0
    _G._RideGriffonFallGraceUntil = 0.0
    local ok = pcall(function()
        local pl = get_player()
        local calc = pl and pl["<FallDamageParamCalc>k__BackingField"]
        local param = calc and calc["<Param>k__BackingField"]
        if not param or not fall_grace_defaults then return end
        param.HeightDamageForHuman = fall_grace_defaults.human or 8.0
        param.HeightDamageForSmall = fall_grace_defaults.small or 3.5
        param.HeightDamageForLarge = fall_grace_defaults.large or 10.0
    end)
    log_line("FALL_GRACE_END restored=" .. tostring(ok))
end

local function pad_local(ctrl)
    local sc = get_scene()
    local chr = ctrl.chr
    if sc and ctrl.pad_u and chr and sc.toUniversalPosition then
        local ok, p = pcall(function()
            local pos = chr:get_Transform():get_Position()
            local up = sc:toUniversalPosition(pos)
            return Vector3f.new(
                pos.x + (ctrl.pad_u.x - up.x),
                pos.y + (ctrl.pad_u.y - up.y),
                pos.z + (ctrl.pad_u.z - up.z))
        end)
        if ok and p then return p end
    end
    local p = ctrl.city and (ctrl.city.landing or ctrl.city)
    return p and Vector3f.new(p.x, p.y, p.z) or nil
end

-- Cling fb dots the rider against -AxisZ, and a seated grab reads positive
-- while the saddle is aft. The beak is the other way: +AxisZ. Flight aim
-- used the cling sign, so the target sat behind the head and the griffin
-- flew tail-first.
local function beak_xz(chr)
    local hx, hz = 0.0, 1.0
    pcall(function()
        local az = chr:get_Transform():get_AxisZ()
        hx, hz = az.x or 0.0, az.z or 0.0
        local len = math.sqrt(hx * hx + hz * hz)
        if len > 0.01 then
            hx, hz = hx / len, hz / len
        else
            hx, hz = 0.0, 1.0
        end
    end)
    return hx, hz
end

local function soft_ahead_local(chr, ctrl, dist_m)
    local pos = chr:get_Transform():get_Position()
    local dist = dist_m or NATIVE_ROAM_AHEAD_M
    local hx, hz = beak_xz(chr)
    local y = ctrl.cruise_y or pos.y
    return Vector3f.new(pos.x + hx * dist, y, pos.z + hz * dist)
end

-- Calm flight aim. The lead uses the axis the body is actually sliding
-- along once MESH_FACE has seen it. Until then the transform's +Z is the
-- lead, and the city blend pulls that lead toward the pad.
local function soft_soar_aim_local(chr, ctrl, lead_m)
    local pos = chr:get_Transform():get_Position()
    local hx, hz
    if ctrl.slide_x and (ctrl.slide_votes or 0) >= 3 then
        hx, hz = ctrl.slide_x, ctrl.slide_z
    else
        hx, hz = beak_xz(chr)
    end
    local lead = lead_m or SOAR_AHEAD_LEAD_M
    if lead < SOAR_LEAD_MIN_M then lead = SOAR_LEAD_MIN_M end
    if lead > SOAR_LEAD_MAX_M then lead = SOAR_LEAD_MAX_M end
    local kind = "soar_ahead"
    local pad = pad_local(ctrl)
    if pad then
        local cdx, cdz = pad.x - pos.x, pad.z - pos.z
        local cdist = math.sqrt(cdx * cdx + cdz * cdz)
        if cdist > 8.0 then
            cdx, cdz = cdx / cdist, cdz / cdist
            local blend = SOAR_CITY_BLEND
            if cdist > 250.0 then blend = 0.72 end
            hx = hx * (1.0 - blend) + cdx * blend
            hz = hz * (1.0 - blend) + cdz * blend
            local len = math.sqrt(hx * hx + hz * hz)
            if len > 0.01 then
                hx, hz = hx / len, hz / len
            end
            kind = "soar_city_soft"
        end
    end
    local y = ctrl.cruise_y or pos.y
    return Vector3f.new(pos.x + hx * lead, y, pos.z + hz * lead), kind
end

local function path_destination_local(ctrl, now)
    if ctrl.detour_u then
        local sc = get_scene()
        if now < (ctrl.detour_until or 0.0) and sc and sc.fromUniversalPosition then
            local ok, p = pcall(sc.fromUniversalPosition, sc, ctrl.detour_u)
            if ok and p then return p, "detour" end
        end
        ctrl.detour_u = nil
        ctrl.detour_until = nil
        ctrl.flight_target_t = -999
        ctrl.detour_reaim_pending = true
        log_line("OBSTACLE_DETOUR_END reaim=city")
    end
    local pad = pad_local(ctrl)
    if pad then return pad, "city" end
    return nil, "none"
end

local function city_pad_table(city)
    local p = city and (city.landing or city) or nil
    if type(p) ~= "table" or type(p.x) ~= "number"
        or type(p.y) ~= "number" or type(p.z) ~= "number" then
        return nil
    end
    return p
end

-- JSON pads are already universal map coordinates. The character position
-- is local, so the distance has to convert the character, not the pad.
local function pad_hdist_universal(sc, from_pos, pad)
    if not from_pos or not pad or not sc or not sc.toUniversalPosition then
        return nil
    end
    local ok, up = pcall(sc.toUniversalPosition, sc, from_pos)
    if not ok or not up then return nil end
    local dx, dz = pad.x - up.x, pad.z - up.z
    return math.sqrt(dx * dx + dz * dz)
end

local function select_nearest_city(chr, ctrl)
    local cfg = load_routes()
    local cities = type(cfg.cities) == "table" and cfg.cities or {}
    local pos = chr:get_Transform():get_Position()
    local sc = get_scene()
    local pl_pos = nil
    pcall(function()
        local pl = get_player()
        if pl then pl_pos = pl:get_Transform():get_Position() end
    end)

    local arrive_sky = tonumber(cfg.arrive_sky) or 120.0
    local too_close = math.max(CITY_TOO_CLOSE_M, APPROACH_TRIGGER_M * 1.5, arrive_sky)
    local ranked = {}
    for _, city in ipairs(cities) do
        local p = city_pad_table(city)
        if p then
            local d_griff = pad_hdist_universal(sc, pos, p)
            local d_player = pl_pos and pad_hdist_universal(sc, pl_pos, p) or nil
            local d_center = nil
            if type(city.x) == "number" and type(city.z) == "number" then
                d_center = pad_hdist_universal(sc, pos, {
                    x = city.x, y = city.y or p.y, z = city.z,
                })
                if pl_pos then
                    local d_pc = pad_hdist_universal(sc, pl_pos, {
                        x = city.x, y = city.y or p.y, z = city.z,
                    })
                    if d_pc and (not d_center or d_pc < d_center) then
                        d_center = d_pc
                    end
                end
            end
            local d = d_griff or math.huge
            if d_player and d_player < d then d = d_player end
            ranked[#ranked + 1] = {
                city = city, pad = p, hdist = d,
                d_griff = d_griff, d_player = d_player, d_center = d_center,
            }
        end
    end
    table.sort(ranked, function(a, b) return a.hdist < b.hdist end)
    if #ranked == 0 then
        log_line("CITY_SELECT_FAIL no_valid_pads")
        return false
    end

    local chosen, chosen_rank, skip_reason = nil, nil, nil
    for i, row in ipairs(ranked) do
        local near_pad = row.hdist < too_close
        local near_zone = row.d_center ~= nil and row.d_center < too_close
        local near_approach = row.hdist <= APPROACH_TRIGGER_M
        if near_pad or near_zone or near_approach then
            local reason = near_approach and "inside_approach"
                or (near_zone and "in_city_zone")
                or "too_close"
            log_line(string.format(
                "CITY_SKIP name=%s hdist=%.1f reason=%s threshold=%.0fm rank=%d",
                tostring(row.city.name), row.hdist, reason, too_close, i))
        else
            chosen, chosen_rank = row, i
            break
        end
    end
    if not chosen then
        -- Every pad is nearby: fly to the farthest so the trip still has length.
        chosen = ranked[#ranked]
        chosen_rank = #ranked
        skip_reason = "all_near_fallback_farthest"
        log_line(string.format(
            "CITY_SKIP_ALL near=%d threshold=%.0fm fallback=%s hdist=%.1f",
            #ranked, too_close, tostring(chosen.city.name), chosen.hdist))
    end

    local best, best_d = chosen.city, chosen.hdist
    local p = chosen.pad
    ctrl.city, ctrl.city_start_dist = best, best_d
    -- Pads are already universal. Converting them as if they were local
    -- pins the aim on the wrong town and a point below the griffin.
    ctrl.pad_u = Vector3f.new(p.x, p.y, p.z)
    local dist_bits = {}
    for i, row in ipairs(ranked) do
        dist_bits[#dist_bits + 1] = string.format(
            "%s=%.0f", tostring(row.city.name), row.hdist or -1)
    end
    log_line("CITY_DISTS " .. table.concat(dist_bits, " "))
    if not ctrl.pad_u then
        log_line("CITY_SELECT_FAIL universal_anchor")
        return false
    end
    -- Clearance from routes drives scenic waypoint altitude (v82). Final
    -- cruise_y is resolved at cruise begin (max of takeoff Y and clearance).
    local clearance = tonumber(cfg.cruise_clearance) or DEFAULT_CRUISE_CLEARANCE_M
    local y_cap = tonumber(cfg.cruise_y_cap) or DEFAULT_CRUISE_Y_CAP_M
    ctrl.cruise_clearance = clearance
    ctrl.cruise_y_cap = y_cap
    ctrl.cruise_floor_y = nil
    ctrl.cruise_y = pos.y
    ctrl.cruise_pad_offset_y = pos.y - p.y
    ctrl.cruise_level_locked = false
    ctrl.approach_agl = tonumber(cfg.approach_hover_agl) or 50.0
    log_line(string.format(
        "CITY_SELECTED name=%s hdist=%.1f rank=%d pad=(%.1f,%.1f,%.1f) padUniversal=true clearanceAim=true skipThreshold=%.0fm clearance=%.1f yCap=%.1f approachAGL=%.1f%s",
        tostring(best.name), best_d, chosen_rank, p.x, p.y, p.z, too_close,
        clearance, y_cap, ctrl.approach_agl,
        skip_reason and (" reason=" .. skip_reason) or ""))
    return true
end

local function get_act(chr)
    local n = ""
    pcall(function()
        if valid_chr(chr) then
            local am = chr:get_ActionManager()
            if am and am.Fsm then n = tostring(am.Fsm:getCurrentNodeName(0) or "") end
        end
    end)
    return n
end

local function is_takeoff_act(actn)
    if not actn or actn == "" then return false end
    return actn:find("TakeOff", 1, true) ~= nil
        or actn:find("Takeoff", 1, true) ~= nil
end

local function is_hover_terminal(actn)
    if not actn or actn == "" or is_takeoff_act(actn) then return false end
    return actn:find("HoverWait", 1, true) ~= nil
        or actn:find("HoverForward", 1, true) ~= nil
        or actn:find("PatrolToHover", 1, true) ~= nil
end

local function is_cruise_path_act(actn)
    if not actn or actn == "" then return false end
    -- Native soar: Ch253SoaringFlight. Waypoint / bank / air-path / obstacle
    -- hover are also healthy wild locomotion (do not PATH_REISSUE thrash).
    return actn:find("HoverForward", 1, true) ~= nil
        or actn:find("FlightPath", 1, true) ~= nil
        or actn:find("PatrolToHover", 1, true) ~= nil
        or actn:find("SoaringFlight", 1, true) ~= nil
        or actn:find("Ch253Soaring", 1, true) ~= nil
        or actn:find("Waypoint", 1, true) ~= nil
        or actn:find("BankFlight", 1, true) ~= nil
        or actn:find("Bank", 1, true) ~= nil
        or actn:find("AirPath", 1, true) ~= nil
        or actn:find("BattleFieldChange", 1, true) ~= nil
        or actn:find("HoverAvoid", 1, true) ~= nil
end

local function is_collision_stun_act(actn)
    if not actn or actn == "" then return false end
    return actn:find("BreakBalance", 1, true) ~= nil
        or actn:find("UniqueDamage", 1, true) ~= nil
        or actn:find("DamageRoot", 1, true) ~= nil
end

local function facing_xz(chr)
    return beak_xz(chr)
end

-- Unfreeze once. Forcing PlaySpeed, or enabling the motion player again
-- every second, restarts the body layer on its first frame. The wing layer
-- keeps cycling, so the wings flap and the body stays stiff.
local function wake_flight_motion(chr)
    pcall(function()
        local go = chr:get_GameObject()
        if go == nil then return end
        local td = sdk.find_type_definition("via.motion.Motion")
        if td == nil then return end
        local motion = go:call("getComponent(System.Type)", td:get_runtime_type())
        if motion ~= nil then
            pcall(function() motion:call("set_Freeze", false) end)
        end
    end)
end

local function heading_delta_deg(chr, tx, tz)
    local pos = chr:get_Transform():get_Position()
    local hx, hz = facing_xz(chr)
    local dx, dz = tx - pos.x, tz - pos.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.01 then return 0.0, 0.0 end
    dx, dz = dx / len, dz / len
    local dot = hx * dx + hz * dz
    if dot > 1.0 then dot = 1.0 elseif dot < -1.0 then dot = -1.0 end
    local ang = math.deg(math.acos(dot))
    local cross = hx * dz - hz * dx
    return ang, cross
end

local function resolve_cruise_clearance_y(ctrl, pos_y, pad)
    local clearance = ctrl.cruise_clearance or DEFAULT_CRUISE_CLEARANCE_M
    local y_cap = ctrl.cruise_y_cap or DEFAULT_CRUISE_Y_CAP_M
    local pad_y = pad and pad.y or pos_y
    local clearance_floor = math.max(clearance, pad_y + CLEARANCE_PAD_BONUS_M)
    local climb_extra = ctrl.obstacle_climb_extra or 0.0
    local y = math.max(pos_y, clearance_floor) + climb_extra
    if y > y_cap then y = y_cap end
    return y
end

-- Next short waypoint toward the city pad (or detour), not a long mountain lead.
local function next_scenic_waypoint_local(chr, ctrl, now)
    local destination, kind = path_destination_local(ctrl, now)
    if not destination then
        return soft_ahead_local(chr, ctrl, WAYPOINT_STEP_M), "ahead_wander"
    end
    local pos = chr:get_Transform():get_Position()
    local dx, dz = destination.x - pos.x, destination.z - pos.z
    local hdist = math.sqrt(dx * dx + dz * dz)
    if hdist <= WAYPOINT_ARRIVE_M or kind == "detour" then
        return destination, kind
    end
    local step = math.min(WAYPOINT_LEAD_MAX_M, math.max(WAYPOINT_LEAD_MIN_M,
        math.min(WAYPOINT_STEP_M, hdist * 0.45)))
    if hdist > step then
        return Vector3f.new(
            pos.x + dx / hdist * step,
            destination.y,
            pos.z + dz / hdist * step), "city_waypoint"
    end
    return destination, kind
end

local function wrap_sector_delta(d)
    if d > 64.0 then return d - 128.0 end
    if d < -64.0 then return d + 128.0 end
    return d
end

local function cruise_stabilizing(ctrl, now)
    return now < (ctrl.cruise_stabilize_until or 0.0)
end

local function using_soar_cruise(ctrl)
    return ctrl.flight_pack == FLIGHT_PACK.soar
end

local function using_scenic_cruise(ctrl)
    local pack = ctrl.flight_pack
    return pack == FLIGHT_PACK.waypoint
        or pack == FLIGHT_PACK.soar
        or pack == FLIGHT_PACK.air_path
        or pack == FLIGHT_PACK.bank_l
        or pack == FLIGHT_PACK.bank_r
end

local function log_act_trace(chr, ctrl, now)
    if ctrl.phase ~= PHASE.TAKEOFF and ctrl.phase ~= PHASE.CRUISE
        and ctrl.phase ~= PHASE.APPROACH then
        return
    end
    if now - (ctrl.act_trace_t or -999) < ACT_TRACE_INTERVAL then return end
    ctrl.act_trace_t = now
    local pack = ctrl.flight_pack
    log_line(string.format(
        "ACT_TRACE phase=%s act=%s mode=%s pack=%s assist=%s",
        tostring(ctrl.phase), get_act(chr), tostring(ctrl.flight_mode or "none"),
        pack and (pack:match("([^/\\]+)$") or pack) or "none",
        tostring(ctrl.path_assist_active == true)))
end

local function request_act(chr, act, ctrl, now)
    if not valid_chr(chr) or not act then return false end
    local current = get_act(chr)
    if current:find(act, 1, true) then return false end
    if ctrl and now and now - (ctrl.act_request_t or -999) < 1.0 then return false end
    local ok = pcall(function() chr:get_ActionManager():requestActionCore(0, act, 0) end)
    if ok and ctrl then ctrl.act_request_t = now end
    return ok
end

local exec_actinter_mth = nil
local flight_packs = {}
pcall(function()
    exec_actinter_mth = sdk.find_type_definition("app.AIBlackBoardExtensions")
        :get_method("setBBValuesToExecuteActInter(app.AIBlackBoardController, app.ActInterPackData, app.AITarget)")
end)

local function get_flight_pack(path)
    if flight_packs[path] ~= nil then return flight_packs[path] or nil end
    local pack = nil
    pcall(function()
        pack = sdk.create_userdata("app.ActInterPackData", path)
    end)
    flight_packs[path] = pack or false
    return pack
end

local function local_y_for_altitude(ctrl, pos_y, altitude_y)
    local current_altitude = ctrl.altitude_y or pos_y
    return altitude_y - (current_altitude - pos_y)
end

-- Wild FlightPathTraceTarget chases AITargetPosition.
-- v83: cruise uses smooth soar lead only (level Y). Soft city is a gentle
-- bias — never jumping scenic waypoints that thrash bank packs.
local function update_flight_target(chr, ctrl, now, force)
    local refresh = TARGET_UPDATE_SECS
    if ctrl.level_soft_aim and ctrl.phase == PHASE.CRUISE and not ctrl.native_roam then
        refresh = LEVEL_SOFT_AIM_REFRESH_SECS
    end
    if not force and now - (ctrl.flight_target_t or -999) < refresh then
        return ctrl.flight_target, false
    end
    local pad = pad_local(ctrl)
    local destination, target_kind
    if ctrl.native_roam and ctrl.phase == PHASE.CRUISE then
        -- The heading was chosen on the ground as a clear line. Keep flying
        -- that way instead of chasing whichever way the beak wandered.
        local p = chr:get_Transform():get_Position()
        local hx, hz = ctrl.clear_x, ctrl.clear_z
        if not hx then hx, hz = beak_xz(chr) end
        destination = Vector3f.new(
            p.x + hx * SOAR_AHEAD_LEAD_M, p.y, p.z + hz * SOAR_AHEAD_LEAD_M)
        target_kind = "free_ahead"
    elseif ctrl.phase == PHASE.CRUISE and ctrl.wall_aim and now < (ctrl.wall_escape_until or 0.0) then
        local a = ctrl.wall_aim
        destination = Vector3f.new(a.x, a.y, a.z)
        target_kind = "wall_escape"
    elseif ctrl.phase == PHASE.CRUISE then
        destination, target_kind = soft_soar_aim_local(
            chr, ctrl, ctrl.soar_handoff_lead_m or SOAR_AHEAD_LEAD_M)
    elseif ctrl.phase == PHASE.APPROACH then
        -- Near pad: soft scenic step is OK; still AITarget-only, no pack thrash.
        destination, target_kind = next_scenic_waypoint_local(chr, ctrl, now)
        if not destination then
            destination, target_kind = soft_soar_aim_local(chr, ctrl, SOAR_AHEAD_LEAD_M)
        end
    elseif ctrl.phase == PHASE.TAKEOFF then
        -- Short beak lead only. The city pad is hundreds of metres away and
        -- PatrolToHover sprints into it, which is the shoreline dive.
        local hx, hz = beak_xz(chr)
        local p = chr:get_Transform():get_Position()
        destination = Vector3f.new(
            p.x + hx * TAKEOFF_CLIMB_LEAD_M, p.y, p.z + hz * TAKEOFF_CLIMB_LEAD_M)
        target_kind = "takeoff_climb"
    else
        destination, target_kind = path_destination_local(ctrl, now)
        if not destination then
            destination = soft_ahead_local(chr, ctrl, SOAR_AHEAD_LEAD_M)
            target_kind = "ahead_wander"
        end
    end
    if not destination then return nil end
    local pos = chr:get_Transform():get_Position()
    local target_y
    if target_kind == "free_ahead" then
        -- Locked flight height. A rising or falling aim is what pitched the
        -- nose off the direction it is actually moving.
        local altitude = ctrl.altitude_y or pos.y
        local hold = ctrl.flight_level or altitude
        target_y = local_y_for_altitude(ctrl, pos.y, hold)
    elseif target_kind == "wall_escape" then
        target_y = destination.y
    elseif (ctrl.phase == PHASE.APPROACH or ctrl.phase == PHASE.LAND) and pad then
        target_y = pad.y + (ctrl.approach_agl or 50.0)
    elseif ctrl.phase == PHASE.TAKEOFF then
        local climb = (ctrl.lift_start_y or pos.y) + TAKEOFF_CLIMB_ABOVE_M
        target_y = math.max(pos.y + 35.0, climb)
    else
        -- Level cruise Y (+ optional soft detour climb). No warp.
        target_y = ctrl.cruise_y or resolve_cruise_clearance_y(ctrl, pos.y, pad)
        if ctrl.cruise_level_locked and ctrl.cruise_y and not ctrl.native_roam then
            target_y = ctrl.cruise_y + (ctrl.obstacle_climb_extra or 0.0)
            local y_cap = ctrl.cruise_y_cap or DEFAULT_CRUISE_Y_CAP_M
            if target_y > y_cap then target_y = y_cap end
            if ctrl.level_soft_aim and not ctrl.obstacle_repath then
                target_y = target_y - LEVEL_SOFT_AIM_BELOW_M
            end
            local altitude = ctrl.altitude_y or pos.y
            if not ctrl.obstacle_repath and altitude < (ctrl.cruise_y - 20.0) then
                target_y = altitude + 18.0
            end
            -- cruise_y is unwrapped. Local Y jumps by 128 at a cell boundary,
            -- so the aim has to be written in the current cell.
            target_y = local_y_for_altitude(ctrl, pos.y, target_y)
        end
    end

    local tx, tz = destination.x, destination.z
    local target = Vector3f.new(tx, target_y, tz)
    local sc = get_scene()
    if not sc or not sc.toUniversalPosition then return nil end
    if not ctrl.flight_target then
        pcall(function()
            ctrl.flight_target = sdk.create_instance("app.AITargetPosition", true):add_ref()
        end)
    end
    if ctrl.flight_target then
        local target_ok, target_err = pcall(function()
            ctrl.flight_target._Position = sc:toUniversalPosition(target)
        end)
        if not target_ok then
            log_line("TARGET_UPDATE_FAIL err=" .. tostring(target_err))
            return nil
        end
        ctrl.flight_target_t = now
        ctrl.flight_target_world = target
        ctrl.flight_target_kind = target_kind
        ctrl.target_written_since_telemetry = true
    end
    return ctrl.flight_target, ctrl.flight_target ~= nil
end

local function direct_start_flight_pack(chr, ctrl, pack, target, mode, pack_path)
    local store = ctrl.store
    if type(store) ~= "table" then return false, "no_store" end
    local active_path = "unknown"

    -- SkillMaker blocks unsolicited AI ActInter on pacified ride summons. This
    -- synchronous flag distinguishes the controller's own path request from
    -- combat/follow/shake-off requests caught by that hook.
    store._ride_allow_actinter = true
    local ok, err = pcall(function()
        local aibb = chr:get_AIBlackBoardController()
        if not aibb then error("no_aibb") end
        local dm = chr:get_AIDecisionMaker() and chr:get_AIDecisionMaker():get_DecisionModule()
        local execute = dm and dm._ExecuteActInter
        -- Do not synchronously force-end the current ActInter. The v50 freeze
        -- occurred directly after this transition, and force-ending while the
        -- takeoff action is completing can re-enter the AI executor. Writing
        -- the requested pack below is sufficient and is safe to repeat only
        -- at the rare recovery interval.
        exec_actinter_mth:call(nil, aibb, pack, target)
        if execute then
            execute:set_ActInterPackData(pack)
            execute:set_Target(target)
            local active_pack = execute:get_ActInterPackData()
            active_path = active_pack and active_pack:get_Path() or "nil"
        end
        aibb:set_ReqMainActInterPackData(pack)
    end)
    store._ride_allow_actinter = nil

    if not ok then return false, tostring(err) end
    local target_world = ctrl.flight_target_world
    log_line(string.format(
        "PATH_START mode=%s direct=true pack=%s active=%s target=(%.1f,%.1f,%.1f) targetSet=true allow_hook=true",
        tostring(mode), pack_path:match("([^/\\]+)$") or pack_path,
        tostring(active_path):match("([^/\\]+)$") or tostring(active_path),
        target_world and target_world.x or 0.0,
        target_world and target_world.y or 0.0,
        target_world and target_world.z or 0.0))
    return true
end

local function start_native_flight_mode(chr, ctrl, now, force, prefer)
    local approach = ctrl.phase == PHASE.APPROACH
    -- Retail directional flight is the soaring pack. HoverForward is a low
    -- hover flap and is what was pushing into walls.
    local pack_path = FLIGHT_PACK.soar
    local act = "Ch253SoaringFlight"
    local mode = approach and "city_approach_soar" or "city_cruise_soar"
    if prefer == "face" then
        -- Flies toward the point it is facing. SoaringFlight slides on the
        -- side axis, so the beak and the travel never match.
        pack_path = FLIGHT_PACK.waypoint
        act = "WaypointFlight"
        mode = "clear_face"
    elseif prefer == "air_path" then
        pack_path = FLIGHT_PACK.air_path
        act = "FlightPathTraceTarget"
        mode = "city_air_path"
    elseif prefer == "waypoint" and ALLOW_WAYPOINT_PACK_SWAP then
        pack_path = FLIGHT_PACK.waypoint
        act = "WaypointFlight"
        mode = approach and "city_approach" or "city_cruise"
    end
    if not force and ctrl.flight_mode and ctrl.flight_pack == pack_path then
        return true
    end

    local pack = get_flight_pack(pack_path)
    if (not pack) and prefer == "face" then
        pack_path = FLIGHT_PACK.soar
        act = "Ch253SoaringFlight"
        mode = "clear_face_soar"
        pack = get_flight_pack(pack_path)
    end
    if (not pack) and pack_path == FLIGHT_PACK.soar then
        pack_path = FLIGHT_PACK.waypoint
        act = "WaypointFlight"
        pack = get_flight_pack(pack_path)
        mode = "city_cruise_waypoint_fallback"
    end
    if (not pack) and pack_path ~= FLIGHT_PACK.air_path then
        pack_path = FLIGHT_PACK.air_path
        act = "FlightPathTraceTarget"
        pack = get_flight_pack(pack_path)
        mode = "city_air_path_fallback"
    end
    local target = update_flight_target(chr, ctrl, now, true)
    if not pack or not target or not exec_actinter_mth then
        log_line(string.format("PATH_START_FAIL mode=%s pack=%s target=%s exec=%s",
            mode, tostring(pack ~= nil), tostring(target ~= nil),
            tostring(exec_actinter_mth ~= nil)))
        return false
    end

    local ok, err = direct_start_flight_pack(chr, ctrl, pack, target, mode, pack_path)
    if ok then
        ctrl.flight_mode = mode
        ctrl.flight_pack = pack_path
        ctrl.flight_act = act
        ctrl.flight_zone = nil
        ctrl.flight_mode_t = now
        ctrl.banking = false
        ctrl.phase_act_recovered = false
        local pos = chr:get_Transform():get_Position()
        ctrl.speed_anchor_t = now
        ctrl.speed_anchor_pos = { x = pos.x, z = pos.z }
        local current = get_act(chr)
        local stiff_slide = prefer == "air_path" and current:find("Soaring", 1, true)
        if prefer == "face" or stiff_slide
            or (not current:find("Soaring", 1, true) and not current:find("FlightPath", 1, true)) then
            if not current:find(act, 1, true) then
                pcall(function()
                    chr:get_ActionManager():requestActionCore(0, act, 0)
                end)
            end
        end
        log_line(string.format("FLIGHT_MODE mode=%s pack=%s act=%s city=%s",
            mode, pack_path:match("([^/\\]+)$") or pack_path, act,
            tostring(ctrl.city and ctrl.city.name)))
    else
        log_line(string.format("PATH_START_FAIL mode=%s err=%s", mode, tostring(err)))
    end
    return ok
end

local function start_bank_flight(chr, ctrl, now, side, reason)
    -- v83: bank packs teleport / break blends. Yaw via soar AITarget lead only.
    if not ALLOW_BANK_PACKS then
        if now - (ctrl.bank_suppress_log_t or -999) >= 2.0 then
            ctrl.bank_suppress_log_t = now
            log_line("BANK_SUPPRESSED reason=" .. tostring(reason) .. " use=soar_aitarget_yaw")
        end
        return false
    end
    if now - (ctrl.bank_t or -999) < BANK_COOLDOWN_SECS then return false end
    local pack_path = (side == "left") and FLIGHT_PACK.bank_l or FLIGHT_PACK.bank_r
    local pack = get_flight_pack(pack_path)
    local target = update_flight_target(chr, ctrl, now, true)
    if not pack or not target or not exec_actinter_mth then return false end
    local mode = (side == "left") and "bank_l" or "bank_r"
    local ok, err = direct_start_flight_pack(chr, ctrl, pack, target, mode, pack_path)
    if not ok then
        log_line(string.format("BANK_FAIL side=%s err=%s", side, tostring(err)))
        return false
    end
    ctrl.flight_mode = mode
    ctrl.flight_pack = pack_path
    ctrl.flight_act = "BankFlight"
    ctrl.flight_mode_t = now
    ctrl.banking = true
    ctrl.bank_t = now
    ctrl.bank_until = now + BANK_HOLD_SECS
    ctrl.phase_act_recovered = false
    log_line(string.format(
        "BANK_START side=%s hold=%.2fs reason=%s pack=%s",
        side, BANK_HOLD_SECS, tostring(reason),
        pack_path:match("([^/\\]+)$") or pack_path))
    return true
end

-- Resume / keep stable soar (v83). Name kept for call-site compatibility.
local function resume_waypoint_cruise(chr, ctrl, now, reason)
    ctrl.banking = false
    ctrl.soar_use_ahead_lead = true
    ctrl.flight_mode = nil
    ctrl.cruise_stabilize_until = math.max(
        ctrl.cruise_stabilize_until or 0.0, now + 1.50)
    local ok = start_native_flight_mode(
        chr, ctrl, now, true, ctrl.cruise_trace and "air_path" or "soar")
    log_line(string.format(
        "SOAR_RESUME reason=%s ok=%s pack=%s",
        tostring(reason), tostring(ok),
        ctrl.flight_pack and (ctrl.flight_pack:match("([^/\\]+)$") or ctrl.flight_pack) or "none"))
    return ok
end

-- Park and the takeoff pack write still turn think off. Cruise turns it back on.
local function disable_native_think(chr, ctrl, now, reason)
    -- requestSkipThink stalls the motion update. On a seated griffin that
    -- looks like a freeze, and the next ActInter write then locks the game.
    local ok = pcall(function()
        local dm = chr:get_AIDecisionMaker()
        if dm and dm.set_Enabled then dm:set_Enabled(false) end
    end)
    if now - (ctrl.native_think_log_t or -999) >= 2.0 then
        ctrl.native_think_log_t = now
        log_line(string.format(
            "NATIVE_THINK enabled=false reason=%s ok=%s", tostring(reason), tostring(ok)))
    end
    return ok
end

local function enable_native_think(chr, ctrl, now, reason)
    -- Cruise calls this so the griffin's own patrol flight can run.
    local ok = pcall(function()
        local dm = chr:get_AIDecisionMaker()
        if dm and dm.set_Enabled then dm:set_Enabled(true) end
    end)
    if now - (ctrl.native_think_log_t or -999) >= 2.0 then
        ctrl.native_think_log_t = now
        log_line(string.format(
            "NATIVE_THINK enabled=%s reason=%s", tostring(ok), tostring(reason)))
    end
    return ok
end

local function seed_native_roam_pack(chr, ctrl, now, reason)
    -- One soft ActInter seed (soar preferred). After this, DecisionMaker / BB
    -- roam packs own the air — we do not PATH_REISSUE or retarget on a timer.
    local pack_path = FLIGHT_PACK.soar
    local mode = "native_roam_seed"
    local act = "FlightPathTraceTarget"
    local pack = get_flight_pack(pack_path)
    local target = update_flight_target(chr, ctrl, now, true)
    if not pack or not target or not exec_actinter_mth then
        pack_path = FLIGHT_PACK.waypoint
        pack = get_flight_pack(pack_path)
        mode = "native_roam_waypoint"
        act = "WaypointFlight"
    end
    if not pack or not target or not exec_actinter_mth then
        log_line(string.format(
            "NATIVE_ROAM_SEED_FAIL reason=%s pack=%s target=%s",
            tostring(reason), tostring(pack ~= nil), tostring(target ~= nil)))
        return false
    end
    local ok, err = direct_start_flight_pack(chr, ctrl, pack, target, mode, pack_path)
    if ok then
        ctrl.flight_mode = "native_roam"
        ctrl.flight_pack = pack_path
        ctrl.flight_act = act
        ctrl.flight_mode_t = now
        ctrl.native_roam_seed_t = now
        ctrl.phase_act_recovered = false
        local tw = ctrl.flight_target_world
        log_line(string.format(
            "NATIVE_ROAM_SEED reason=%s pack=%s act=%s softTarget=(%.1f,%.1f,%.1f) kind=%s city=%s",
            tostring(reason), pack_path:match("([^/\\]+)$") or pack_path, act,
            tw and tw.x or 0.0, tw and tw.y or 0.0, tw and tw.z or 0.0,
            tostring(ctrl.flight_target_kind or "none"),
            tostring(ctrl.city and ctrl.city.name or "none")))
    else
        log_line(string.format(
            "NATIVE_ROAM_SEED_FAIL reason=%s err=%s", tostring(reason), tostring(err)))
    end
    return ok
end

-- Refresh the city aim without restarting ActInter. Pack restarts during cruise
-- re-blend soar and look like flap spam / teleports.
local function retarget_city_path(chr, ctrl, now, reason)
    ctrl.flight_target_t = -999
    local target = update_flight_target(chr, ctrl, now, true)
    if target then
        pcall(function()
            local dm = chr:get_AIDecisionMaker() and chr:get_AIDecisionMaker():get_DecisionModule()
            local execute = dm and dm._ExecuteActInter
            if execute then execute:set_Target(target) end
            local aibb = chr:get_AIBlackBoardController()
            -- Also poke BB target if present (no pack rewrite).
            if aibb and target and aibb.set_AITarget then
                pcall(function() aibb:set_AITarget(target) end)
            end
        end)
    end
    log_line(string.format("PATH_RETARGET reason=%s targetSet=%s act=%s",
        tostring(reason), tostring(target ~= nil), get_act(chr)))
    return target ~= nil
end

local function start_flight_fallback(chr, ctrl, now, reason)
    -- v83: keep soar pack; raise clearance + soft retarget only (no pack thrash).
    ctrl.soar_fallback_used = true
    ctrl.obstacle_repath = true
    ctrl.obstacle_climb_extra = math.min(
        (ctrl.obstacle_climb_extra or 0.0) + OBSTACLE_CLIMB_STEP_M,
        OBSTACLE_CLIMB_MAX_EXTRA_M)
    local pad = pad_local(ctrl)
    local pos = chr:get_Transform():get_Position()
    ctrl.cruise_y = resolve_cruise_clearance_y(ctrl, pos.y, pad)
    ctrl.flight_target_t = -999
    local ok = retarget_city_path(chr, ctrl, now, "stall_" .. tostring(reason))
    if not using_soar_cruise(ctrl) then
        ok = resume_waypoint_cruise(chr, ctrl, now, "stall_restore_soar")
    end
    log_line(string.format(
        "FLIGHT_FALLBACK mode=soar_retarget climbExtra=%.1f cruiseY=%.1f ok=%s reason=%s",
        ctrl.obstacle_climb_extra or 0.0, ctrl.cruise_y or 0.0, tostring(ok),
        tostring(reason)))
    return ok
end

-- Wild ch253 keeps its climber-defense/combat brain even when the battle
-- relationship says Ally. Logs prove ThreatAir / FlightShakeOff / Gale /
-- AirSwoop / Attack01 fire after AIDecisionMaker handoff — never allow those.
local function is_violent_act(actn)
    if not actn or actn == "" then return false end
    return actn:find("ShakeOff") ~= nil or actn:find("Shake") ~= nil
        or actn:find("Threat") ~= nil or actn:find("Struggle") ~= nil
        or actn:find("ThrowClimber") ~= nil or actn:find("ClimberThrow") ~= nil
        or actn:find("Attack") ~= nil or actn:find("Battle") ~= nil
        or actn:find("Combat") ~= nil or actn:find("Roar") ~= nil
        or actn:find("Swoop") ~= nil or actn:find("Gale") ~= nil
        or actn:find("FlightAttack") ~= nil or actn:find("LandingPress") ~= nil
        or actn:find("Rampage") ~= nil or actn:find("Catch") ~= nil
end

local function force_safe_act(chr, ctrl, now, wanted)
    if now - (ctrl.safe_act_t or -999) < 0.15 then return false end
    ctrl.safe_act_t = now
    return pcall(function()
        chr:get_ActionManager():requestActionCore(0, wanted, 0)
    end)
end

-- Soft-cancel hostility: end combat ActInter without force-ending into
-- HoverWait (that thrash broke soar blends in v71). Scenic cruise reseeds soar.
local function cancel_violent_act(chr, ctrl, now, actn, reason)
    if not is_violent_act(actn) then return false end
    if now - (ctrl.violent_cancel_t or -999) < NATIVE_ROAM_VIOLENT_COOLDOWN then
        return false
    end
    ctrl.violent_cancel_t = now
    local end_ok = pcall(function()
        local dm = chr:get_AIDecisionMaker() and chr:get_AIDecisionMaker():get_DecisionModule()
        local ex = dm and dm._ExecuteActInter and dm._ExecuteActInter:get_Executor()
        if ex then
            -- Prefer gentle BB end; forceEnd only if still on a combat clip.
            pcall(function() ex:setBBActInterEnd() end)
            if is_violent_act(get_act(chr)) then
                pcall(function() ex:forceEndActionForState() end)
            end
        end
    end)
    local scenic = ctrl.phase == PHASE.CRUISE or ctrl.phase == PHASE.TAKEOFF
        or ctrl.phase == PHASE.APPROACH
    local safe = scenic and "FlightPathTraceTarget" or "HoverWait"
    local act_ok = false
    if scenic then
        -- Do not request HoverWait over live soar — caller reseeds PATH_START.
        act_ok = false
    else
        act_ok = force_safe_act(chr, ctrl, now, safe)
    end
    log_line(string.format(
        "CANCEL_VIOLENT act=%s reason=%s endOk=%s safe=%s actOk=%s soft=true ally=true",
        tostring(actn), tostring(reason), tostring(end_ok), safe, tostring(act_ok)))
    return true
end

-- Native AI can replace HoverWait/HoverForward with Locomotion.Fall less than a
-- second after takeoff.  The old 20-second FLY health check was too late: the
-- fall action knocked the rider off before recovery.  Keep the phase's flight
-- action authoritative while genuinely clung, with a short retry only while
-- the requested action has not taken.
local function guard_phase_act(chr, ctrl, now, wanted)
    local current = get_act(chr)
    if current:find(wanted, 1, true) then
        return
    end
    -- Do not treat every native transition as a failure. In particular, a
    -- benign HoverForward during lift must not trigger a HoverWait restart loop.
    local is_fall = current:find("Fall", 1, true) ~= nil
    local truly_bad = is_fall
        or (wanted ~= "HoverWait" and current:find("ShakeOff", 1, true) ~= nil)
        or (wanted ~= "HoverWait" and current:find("Shake", 1, true) ~= nil)
    if not truly_bad then return end
    -- One recovery request per phase is enough. Re-requesting a flight act
    -- against every Fall frame restarts its animation and creates a clip loop.
    if ctrl.phase_act_recovered then return end
    if now - (ctrl.phase_act_recover_t or -999) < PHASE_RECOVER_COOLDOWN_SECS then return end
    ctrl.phase_act_recover_t = now
    ctrl.phase_act_recovered = true
    local ok = pcall(function()
        chr:get_ActionManager():requestActionCore(0, wanted, 0)
    end)
    log_line(string.format("PHASE_ACT_RECOVER phase=%s from=%s to=%s ok=%s cooldown=%.2fs",
        tostring(ctrl.phase), tostring(current), wanted, tostring(ok),
        PHASE_RECOVER_COOLDOWN_SECS))
end

local function is_ride_store(store, chr)
    if type(store) ~= "table" then return false end
    if store.ride_inf_stamina or store._ride_freeflight then return true end
    local yes = false
    pcall(function()
        local sk = store.parent and store.parent.skill
        if sk and tostring(sk.name or ""):find("Rideable Griffon") then yes = true end
        if not yes and valid_chr(chr) then
            local name = chr:get_GameObject():get_Name() or ""
            if name:find("Rideable Griffon") then yes = true end
        end
    end)
    return yes
end

local function player_parented_to(chr, pl)
    local yes = false
    pcall(function()
        local parent = pl:get_Transform():get_Parent()
        local ct = chr:get_Transform()
        local cgo = ct:get_GameObject()
        local guard = 0
        while parent and guard < 8 do
            if parent == ct then yes = true; return end
            local pgo = parent.get_GameObject and parent:get_GameObject()
            if pgo and cgo and pgo == cgo then yes = true; return end
            parent = parent.get_Parent and parent:get_Parent() or nil
            guard = guard + 1
        end
    end)
    return yes
end

local function climber_world_pos(chr, pl)
    local result = nil
    pcall(function()
        local info = chr.ClimbersInfo
        local item = info and info._items and info._items[0]
        local sc = get_scene()
        if item and item.ClimbUniversalPosition and sc and sc.fromUniversalPosition then
            local p = sc:fromUniversalPosition(item.ClimbUniversalPosition)
            local pp = pl:get_Transform():get_Position()
            if p and (p - pp):length() < 4.0 then result = p end
        end
    end)
    return result
end

-- Returns only genuine current attachment evidence. Cached SkillMaker flags are
-- deliberately not inputs, preventing auto-mount and self-sustaining false cling.
local function detect_real_cling(chr)
    local pl = get_player()
    if not pl then return false, "no_player", nil end
    local cp = climber_world_pos(chr, pl)
    if cp then return true, "climber_info", cp end
    if player_parented_to(chr, pl) then
        return true, "parent", pl:get_Transform():get_Position()
    end
    local pan = get_act(pl)
    local dist = 999.0
    pcall(function()
        dist = (pl:get_Transform():get_Position() - chr:get_Transform():get_Position()):length()
    end)
    if dist < 12.0 and (pan:find("Climb") or pan:find("Grab") or pan:find("Cling")
        or pan:find("Hang") or pan:find("Wrestle") or pan:find("EmClimb")) then
        return true, "act+dist", pl:get_Transform():get_Position()
    end
    return false, "off", nil
end

local function compute_cling_local(chr, rider_pos)
    if not rider_pos then return nil end
    local out = nil
    pcall(function()
        local tr = chr:get_Transform()
        local origin = tr:get_Position()
        local d = rider_pos - origin
        local ax = tr:get_AxisX()
        local ay = tr:get_AxisY()
        local az = tr:get_AxisZ()
        -- This is an anatomical coordinate used only to classify where the
        -- rider is clinging: headward is positive, right is +AxisX. It must
        -- never be reused as a locomotion vector; native FlightPath/soaring
        -- locomotion owns actual forward travel.
        out = {
            fb = d.x * -az.x + d.y * -az.y + d.z * -az.z,
            lr = d.x * ax.x + d.y * ax.y + d.z * ax.z,
            ud = d.x * ay.x + d.y * ay.y + d.z * ay.z,
        }
        out.fb_steer = out.fb + SADDLE_FB_BIAS_M
    end)
    return out
end

local function classify_cling(local_pos, ctrl, now)
    if not local_pos then return "MID", "CENTER" end
    -- Separate enter/release thresholds prevent HEAD/MID and wing-edge chatter
    -- when the live cling point sits on a boundary.
    local vertical = (ctrl and ctrl.zone) or "MID"
    if vertical == "HEAD" and local_pos.fb_steer <= HEAD_FB_RELEASE_M then
        vertical = "HEAD"
    elseif vertical == "TAIL" and local_pos.fb_steer >= TAIL_FB_RELEASE_M then
        vertical = "TAIL"
    elseif local_pos.fb_steer <= HEAD_FB_THRESHOLD_M then
        vertical = "HEAD"
    elseif local_pos.fb_steer >= TAIL_FB_THRESHOLD_M then
        vertical = "TAIL"
    else
        vertical = "MID"
    end
    local lateral = (ctrl and ctrl.lateral) or "CENTER"
    if lateral == "LEFT" then
        if local_pos.lr >= WING_LR_THRESHOLD_M then
            lateral = "RIGHT"
            ctrl.lateral_release_t = nil
        elseif local_pos.lr <= -WING_LR_RELEASE_M then
            ctrl.lateral_release_t = nil
        else
            ctrl.lateral_release_t = ctrl.lateral_release_t or now
            if now - ctrl.lateral_release_t >= WING_RELEASE_GRACE_SECS then
                lateral = "CENTER"
                ctrl.lateral_release_t = nil
            end
        end
    elseif lateral == "RIGHT" then
        if local_pos.lr <= -WING_LR_THRESHOLD_M then
            lateral = "LEFT"
            ctrl.lateral_release_t = nil
        elseif local_pos.lr >= WING_LR_RELEASE_M then
            ctrl.lateral_release_t = nil
        else
            ctrl.lateral_release_t = ctrl.lateral_release_t or now
            if now - ctrl.lateral_release_t >= WING_RELEASE_GRACE_SECS then
                lateral = "CENTER"
                ctrl.lateral_release_t = nil
            end
        end
    elseif local_pos.lr <= -WING_LR_THRESHOLD_M then
        lateral = "LEFT"
        ctrl.lateral_release_t = nil
    elseif local_pos.lr >= WING_LR_THRESHOLD_M then
        lateral = "RIGHT"
        ctrl.lateral_release_t = nil
    end
    return vertical, lateral
end

local function set_zone(ctrl, zone, lateral, local_pos, now)
    local combined = zone .. "_" .. lateral
    local previous_zone = ctrl.zone
    if ctrl.combined_zone ~= combined then
        log_line(string.format("CLING_ZONE %s->%s",
            tostring(ctrl.combined_zone or "UNKNOWN"), combined))
        ctrl.combined_zone = combined
        ctrl.zone = zone
        ctrl.lateral = lateral
        if zone ~= previous_zone then
            ctrl.zone_changed_t = now
            if ctrl.chr then
                pcall(function()
                    local pos = ctrl.chr:get_Transform():get_Position()
                    local altitude = ctrl.altitude_y or pos.y
                    if zone == "HEAD" then
                        ctrl.climb_entry_altitude = altitude
                        ctrl.climb_last_altitude = altitude
                        ctrl.climb_last_t = now
                        ctrl.climb_safety_nudge_t = nil
                    elseif zone == "MID" then
                        ctrl.level_y = pos.y
                        ctrl.level_altitude = altitude
                        ctrl.climb_entry_altitude = nil
                        ctrl.climb_last_altitude = nil
                        ctrl.climb_last_t = nil
                    end
                end)
            end
        end
    end
    ctrl.local_pos = local_pos
end

local function log_cling_position(ctrl, now)
    local airborne = ctrl.phase == PHASE.CRUISE or ctrl.phase == PHASE.APPROACH
        or ctrl.phase == PHASE.LAND
    local interval = airborne and CRUISE_LOG_INTERVAL or CLING_POS_LOG_INTERVAL
    if now - (ctrl.cling_pos_log_t or -999) < interval then return end
    ctrl.cling_pos_log_t = now
    local p = ctrl.local_pos
    if p then
        log_line(string.format(
            "CLING_POS local=(fb=%.2f,lr=%.2f,ud=%.2f) biasedFB=%.2f zone=%s lateral=%s",
            p.fb, p.lr, p.ud, p.fb_steer, ctrl.zone or "MID", ctrl.lateral or "CENTER"))
    else
        log_line("CLING_POS local=(unknown) biasedFB=0.00 zone=MID lateral=CENTER")
    end
end

local function max_stamina()
    pcall(function()
        local pl = get_player()
        local mgr = pl and pl:get_StaminaManager()
        if not mgr then return end
        local maxv = mgr["<MaxAmount>k__BackingField"]
            or mgr["<MaxStamina>k__BackingField"] or 1000.0
        mgr["<RemainingAmount>k__BackingField"] = maxv
    end)
end

-- Empty threat/hate while riding: player + ranking wipe when APIs exist.
local function wipe_hate_and_threat(chr)
    pcall(function()
        local hs = chr:get_HateSystem()
        local pl = get_player()
        if hs then
            if pl then
                pcall(function() if hs.removeHate then hs:removeHate(pl) end end)
                pcall(function() if hs.setHate then hs:setHate(pl, 0.0) end end)
            end
            pcall(function() if hs.clearHate then hs:clearHate() end end)
            pcall(function() if hs.clearAllHate then hs:clearAllHate() end end)
            pcall(function() if hs.resetHate then hs:resetHate() end end)
            pcall(function() if hs.removeAllHate then hs:removeAllHate() end end)
            -- Drain ranking / enmity list entries if present.
            local ranking = hs._Ranking
            if ranking then
                local count = nil
                pcall(function()
                    if ranking.get_Count then count = ranking:get_Count()
                    elseif ranking.get_size then count = ranking:get_size() end
                end)
                if type(count) == "number" and count > 0 then
                    for i = count - 1, 0, -1 do
                        pcall(function()
                            local entry = ranking[i]
                            local target = entry
                                and (entry._Character
                                    or entry["<Character>k__BackingField"]
                                    or entry.Character)
                            if target and hs.removeHate then hs:removeHate(target) end
                            if hs.setHate and target then hs:setHate(target, 0.0) end
                        end)
                    end
                end
            end
        end
        local hit = chr:get_Hit()
        if hit then hit["<AttackRate>k__BackingField"] = 0.0 end
        local ch2 = chr.EnemyCtrl and chr.EnemyCtrl.Ch2
        local t_ctrl = ch2 and ch2._TargetController
        if t_ctrl then
            pcall(function()
                if t_ctrl._ManualPalyerTarget then t_ctrl:changeTarget() end
            end)
            pcall(function()
                if t_ctrl.clearTarget then t_ctrl:clearTarget() end
            end)
            pcall(function()
                if t_ctrl.resetTarget then t_ctrl:resetTarget() end
            end)
            pcall(function()
                local arr = t_ctrl._TargetArray
                if arr and arr.get_Count then
                    local n = arr:get_Count()
                    for i = 0, n - 1 do
                        local t = arr[i]
                        local tchr = t and t["<Character>k__BackingField"]
                        if tchr and hs and hs.removeHate then hs:removeHate(tchr) end
                    end
                end
            end)
        end
    end)
end

local function pacify(chr, store, ctrl, now, actn)
    store.do_no_friendlyfire = true
    store.ride_inf_stamina = true
    store.hostile_to_all = false
    store.summon_behavior = nil
    store.following = nil
    -- Flight phases keep the ActInter gate + ActionManager block in SkillMaker.
    local in_flight = ctrl.phase == PHASE.TAKEOFF or ctrl.phase == PHASE.CRUISE
        or ctrl.phase == PHASE.APPROACH or ctrl.phase == PHASE.LAND
        or ctrl.native_roam == true
    local riding = ctrl.real_cling == true or in_flight
    if in_flight then
        store._ride_scenic = true
        if not ctrl.native_roam then
            store._ride_native_roam = nil
        end
    end

    if riding and now - (ctrl.pacify_maintenance_t or -999) >= PACIFY_INTERVAL then
        ctrl.pacify_maintenance_t = now
        wipe_hate_and_threat(chr)
        if (in_flight or ctrl.real_cling) and now - (ctrl.pacify_flight_log_t or -999) >= 2.0 then
            ctrl.pacify_flight_log_t = now
            log_line(string.format(
                "PACIFY_ACTIVE near=flight climb_attempt=false cling=%s hate=empty ally=true attackRate=0 act=%s phase=%s native_roam=false",
                tostring(ctrl.real_cling == true), tostring(actn),
                tostring(ctrl.phase)))
        end
    end

    -- Hate is cleared while seated. Do not force-end the action executor:
    -- that call is what locked the game on the patrol-takeoff handoff.
    local preflight = ctrl.phase == PHASE.IDLE or ctrl.phase == PHASE.CLING_WAIT
    if preflight and now - (ctrl.ai_clear_t or -999) >= PREFLIGHT_AI_CLEAR_SECS then
        ctrl.ai_clear_t = now
        wipe_hate_and_threat(chr)
    end

    if in_flight and not ctrl.native_roam then
        if cancel_violent_act(chr, ctrl, now, actn, "flight_pacify") then
            if ctrl.phase == PHASE.CRUISE or ctrl.phase == PHASE.APPROACH then
                if now - (ctrl.flight_mode_t or -999) >= 2.5 then
                    ctrl.flight_mode = nil
                    start_native_flight_mode(chr, ctrl, now, true, "soar")
                end
            end
        end
    end

    -- Hover and Fly holds keep the griffin in the air. Replacing them with
    -- SitLoop during the grab is the drop before takeoff. Only shake-off,
    -- attacks, and an actual fall get pulled back.
    local ejecting = preflight and (is_violent_act(actn) or actn:find("Fall", 1, true) ~= nil)
        and now - (ctrl.phase_t or now) >= 2.0
    if ejecting then
        local airborne = actn:find("Fly", 1, true) or actn:find("Hover", 1, true)
        local stable_act = (airborne and ctrl.phase ~= PHASE.IDLE) and "HoverWait" or "Ch253000_SitLoop"
        force_safe_act(chr, ctrl, now, stable_act)
        if now - (ctrl.pacify_log_t or -999) > 0.5 then
            ctrl.pacify_log_t = now
            log_line("CANCEL_EJECT ridden act=" .. tostring(actn)
                .. " stable=" .. stable_act)
        end
    end
end

local function enter_idle(store, ctrl, now, reason)
    ctrl.phase = PHASE.IDLE
    ctrl.phase_t = now
    ctrl.real_cling = false
    ctrl.cling_started_t = nil
    ctrl.lost_t = nil
    ctrl.local_pos = nil
    ctrl.zone = "MID"
    ctrl.lateral = "CENTER"
    ctrl.combined_zone = nil
    ctrl.motion_t = now
    ctrl.city = nil
    ctrl.pad_u = nil
    ctrl.cruise_y = nil
    ctrl.cruise_floor_y = nil
    ctrl.cruise_y_cap = nil
    ctrl.cruise_pad_offset_y = nil
    ctrl.cruise_level_locked = false
    ctrl.level_soft_aim = false
    ctrl.level_soft_aim_t = nil
    ctrl.level_soft_log_t = nil
    ctrl.level_rise_against_t = nil
    ctrl.level_rise_prev_alt = nil
    ctrl.level_clamp_t = nil
    ctrl.soar_fallback_used = false
    ctrl.best_hdist = nil
    ctrl.overshoot_t = nil
    ctrl.approach_close_t = nil
    ctrl.flight_mode = nil
    ctrl.flight_pack = nil
    ctrl.flight_act = nil
    ctrl.flight_zone = nil
    ctrl.flight_target = nil
    ctrl.flight_target_world = nil
    ctrl.target_written_since_telemetry = false
    ctrl.flight_heading_x = nil
    ctrl.flight_heading_z = nil
    ctrl.heading_deg = nil
    ctrl.turn_rate_deg = 0.0
    ctrl.body_yaw_deg = nil
    ctrl.yaw_assist_written_since_telemetry = false
    ctrl.lateral_release_t = nil
    ctrl.speed_anchor_t = nil
    ctrl.speed_anchor_pos = nil
    ctrl.flight_xz_speed = 0.0
    ctrl.fallback_t = nil
    ctrl.obstacle_anchor_t = nil
    ctrl.obstacle_anchor_hdist = nil
    ctrl.obstacle_anchor_pos = nil
    ctrl.obstacle_bump_t = nil
    ctrl.obstacle_bumps = 0
    ctrl.obstacle_cap_logged = false
    ctrl.recovery_y_offset = nil
    ctrl.recovery_y_until = nil
    ctrl.detour_u = nil
    ctrl.detour_until = nil
    ctrl.detour_reaim_pending = nil
    ctrl.detour_count = 0
    ctrl.path_assist_active = false
    ctrl.path_assist_t = nil
    ctrl.altitude_lock_t = nil
    ctrl.last_pos = nil
    ctrl.altitude_y = nil
    ctrl.level_altitude = nil
    ctrl.min_altitude = nil
    ctrl.max_altitude = nil
    ctrl.climb_entry_altitude = nil
    ctrl.climb_last_altitude = nil
    ctrl.climb_last_t = nil
    ctrl.climb_safety_nudge_t = nil
    ctrl.sit_lock = true
    ctrl.native_roam = false
    ctrl.native_roam_seed_t = nil
    store._ride_scenic = false
    store._ride_freeflight = false
    store._ride_native_roam = nil
    store._ride_flight_done = false
    store._ride_cmd_pin = store._ride_cmd_pin or { ride = true }
    store.summon_behavior = nil
    store.following = nil
    store.command_coords = store._ride_cmd_pin
    if valid_chr(ctrl.chr) then request_act(ctrl.chr, "Ch253000_SitLoop", ctrl, now) end
    log_line("PHASE_IDLE reason=" .. tostring(reason))
end

function grab_hold_act(actn)
    actn = actn or ""
    if actn:find("Fly", 1, true) or actn:find("Hover", 1, true) or actn:find("Fall", 1, true)
        or actn:find("TakeOff", 1, true) or actn:find("Takeoff", 1, true) then
        return "HoverWait"
    end
    return "Ch253000_SitLoop"
end

function hold_grab_altitude(chr, ctrl, now)
    local hold_y = ctrl.cling_hold_y
    if not hold_y then return end
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    if not pos or pos.y >= hold_y - 1.25 then return end
    if now - (ctrl.cling_hold_t or -999) < 0.12 then return end
    ctrl.cling_hold_t = now
    local ok = pcall(function()
        tr:set_Position(Vector3f.new(pos.x, hold_y, pos.z))
    end)
    if ok then
        log_line(string.format("GRAB_HOLD y=%.1f from=%.1f", hold_y, pos.y))
    end
end

local function start_cling_wait(ctrl, now)
    ctrl.phase = PHASE.CLING_WAIT
    ctrl.phase_t = now
    ctrl.cling_started_t = now
    ctrl.lost_t = nil
    ctrl.sit_lock = true
    local actn = valid_chr(ctrl.chr) and get_act(ctrl.chr) or ""
    local hold = grab_hold_act(actn)
    pcall(function()
        ctrl.cling_hold_y = ctrl.chr:get_Transform():get_Position().y
    end)
    if hold == "HoverWait" or not actn:find("SitLoop", 1, true) then
        force_safe_act(ctrl.chr, ctrl, now, hold)
    end
    log_line(string.format("PHASE_CLING_WAIT required=%.1fs hold=%s y=%.1f",
        CLING_WAIT_SECS, hold, ctrl.cling_hold_y or -999))
end

local function start_takeoff_pack(chr, ctrl, now, pack_path, mode, act_name)
    local pack = get_flight_pack(pack_path)
    local target = update_flight_target(chr, ctrl, now, true)
    if not pack or not target or not exec_actinter_mth then
        log_line(string.format("TAKEOFF_PACK_FAIL mode=%s pack=%s target=%s",
            tostring(mode), tostring(pack ~= nil), tostring(target ~= nil)))
        return false
    end
    local ok, err = direct_start_flight_pack(chr, ctrl, pack, target, mode, pack_path)
    -- Avoid re-requesting an act that is already live — that restarts the clip.
    if act_name then
        local current = get_act(chr)
        if not current:find(act_name, 1, true) then
            pcall(function()
                chr:get_ActionManager():requestActionCore(0, act_name, 0)
            end)
            ctrl.act_request_t = now
        end
    end
    if ok then
        ctrl.flight_mode = mode
        ctrl.flight_pack = pack_path
        ctrl.flight_act = act_name or mode
        ctrl.flight_mode_t = now
        ctrl.phase_act_recovered = false
    else
        log_line(string.format("TAKEOFF_PACK_FAIL mode=%s err=%s", mode, tostring(err)))
    end
    return ok
end

local function start_takeoff(chr, store, ctrl, now)
    local pos = chr:get_Transform():get_Position()
    -- City pads are not a destination. After the hover hold, the griffin's
    -- own decision maker picks the flight the game already has for it.
    ctrl.city = nil
    ctrl.pad_u = nil
    ctrl.phase = PHASE.TAKEOFF
    ctrl.phase_t = now
    ctrl.takeoff_stage = "patrol_takeoff"
    ctrl.to_hover_started = false
    ctrl.to_hover_t = nil
    ctrl.soar_use_ahead_lead = false
    ctrl.soar_ahead_until = nil
    ctrl.lift_start_y = pos.y
    ctrl.altitude_y = pos.y
    ctrl.lift_start_altitude = pos.y
    ctrl.motion_t = now
    ctrl.tele_t = now
    ctrl.tele_prev = { x = pos.x, y = pos.y, z = pos.z }
    ctrl.last_pos = { x = pos.x, y = pos.y, z = pos.z }
    ctrl.sit_lock = false
    ctrl.native_roam = false
    ctrl.phase_act_recover_t = now
    ctrl.phase_act_recovered = false
    store._ride_scenic = true
    store._ride_freeflight = false
    store._ride_native_roam = nil
    store.do_no_friendlyfire = true
    store.ride_inf_stamina = true
    store.hostile_to_all = false
    store.summon_behavior = nil
    store.following = nil
    store._ride_cmd_pin = store._ride_cmd_pin or { scenic_soar = true }
    store.command_coords = store._ride_cmd_pin
    -- Native seated wild chain: patrol takeoff → patrol-to-hover hold →
    -- stable soar cruise. No set_Position. The action write has to land
    -- while the decision maker is still enabled; disabling it first is the
    -- handoff that locked the game.
    enable_native_think(chr, ctrl, now, "takeoff_begin")
    wipe_hate_and_threat(chr)
    local pack_ok = start_takeoff_pack(
        chr, ctrl, now, FLIGHT_PACK.takeoff, "patrol_takeoff", "Ch253000_PatrolTakeOff")
    log_line(string.format(
        "NATIVE_TAKEOFF act=Ch253000_PatrolTakeOff pack=ch253000patroltakeoff.user ok=%s cityRoute=off next=hover_hold_then_native_flight",
        tostring(pack_ok)))
    log_line(string.format(
        "PHASE_TAKEOFF startY=%.1f stage=patrol_takeoff duration=%.1fs hoverHold=%.1fs native=true no_set_pos=true next=stable_soar",
        pos.y, NATIVE_LIFT_SECS, HOVER_HOLD_SECS))
    disable_native_think(chr, ctrl, now, "takeoff_pack_live")
end

local function start_cruise(chr, ctrl, now)
    local store = ctrl.store
    local pos = chr:get_Transform():get_Position()
    ctrl.phase = PHASE.CRUISE
    ctrl.phase_t = now
    ctrl.motion_t = now
    ctrl.phase_act_recover_t = now
    ctrl.phase_act_recovered = false
    -- v84: the game's decision maker owns the air. No city aim.
    ctrl.native_roam = true
    ctrl.flight_mode = nil
    ctrl.flight_zone = nil
    ctrl.flight_mode_t = now
    ctrl.flight_target_t = -999
    ctrl.target_written_since_telemetry = false
    ctrl.yaw_assist_written_since_telemetry = false
    ctrl.speed_anchor_t = now
    ctrl.speed_anchor_pos = { x = pos.x, z = pos.z }
    ctrl.flight_xz_speed = 0.0
    ctrl.fallback_t = nil
    ctrl.soar_fallback_used = false
    ctrl.obstacle_anchor_t = nil
    ctrl.obstacle_anchor_hdist = nil
    ctrl.obstacle_anchor_pos = nil
    ctrl.obstacle_bumps = 0
    ctrl.obstacle_climb_extra = 0.0
    ctrl.obstacle_repath = false
    ctrl.detour_u = nil
    ctrl.detour_until = nil
    ctrl.detour_reaim_pending = nil
    ctrl.path_assist_active = false
    ctrl.banking = false
    ctrl.bank_until = nil
    ctrl.city = nil
    ctrl.pad_u = nil
    -- A takeoff that is still within 20 m of the summon has not climbed.
    -- Hold the climb height. Once it is already up, stay level.
    local start_y = ctrl.lift_start_y or pos.y
    local altitude = ctrl.altitude_y or pos.y
    if altitude < start_y + 20.0 then
        ctrl.flight_level = start_y + 28.0
    else
        ctrl.flight_level = altitude
    end
    ctrl.cruise_y = ctrl.flight_level
    ctrl.cruise_level_locked = false
    ctrl.level_soft_aim = false
    ctrl.level_rise_against_t = nil
    ctrl.level_rise_prev_alt = nil
    ctrl.cruise_stabilize_until = now + CRUISE_STABILIZE_SECS
    ctrl.altitude_y = ctrl.altitude_y or pos.y
    ctrl.last_pos = { x = pos.x, y = pos.y, z = pos.z }
    -- Stable soar lead for entire cruise (no timed waypoint handoff).
    ctrl.soar_use_ahead_lead = true
    ctrl.soar_handoff_lead_m = SOAR_AHEAD_LEAD_M
    ctrl.soar_ahead_until = nil
    begin_fall_grace(FALL_GRACE_SECS, "cruise_begin")

    if type(store) == "table" then
        -- command_coords stays pinned so SkillMaker does not follow or force a land.
        store._ride_native_roam = true
        store._ride_scenic = true
        store._ride_freeflight = false
        store.do_no_friendlyfire = true
        store.ride_inf_stamina = true
        store.hostile_to_all = false
        store.summon_behavior = nil
        store.following = nil
        store._ride_cmd_pin = store._ride_cmd_pin or { scenic_soar = true }
        store.command_coords = store._ride_cmd_pin
    end

    wipe_hate_and_threat(chr)
    wake_flight_motion(chr)
    -- The pack write has to land while think is on. Leaving it on is what
    -- lets the climber brain start Attack at the rider, so it goes back off.
    enable_native_think(chr, ctrl, now, "freeflight_seed")
    local ok = start_native_flight_mode(chr, ctrl, now, true, "face")
    disable_native_think(chr, ctrl, now, "ride_freeflight")
    log_line(string.format(
        "FREE_FLIGHT_BEGIN currentY=%.1f holdY=%.1f act=%s seedOk=%s director=soar_ahead cityRoute=off decisionMaker=false combat=off",
        pos.y, ctrl.cruise_y or pos.y, get_act(chr), tostring(ok)))
    log_line(string.format(
        "PHASE_CRUISE city=none currentY=%.1f locked=false director=free_flight pack=soar",
        pos.y))
end

local function start_approach(chr, ctrl, now, reason)
    ctrl.phase = PHASE.APPROACH
    ctrl.phase_t = now
    ctrl.motion_t = now
    ctrl.approach_hover_started = false
    begin_fall_grace(FALL_GRACE_SECS, "approach")
    -- Keep the live soar pack; only retarget down toward approach AGL. Pack
    -- restart here was a common anim-glitch source.
    local ok = retarget_city_path(chr, ctrl, now, "approach_retarget")
    log_line(string.format(
        "PHASE_APPROACH reason=%s hoverAGL=%.1f retarget=%s keepPack=true",
        tostring(reason), ctrl.approach_agl or 50.0, tostring(ok)))
end

local function start_land(chr, ctrl, now)
    ctrl.phase = PHASE.LAND
    ctrl.phase_t = now
    ctrl.motion_t = now
    ctrl.land_stage_t = now
    begin_fall_grace(FALL_GRACE_SECS, "soft_land")
    -- Wild land chain: ch253com_hovertolanding → FSM Ch253HoverToLanding,
    -- then FlightCommon hoverlanding / patrol land sit. Soft pad assist only.
    local land_ok = start_takeoff_pack(
        chr, ctrl, now, FLIGHT_PACK.hover_to_land, "hover_to_land", "HoverWait")
    if not land_ok then
        land_ok = start_takeoff_pack(
            chr, ctrl, now, FLIGHT_PACK.land, "hover_landing", "HoverWait")
    end
    if not land_ok then
        request_act(chr, "HoverWait", ctrl, now)
    end
    local pad = pad_local(ctrl)
    log_line(string.format(
        "PHASE_LAND pack=ch253com_hovertolanding.user ok=%s soft_assist=true pad=(%.1f,%.1f,%.1f)",
        tostring(land_ok), pad and pad.x or 0.0, pad and pad.y or 0.0,
        pad and pad.z or 0.0))
end

local function finish_trip(chr, store, ctrl, now)
    ctrl.phase = PHASE.DONE
    ctrl.phase_t = now
    ctrl.sit_lock = true
    ctrl.native_roam = false
    store._ride_flight_done = true
    store._ride_scenic = false
    store._ride_native_roam = nil
    store._ride_climbing = true
    store.player_climbing = true
    begin_fall_grace(FALL_GRACE_SECS, "grounded_lock")
    -- Prefer native patrol land sit; SitLoop is the stable idle after touchdown.
    local sit_ok = start_takeoff_pack(
        chr, ctrl, now, FLIGHT_PACK.patrol_land, "patrol_land", "Ch253000_SitLoop")
    if not sit_ok then
        request_act(chr, "Ch253000_SitLoop", ctrl, now)
    end
    log_line(string.format(
        "PHASE_DONE city=%s grounded=true patrolLand=%s lock=%.1fs fallGrace=%.1fs",
        tostring(ctrl.city and ctrl.city.name), tostring(sit_ok),
        LANDED_LOCK_SECS, FALL_GRACE_SECS))
end

local function adjust_sector_bounds(ctrl, pos)
    local prev = ctrl.last_pos
    if prev then
        local dy = pos.y - prev.y
        -- World sectors wrap local Y every 128 m. Track an unwrapped altitude
        -- so the ceiling and level lock cannot reset at a boundary.
        if dy > 64.0 then dy = dy - 128.0
        elseif dy < -64.0 then dy = dy + 128.0 end
        ctrl.altitude_y = (ctrl.altitude_y or prev.y) + dy
    else
        ctrl.altitude_y = ctrl.altitude_y or pos.y
    end
    ctrl.last_pos = { x = pos.x, y = pos.y, z = pos.z }
end

local function apply_native_roam(chr, store, ctrl, now)
    -- v81: DecisionMaker roam retired (land/knock-off). Cruise uses apply_city_path.
    ctrl.native_roam = false
    if type(store) == "table" then store._ride_native_roam = nil end
    disable_native_think(chr, ctrl, now, "native_roam_retired")
end

local function hold_above_lift_floor(chr, ctrl, now)
    -- Shoreline takeoff can still dip. Pin Y only after a real drop so a
    -- normal climb is left alone, and only through the first seconds of soar.
    if ctrl.phase ~= PHASE.TAKEOFF and ctrl.phase ~= PHASE.CRUISE then return end
    if ctrl.phase == PHASE.CRUISE and now - (ctrl.phase_t or now) > 4.0 then return end
    local start_y = ctrl.lift_start_y
    if not start_y then return end
    local floor_y = start_y - LIFT_FLOOR_DROP_M
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    if not pos or pos.y >= floor_y then return end
    if now - (ctrl.lift_floor_t or -999) < 0.12 then return end
    ctrl.lift_floor_t = now
    local ok = pcall(function()
        tr:set_Position(Vector3f.new(pos.x, floor_y, pos.z))
    end)
    if ok then
        ctrl.altitude_y = floor_y
        ctrl.last_pos = { x = pos.x, y = floor_y, z = pos.z }
        log_line(string.format(
            "LIFT_FLOOR holdY=%.1f fromY=%.1f startY=%.1f phase=%s",
            floor_y, pos.y, start_y, tostring(ctrl.phase)))
    end
end

function obstacle_distance(from, to)
    if not (sm32 and sm32.ray_cast and sm32.ray_point) then return nil end
    -- Camera line casts on this build hit layers 21, 25 and 31. Layer 0
    -- with a full mask comes back empty, which is why every direction
    -- looked clear.
    local function scan(layers)
        for li = 1, #layers do
            local layer = layers[li]
            local n = 0
            local ok = pcall(function()
                n = sm32.ray_cast(from, to, layer, 0) or 0
            end)
            if ok and n > 0 then
                local best = nil
                for i = 0, math.min(n, 6) - 1 do
                    local p = nil
                    pcall(function() p = sm32.ray_point(i) end)
                    if p then
                        local dx, dy, dz = p.x - from.x, p.y - from.y, p.z - from.z
                        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                        if d > 6.0 and (not best or d < best) then best = d end
                    end
                end
                if best then
                    CLEAR_LAYER = layer
                    return best
                end
            end
        end
        return nil
    end
    if CLEAR_LAYER then
        local dist = scan({ CLEAR_LAYER })
        if dist then return dist end
        CLEAR_LAYER = nil
    end
    return scan({ 21, 25, 31, 0 })
end

function pick_clear_heading(chr)
    local pos = chr:get_Transform():get_Position()
    local hx, hz = beak_xz(chr)
    local best_score, best_x, best_z, hits = -1.0, hx, hz, 0
    for i = 0, 7 do
        local ang = i * (math.pi / 4.0)
        local dx = hx * math.cos(ang) - hz * math.sin(ang)
        local dz = hx * math.sin(ang) + hz * math.cos(ang)
        local score = 70.0
        for _, up in ipairs({ 4.0, 14.0 }) do
            local from = Vector3f.new(pos.x, pos.y + up, pos.z)
            local to = Vector3f.new(pos.x + dx * 70.0, pos.y + up, pos.z + dz * 70.0)
            local dist = obstacle_distance(from, to)
            if dist then
                hits = hits + 1
                if dist < score then score = dist end
            end
        end
        if i == 0 then score = score + 10.0 end
        if score > best_score then
            best_score, best_x, best_z = score, dx, dz
        end
    end
    return best_x, best_z, best_score, hits
end

function yaw_nose_toward(chr, ctrl, now, dx, dz, rate)
    local tr = chr:get_Transform()
    local nx, nz = axis_world(tr, ctrl.mesh_nose or "+Z")
    local nlen = math.sqrt(nx * nx + nz * nz)
    if nlen < 0.05 then return false end
    nx, nz = nx / nlen, nz / nlen
    local dot = nx * dx + nz * dz
    if dot > 0.96 then return true end
    local cross = nx * dz - nz * dx
    local ang = math.atan(cross, dot)
    local dt = now - (ctrl.yaw_t or now)
    if dt <= 0 or dt > 0.4 then dt = 0.05 end
    ctrl.yaw_t = now
    local cap = (rate or 1.2) * dt
    if ang > cap then ang = cap elseif ang < -cap then ang = -cap end
    local ok = pcall(function()
        local e = tr:get_EulerAngle()
        tr:set_EulerAngle(Vector3f.new(e.x, e.y + ang, e.z))
    end)
    if ok and now - (ctrl.yaw_log_t or -999) >= 1.0 then
        ctrl.yaw_log_t = now
        log_line(string.format("CLEAR_YAW dot=%.2f step=%.3f", dot, ang))
    end
    return false
end

local function apply_lift(chr, ctrl, now)
    -- PatrolTakeOff root motion climbs. PatrolToHover is not started: with a
    -- distant pad it lunges forward and down into the water.
    hold_above_lift_floor(chr, ctrl, now)
    adjust_sector_bounds(ctrl, chr:get_Transform():get_Position())
    update_flight_target(chr, ctrl, now, false)
    local elapsed = now - ctrl.phase_t
    local actn = get_act(chr)
    local stage = ctrl.takeoff_stage or "patrol_takeoff"

    -- Stage 1: let PatrolTakeOff finish into HoverWait, then hold that hover.
    if stage == "patrol_takeoff" then
        local ready = (elapsed >= TAKEOFF_TO_HOVER_SECS and not is_takeoff_act(actn))
            or elapsed >= NATIVE_LIFT_SECS
        if not ready then return end
        ctrl.takeoff_stage = "hover_hold"
        ctrl.to_hover_started = true
        ctrl.to_hover_t = now
        ctrl.flight_target_t = -999
        update_flight_target(chr, ctrl, now, true)
        log_line(string.format(
            "TAKEOFF_HOVER_HOLD skip=patrol_to_hover elapsed=%.2f fromAct=%s next=hover_hold_%.1fs target=takeoff_climb",
            elapsed, actn, HOVER_HOLD_SECS))
        return
    end

    -- Max takeoff phase: force cruise even if hover act is messy.
    -- Hover is given a few extra seconds so it can finish turning toward
    -- the clear heading before the flight starts.
    if elapsed >= TAKEOFF_SETTLE_TIMEOUT_SECS
        and not (stage == "hover_hold" and elapsed < TAKEOFF_SETTLE_TIMEOUT_SECS + 3.5) then
        local pos = chr:get_Transform():get_Position()
        log_line(string.format(
            "TAKEOFF_FORCE_CRUISE timeout=%.1fs y=%.1f act=%s stage=%s next=stable_soar",
            TAKEOFF_SETTLE_TIMEOUT_SECS, pos.y, actn, tostring(ctrl.takeoff_stage)))
        start_cruise(chr, ctrl, now)
        return
    end

    -- Stage 2: brief HoverWait / PatrolToHover hold so soar does not hard-cut.
    -- Do not re-request acts here (restarts the clip). No set_Position.
    if stage == "hover_hold" or stage == "patrol_to_hover" then
        if is_takeoff_act(actn) then return end
        detect_mesh_face(chr, ctrl, now)
        if not ctrl.clear_x then
            local hx, hz, score, hits = pick_clear_heading(chr)
            ctrl.clear_x, ctrl.clear_z, ctrl.clear_score = hx, hz, score
            log_line(string.format(
                "CLEAR_DIR x=%.2f z=%.2f clear=%.0fm hits=%d layer=%s",
                hx, hz, score, hits, tostring(CLEAR_LAYER)))
        end
        local faced = yaw_nose_toward(chr, ctrl, now, ctrl.clear_x, ctrl.clear_z, 1.6)
        local held = now - (ctrl.to_hover_t or ctrl.phase_t)
        if held < HOVER_HOLD_SECS then return end
        if not faced and held < HOVER_HOLD_SECS + 2.5 then return end
        if not is_hover_terminal(actn) and elapsed < TAKEOFF_SETTLE_TIMEOUT_SECS then return end

        local pos = chr:get_Transform():get_Position()
        log_line(string.format(
            "TAKEOFF_DONE y=%.1f act=%s elapsed=%.2f hoverHeld=%.2f faced=%s clear=%.0fm stage=%s next=soar",
            pos.y, actn, elapsed, held, tostring(faced), ctrl.clear_score or 0,
            tostring(ctrl.takeoff_stage)))
        start_cruise(chr, ctrl, now)
    end
end

local function check_soar_stall(chr, ctrl, now, pos)
    if not using_scenic_cruise(ctrl) then return false end
    if ctrl.banking then return false end
    if cruise_stabilizing(ctrl, now) then return false end
    if not ctrl.cruise_level_locked then return false end
    if now - (ctrl.phase_t or now) < CRUISE_STABILIZE_SECS + SOAR_STALL_SECS then
        return false
    end
    -- Still climbing to clearance: slow XZ is expected.
    local altitude = ctrl.altitude_y or pos.y
    if ctrl.cruise_y and altitude < (ctrl.cruise_y - 12.0) then
        return false
    end
    local actn = get_act(chr)
    if is_cruise_path_act(actn) then
        local sample_pos = ctrl.speed_anchor_pos
        local sample_t = ctrl.speed_anchor_t
        if not sample_pos or not sample_t then
            ctrl.speed_anchor_t = now
            ctrl.speed_anchor_pos = { x = pos.x, z = pos.z }
            return false
        end
        local sample_dt = now - sample_t
        if sample_dt < SOAR_STALL_SECS then return false end
        local sx = wrap_sector_delta(pos.x - sample_pos.x)
        local sz = wrap_sector_delta(pos.z - sample_pos.z)
        local speed = math.sqrt(sx * sx + sz * sz) / sample_dt
        ctrl.flight_xz_speed = speed
        ctrl.speed_anchor_t = now
        ctrl.speed_anchor_pos = { x = pos.x, z = pos.z }
        if speed >= SOAR_MIN_XZ_SPEED then return false end
        log_line(string.format(
            "SCENIC_STALL speedXZ=%.2f need=%.2f elapsed=%.2f act=%s -> clearance_repath",
            speed, SOAR_MIN_XZ_SPEED, sample_dt, actn))
        return start_flight_fallback(chr, ctrl, now, "scenic_xz_stall")
    end
    return false
end

local function apply_hover_hold(chr, ctrl, now)
    -- Native HoverWait owns its idle drift and wing cycle. Pinning the transform
    -- here chops the takeoff-to-hover blend just as surely as moving it in LIFT.
    adjust_sector_bounds(ctrl, chr:get_Transform():get_Position())
end

local function city_distance(chr, ctrl)
    local pos = chr:get_Transform():get_Position()
    local pad = pad_local(ctrl)
    if not pad then return math.huge, 0.0, pos, nil end
    local dx, dz = pad.x - pos.x, pad.z - pos.z
    return math.sqrt(dx * dx + dz * dz), math.sqrt(dx * dx + (pad.y - pos.y)^2 + dz * dz), pos, pad
end

local function try_obstacle_recovery(chr, ctrl, now, hdist, pos)
    -- Wild-style repath: raise clearance + lateral AITarget. No set_Position.
    if ctrl.phase ~= PHASE.CRUISE and ctrl.phase ~= PHASE.APPROACH then
        return false
    end

    local actn = get_act(chr)
    local collision = is_collision_stun_act(actn)
    local anchor_t = ctrl.obstacle_anchor_t
    local anchor_pos = ctrl.obstacle_anchor_pos
    local anchor_hdist = ctrl.obstacle_anchor_hdist
    if not anchor_t or not anchor_pos or not anchor_hdist
        or now - ctrl.phase_t < OBSTACLE_ARM_SECS then
        ctrl.obstacle_anchor_t = now
        ctrl.obstacle_anchor_hdist = hdist
        ctrl.obstacle_anchor_pos = { x = pos.x, z = pos.z }
        if not collision then return false end
    end
    if not collision and now - anchor_t < OBSTACLE_SAMPLE_SECS then return false end

    local dx, dz = pos.x - anchor_pos.x, pos.z - anchor_pos.z
    dx = wrap_sector_delta(dx)
    dz = wrap_sector_delta(dz)
    local travel = math.sqrt(dx * dx + dz * dz)
    local progress = anchor_hdist - hdist
    ctrl.obstacle_anchor_t = now
    ctrl.obstacle_anchor_hdist = hdist
    ctrl.obstacle_anchor_pos = { x = pos.x, z = pos.z }

    if not collision and progress >= OBSTACLE_MIN_PROGRESS_M then
        ctrl.obstacle_bumps = 0
        if (ctrl.obstacle_climb_extra or 0.0) > 0.0 and progress >= OBSTACLE_MIN_PROGRESS_M * 2.0 then
            ctrl.obstacle_climb_extra = math.max(0.0, ctrl.obstacle_climb_extra - 10.0)
            ctrl.obstacle_repath = false
        end
        return false
    end

    -- Never arm PATH_ASSIST set_Position during cruise (wall shove source).
    ctrl.path_assist_active = false
    if ctrl.phase == PHASE.APPROACH and not collision then
        return false
    end
    -- A slow climb is not a wall. Repathing here stacked the aim to the
    -- height cap and left the griffin hovering.
    if not collision then
        return false
    end
    if travel > OBSTACLE_MAX_TRAVEL_M then
        return false
    end

    ctrl.obstacle_repath = true
    ctrl.obstacle_bumps = (ctrl.obstacle_bumps or 0) + 1
    ctrl.obstacle_climb_extra = math.min(
        (ctrl.obstacle_climb_extra or 0.0) + OBSTACLE_CLIMB_STEP_M,
        OBSTACLE_CLIMB_MAX_EXTRA_M)
    local pad = pad_local(ctrl)
    ctrl.cruise_y = resolve_cruise_clearance_y(ctrl, pos.y, pad)

    local sc = get_scene()
    if pad and sc and sc.toUniversalPosition then
        local pdx, pdz = pad.x - pos.x, pad.z - pos.z
        local dist = math.sqrt(pdx * pdx + pdz * pdz)
        if dist > 0.01 then
            local sign = ((ctrl.detour_count or 0) % 2 == 0) and 1.0 or -1.0
            local wx = pos.x + (-pdz / dist) * DETOUR_LATERAL_M * sign
            local wz = pos.z + (pdx / dist) * DETOUR_LATERAL_M * sign
            local aim_y = (ctrl.cruise_y or pos.y) + (ctrl.obstacle_climb_extra or 0.0)
            local y_cap = ctrl.cruise_y_cap or DEFAULT_CRUISE_Y_CAP_M
            if aim_y > y_cap then aim_y = y_cap end
            local ok, up = pcall(sc.toUniversalPosition, sc, Vector3f.new(wx, aim_y, wz))
            if ok and up then
                ctrl.detour_u = up
                ctrl.detour_until = now + DETOUR_TIMEOUT_SECS
                ctrl.detour_count = (ctrl.detour_count or 0) + 1
            end
            log_line(string.format(
                "OBSTACLE_REPATH side=%s lateral=%.1fm climbExtra=%.1f aimY=%.1f collision=%s travel=%.2f progress=%.2f no_set_pos=true",
                sign > 0 and "left" or "right", DETOUR_LATERAL_M,
                ctrl.obstacle_climb_extra or 0.0, aim_y, tostring(collision),
                travel, progress))
        end
    else
        log_line(string.format(
            "OBSTACLE_REPATH climbExtra=%.1f cruiseY=%.1f collision=%s no_set_pos=true",
            ctrl.obstacle_climb_extra or 0.0, ctrl.cruise_y or 0.0, tostring(collision)))
    end

    -- v83: never start battlefield obstacle hover (teleport source). Soft
    -- AITarget detour / clearance raise only; keep soar pack.
    if ALLOW_OBSTACLE_HOVER_PACK and (collision or (ctrl.obstacle_bumps or 0) >= 2) then
        local obst_pack = get_flight_pack(FLIGHT_PACK.obstacle_hover)
        local target = update_flight_target(chr, ctrl, now, true)
        if obst_pack and target and exec_actinter_mth
            and now - (ctrl.obstacle_pack_t or -999) >= 4.0 then
            local ok = direct_start_flight_pack(
                chr, ctrl, obst_pack, target, "obstacle_hover", FLIGHT_PACK.obstacle_hover)
            if ok then
                ctrl.flight_mode = "obstacle_hover"
                ctrl.flight_pack = FLIGHT_PACK.obstacle_hover
                ctrl.flight_mode_t = now
                ctrl.obstacle_pack_t = now
                ctrl.banking = false
                log_line("OBSTACLE_PACK pack=ch253000battlefieldchangehoverforobstacle.user")
                return true
            end
        end
    end
    retarget_city_path(chr, ctrl, now, "obstacle_clearance_detour")
    if not using_soar_cruise(ctrl) and not ctrl.banking then
        resume_waypoint_cruise(chr, ctrl, now, "obstacle_restore_soar")
    end
    return true
end

-- Clearance lock: allow climb up to cruise_y (+obstacle extra). Soft-aim /
-- rare clamp only when above that intentional altitude (not during repath).
local function enforce_cruise_level_lock(chr, ctrl, now)
    if ctrl.phase ~= PHASE.CRUISE or not ctrl.cruise_level_locked then return end
    if ctrl.obstacle_repath or (ctrl.obstacle_climb_extra or 0.0) > 1.0 then
        return
    end
    local lock_y = ctrl.cruise_y
    if not lock_y then return end
    local y_cap = ctrl.cruise_y_cap or DEFAULT_CRUISE_Y_CAP_M
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    local altitude = ctrl.altitude_y or pos.y
    local overshoot = altitude - lock_y
    local rising = false
    if ctrl.level_rise_prev_alt ~= nil then
        rising = altitude > (ctrl.level_rise_prev_alt + 0.20)
    end
    ctrl.level_rise_prev_alt = altitude

    -- Still climbing toward clearance: do not fight native ascent.
    if altitude < lock_y - CRUISE_Y_TOLERANCE_M then
        ctrl.level_rise_against_t = nil
        ctrl.level_soft_aim = false
        return
    end

    if overshoot <= CRUISE_Y_TOLERANCE_M then
        if ctrl.level_soft_aim or ctrl.level_rise_against_t then
            log_line(string.format(
                "SOFT_CEILING_CLEAR alt=%.1f lock=%.1f", altitude, lock_y))
        end
        ctrl.level_rise_against_t = nil
        ctrl.level_soft_aim = false
        return
    end

    ctrl.level_rise_against_t = ctrl.level_rise_against_t or now
    local against_dt = now - ctrl.level_rise_against_t
    if against_dt < LEVEL_RISE_ARM_SECS then return end

    if not ctrl.level_soft_aim
        or now - (ctrl.level_soft_aim_t or -999) >= LEVEL_SOFT_AIM_REFRESH_SECS then
        ctrl.level_soft_aim = true
        ctrl.level_soft_aim_t = now
        ctrl.flight_target_t = -999
        local target = update_flight_target(chr, ctrl, now, true)
        if target then
            pcall(function()
                local dm = chr:get_AIDecisionMaker()
                    and chr:get_AIDecisionMaker():get_DecisionModule()
                local execute = dm and dm._ExecuteActInter
                if execute then execute:set_Target(target) end
            end)
        end
        if now - (ctrl.level_soft_log_t or -999) >= 1.0 then
            ctrl.level_soft_log_t = now
            local tw = ctrl.flight_target_world
            log_line(string.format(
                "SOFT_CEILING_TARGET alt=%.1f lock=%.1f aimY=%.1f overshoot=%.1f against=%.2fs rising=%s",
                altitude, lock_y, tw and tw.y or (lock_y - LEVEL_SOFT_AIM_BELOW_M),
                overshoot, against_dt, tostring(rising)))
        end
    end

    -- v83: never set_Position during cling/cruise (teleport/anim break source).
    -- Soft-aim AITarget above already handles ceiling; clamp disabled while riding.
    if not ALLOW_CRUISE_SET_POSITION or ctrl.real_cling then
        return
    end
    if against_dt < LEVEL_RISE_ARM_SECS + LEVEL_CLAMP_ARM_SECS then return end
    if not rising then return end
    if altitude < y_cap - 20.0 and overshoot < 40.0 then return end
    if now - (ctrl.level_clamp_t or -999) < LEVEL_CLAMP_COOLDOWN_SECS then return end
    ctrl.level_clamp_t = now
    local pull = math.min(overshoot,
        math.max(LEVEL_CLAMP_MIN_STEP_M, overshoot * 0.35))
    local want_alt = math.max(lock_y, altitude - pull)
    local write_y = local_y_for_altitude(ctrl, pos.y, want_alt)
    local ok = pcall(function()
        tr:set_Position(Vector3f.new(pos.x, write_y, pos.z))
    end)
    if ok then
        ctrl.altitude_y = want_alt
        ctrl.last_pos = { x = pos.x, y = write_y, z = pos.z }
        log_line(string.format(
            "SOFT_CEILING_CLAMP fromAlt=%.1f toAlt=%.1f lock=%.1f pull=%.1f against=%.2fs",
            altitude, want_alt, lock_y, pull, against_dt))
    end
end

local function apply_path_assist(chr, ctrl, now)
    -- v83: cruise never transform-bumps. Approach Y soft-correct only when not clinging.
    if cruise_stabilizing(ctrl, now) then return end
    if ctrl.phase ~= PHASE.APPROACH or ctrl.real_cling then
        ctrl.path_assist_active = false
        return
    end
    if now - (ctrl.path_assist_t or -999) < PATH_ASSIST_INTERVAL then return end
    ctrl.path_assist_t = now

    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    local pad = pad_local(ctrl)
    if not pad then return end

    local wanted_y = pad.y + (ctrl.approach_agl or 50.0)
    local write_y = pos.y
    local y_err = pos.y - wanted_y
    local need_y = math.abs(y_err) > ALTITUDE_LOCK_TOLERANCE_M
    if need_y then
        local dy = wanted_y - pos.y
        if dy > MAX_Y_CORRECT_STEP_M then
            write_y = pos.y + MAX_Y_CORRECT_STEP_M
        elseif dy < -MAX_Y_CORRECT_STEP_M then
            write_y = pos.y - MAX_Y_CORRECT_STEP_M
        else
            write_y = wanted_y
        end
        local ok = pcall(function()
            tr:set_Position(Vector3f.new(pos.x, write_y, pos.z))
        end)
        if ok then
            ctrl.altitude_y = (ctrl.altitude_y or pos.y) + (write_y - pos.y)
            ctrl.last_pos = { x = pos.x, y = write_y, z = pos.z }
            if now - (ctrl.assist_log_t or -999) >= 1.0 then
                ctrl.assist_log_t = now
                log_line(string.format(
                    "APPROACH_Y_SOFT wanted=%.1f writeY=%.1f no_xz_bump=true",
                    wanted_y, write_y))
            end
        end
    end
end

local function maybe_bank_for_turn(chr, ctrl, now)
    -- v83: bank disabled. City yaw comes from soft soar AITarget blend.
    if not ALLOW_BANK_PACKS then return end
    if ctrl.phase ~= PHASE.CRUISE then return end
    if ctrl.banking then return end
    if cruise_stabilizing(ctrl, now) then return end
    local tw = ctrl.flight_target_world
    if not tw then return end
    local ang, cross = heading_delta_deg(chr, tw.x, tw.z)
    if ang < BANK_TURN_DEG then return end
    local side = (cross >= 0.0) and "left" or "right"
    start_bank_flight(chr, ctrl, now, side, string.format("turn_%.0fdeg", ang))
end

-- HoverForward aims 18 m up and 55 m ahead. That line runs through a building,
-- speed falls to zero, and no collision-stun action plays, so the old obstacle
-- path never starts. Climb beside the wall instead of pushing the same point.
local function note_wall_stuck(chr, ctrl, now, pos, hdist)
    if ctrl.phase ~= PHASE.CRUISE or not pos then return end
    if now < (ctrl.cruise_stabilize_until or 0.0) then return end
    if now < (ctrl.wall_escape_until or 0.0) then return end
    if (hdist or 0.0) < 80.0 then return end
    local anchor = ctrl.wall_anchor
    if not anchor then
        ctrl.wall_anchor = { t = now, x = pos.x, y = pos.y, z = pos.z }
        return
    end
    if now - anchor.t < WALL_STUCK_SECS then return end
    local raw_dx, raw_dy, raw_dz = pos.x - anchor.x, pos.y - anchor.y, pos.z - anchor.z
    ctrl.wall_anchor = { t = now, x = pos.x, y = pos.y, z = pos.z }
    -- A streaming cell jumps local axes by about 128. That is not a wall.
    if math.abs(raw_dx) > 64.0 or math.abs(raw_dy) > 64.0 or math.abs(raw_dz) > 64.0 then
        ctrl.wall_aim = nil
        ctrl.wall_escape_until = 0
        return
    end
    local actn = get_act(chr)
    if actn:find("HoverWait", 1, true) then
        ctrl.wall_aim = nil
        ctrl.wall_escape_until = 0
        return
    end
    local dx = wrap_sector_delta(raw_dx)
    local dz = wrap_sector_delta(raw_dz)
    local dy = wrap_sector_delta(raw_dy)
    local speed = math.sqrt(dx * dx + dz * dz) / math.max(0.2, now - anchor.t)
    if speed >= WALL_STUCK_SPEED or dy > 8.0 then
        ctrl.wall_side = 0
        return
    end
    local pad = pad_local(ctrl)
    local pdx, pdz = 1.0, 0.0
    if pad then
        pdx, pdz = pad.x - pos.x, pad.z - pos.z
        local dist = math.sqrt(pdx * pdx + pdz * pdz)
        if dist > 1.0 then
            pdx, pdz = pdx / dist, pdz / dist
        else
            pdx, pdz = 1.0, 0.0
        end
    end
    local sign = ((ctrl.wall_side or 0) % 2 == 0) and 1.0 or -1.0
    ctrl.wall_side = (ctrl.wall_side or 0) + 1
    local base_y = ctrl.altitude_y or pos.y
    local aim_alt = base_y + WALL_CLIMB_M
    local alt_cap = (ctrl.cruise_y or base_y) + 40.0
    if aim_alt > alt_cap then aim_alt = alt_cap end
    local aim_y = local_y_for_altitude(ctrl, pos.y, aim_alt)
    ctrl.wall_aim = {
        x = pos.x + (-pdz) * WALL_SIDE_M * sign,
        y = aim_y,
        z = pos.z + pdx * WALL_SIDE_M * sign,
    }
    ctrl.wall_escape_until = now + WALL_HOLD_SECS
    ctrl.flight_target_t = -999
    log_line(string.format(
        "WALL_ESCAPE side=%s aim=(%.1f,%.1f,%.1f) speed=%.2f y=%.1f",
        sign > 0 and "left" or "right",
        ctrl.wall_aim.x, ctrl.wall_aim.y, ctrl.wall_aim.z, speed, pos.y))
end

MESH_JOINT_CANDIDATES = {
    "Head", "head", "C_Head", "Jaw", "Beak", "beak", "Neck", "Neck_1", "Spine_2",
}

function flat_xz(x, z)
    local len = math.sqrt((x or 0) * (x or 0) + (z or 0) * (z or 0))
    if len < 0.05 then return nil, nil end
    return x / len, z / len
end

function axis_world(tr, name)
    local az = tr:get_AxisZ()
    local ax = tr:get_AxisX()
    local zx, zz = az.x or 0, az.z or 0
    local xx, xz = ax.x or 0, ax.z or 0
    if name == "-Z" then return -zx, -zz end
    if name == "+X" then return xx, xz end
    if name == "-X" then return -xx, -xz end
    return zx, zz
end

-- Compares the mesh head joint, and each horizontal transform axis, to the
-- direction the body actually moved. MESH_FACE in the debug log is the record.
function detect_mesh_face(chr, ctrl, now)
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    local prev = ctrl.face_prev
    ctrl.face_prev = { t = now, x = pos.x, y = pos.y, z = pos.z }
    local tx, tz, moving, wrapped = 0, 0, false, false
    if prev then
        local dx, dy, dz = pos.x - prev.x, pos.y - prev.y, pos.z - prev.z
        if math.abs(dx) > 64 or math.abs(dy) > 64 or math.abs(dz) > 64 then
            wrapped = true
            dx, dz = wrap_sector_delta(dx), wrap_sector_delta(dz)
        end
        local fx, fz = flat_xz(dx, dz)
        if fx then tx, tz, moving = fx, fz, true end
    end
    local zx, zz = flat_xz(tr:get_AxisZ().x, tr:get_AxisZ().z)
    local xx, xz = flat_xz(tr:get_AxisX().x, tr:get_AxisX().z)
    zx, zz = zx or 0, zz or 1
    xx, xz = xx or 1, xz or 0
    local axes = {
        { "+Z", zx, zz },
        { "-Z", -zx, -zz },
        { "+X", xx, xz },
        { "-X", -xx, -xz },
    }
    if ctrl.mesh_joint_name == nil then
        ctrl.mesh_joint_name = false
        pcall(function()
            for i = 1, #MESH_JOINT_CANDIDATES do
                local name = MESH_JOINT_CANDIDATES[i]
                local joint = tr:getJointByName(name)
                if joint and joint.get_Position then
                    ctrl.mesh_joint_name = name
                    break
                end
            end
        end)
        log_line("MESH_JOINT name=" .. tostring(ctrl.mesh_joint_name or "none"))
    end
    local jx, jz, jname = nil, nil, "none"
    if ctrl.mesh_joint_name then
        pcall(function()
            local joint = tr:getJointByName(ctrl.mesh_joint_name)
            local jp = joint:get_Position()
            local fx, fz = flat_xz(jp.x - pos.x, jp.z - pos.z)
            if fx then jx, jz, jname = fx, fz, ctrl.mesh_joint_name end
        end)
    end
    local nose_name, nose_dot = ctrl.mesh_nose or "+Z", 0
    if jx then
        local best = -2
        for i = 1, #axes do
            local dot = axes[i][2] * jx + axes[i][3] * jz
            if dot > best then
                best = dot
                nose_name = axes[i][1]
                ctrl.mesh_nose_x, ctrl.mesh_nose_z = axes[i][2], axes[i][3]
            end
        end
        nose_dot = best
        ctrl.mesh_nose = nose_name
    end
    local slide_name, slide_dot = ctrl.slide_name or "none", 0
    if moving and not wrapped then
        local best = -2
        local bx, bz = zx, zz
        for i = 1, #axes do
            local dot = axes[i][2] * tx + axes[i][3] * tz
            if dot > best then
                best = dot
                slide_name = axes[i][1]
                bx, bz = axes[i][2], axes[i][3]
            end
        end
        slide_dot = best
        ctrl.slide_x, ctrl.slide_z = bx, bz
        if slide_dot > 0.65 then
            ctrl.slide_name = slide_name
            ctrl.slide_votes = (ctrl.slide_votes or 0) + 1
        end
    end
    local relation = "still"
    if moving and jx then
        local dot = jx * tx + jz * tz
        if dot > 0.5 then relation = "nose_with_travel"
        elseif dot < -0.5 then relation = "nose_against_travel"
        else relation = "nose_side" end
    elseif moving then
        relation = "no_joint"
    end
    if (ctrl.phase == PHASE.CRUISE or ctrl.phase == PHASE.TAKEOFF)
        and now - (ctrl.mesh_log_t or -999) >= 1.0 then
        ctrl.mesh_log_t = now
        log_line(string.format(
            "MESH_FACE nose=%s joint=%s noseDot=%.2f slide=%s slideDot=%.2f %s travel=(%.2f,%.2f) axisZ=(%.2f,%.2f) wrap=%s",
            tostring(ctrl.mesh_nose or nose_name), jname, nose_dot,
            tostring(slide_name), slide_dot, relation, tx, tz, zx, zz,
            tostring(wrapped)))
    end
end

function yaw_slide_toward_city(chr, ctrl, now)
    if ctrl.phase ~= PHASE.CRUISE then return end
    if cruise_stabilizing(ctrl, now) then return end
    if (ctrl.slide_votes or 0) < 3 or not ctrl.slide_name then return end
    local pad = pad_local(ctrl)
    if not pad then return end
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    local dx, dz = pad.x - pos.x, pad.z - pos.z
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist < 80 then return end
    dx, dz = dx / dist, dz / dist
    local sx, sz = axis_world(tr, ctrl.slide_name)
    local slen = math.sqrt(sx * sx + sz * sz)
    if slen < 0.05 then return end
    sx, sz = sx / slen, sz / slen
    local dot = sx * dx + sz * dz
    if dot > 0.97 then return end
    local cross = sx * dz - sz * dx
    local ang = math.atan(cross, dot)
    local dt = now - (ctrl.yaw_t or now)
    if dt <= 0 or dt > 0.4 then dt = 0.05 end
    ctrl.yaw_t = now
    local cap = 0.7 * dt
    if ang > cap then ang = cap elseif ang < -cap then ang = -cap end
    local ok = pcall(function()
        local e = tr:get_EulerAngle()
        tr:set_EulerAngle(Vector3f.new(e.x, e.y + ang, e.z))
    end)
    if ok then
        ctrl.slide_x, ctrl.slide_z = axis_world(tr, ctrl.slide_name)
        if now - (ctrl.yaw_log_t or -999) >= 2.0 then
            ctrl.yaw_log_t = now
            log_line(string.format(
                "YAW_SLIDE axis=%s dot=%.2f step=%.3f hdist=%.0f",
                ctrl.slide_name, dot, ang, dist))
        end
    end
end

local function apply_city_path(chr, ctrl, now)
    if now - (ctrl.motion_t or now) < MOTION_INTERVAL then return end
    ctrl.motion_t = now
    if ctrl.phase == PHASE.CRUISE and ctrl.native_roam then
        adjust_sector_bounds(ctrl, chr:get_Transform():get_Position())
        detect_mesh_face(chr, ctrl, now)
        disable_native_think(chr, ctrl, now, "ride_freeflight")
        local store = ctrl.store
        if type(store) == "table" then
            store._ride_scenic = true
            store._ride_native_roam = true
            store.do_no_friendlyfire = true
            store.ride_inf_stamina = true
            store.hostile_to_all = false
            store.summon_behavior = nil
            store.following = nil
            store._ride_cmd_pin = store._ride_cmd_pin or { scenic_soar = true }
            store.command_coords = store._ride_cmd_pin
        end
        if now - (ctrl.hate_wipe_t or -999) >= PACIFY_INTERVAL then
            ctrl.hate_wipe_t = now
            wipe_hate_and_threat(chr)
        end
        if ctrl.clear_x and now - (ctrl.clear_probe_t or -999) >= 0.80 then
            ctrl.clear_probe_t = now
            local pos = chr:get_Transform():get_Position()
            local from = Vector3f.new(pos.x, pos.y + 6.0, pos.z)
            local to = Vector3f.new(
                pos.x + ctrl.clear_x * 55.0, pos.y + 6.0, pos.z + ctrl.clear_z * 55.0)
            local dist = obstacle_distance(from, to)
            if dist and dist < 34.0 then
                local hx, hz, score, hits = pick_clear_heading(chr)
                ctrl.clear_x, ctrl.clear_z, ctrl.clear_score = hx, hz, score
                ctrl.clear_turn_until = now + 1.6
                ctrl.flight_target_t = -999
                log_line(string.format(
                    "CLEAR_BLOCK ahead=%.0fm new=%.0fm hits=%d", dist, score, hits))
            end
        end
        if ctrl.clear_x and now < (ctrl.clear_turn_until or 0.0)
            and (ctrl.flight_xz_speed or 0.0) > 3.0 then
            yaw_nose_toward(chr, ctrl, now, ctrl.clear_x, ctrl.clear_z, 0.6)
        end
        local actn = get_act(chr)
        local violent = is_violent_act(actn)
        local falling = actn:find("Fall", 1, true) ~= nil
        if actn:find("HoverWait", 1, true) then
            ctrl.hover_seen_t = ctrl.hover_seen_t or now
        else
            ctrl.hover_seen_t = nil
        end
        local hover_stuck = ctrl.hover_seen_t and (now - ctrl.hover_seen_t) >= 4.0
        if (violent or falling or hover_stuck)
            and now - (ctrl.flight_mode_t or -999) >= 2.0 then
            enable_native_think(chr, ctrl, now, "freeflight_reseed")
            start_native_flight_mode(chr, ctrl, now, true, "face")
            disable_native_think(chr, ctrl, now, "ride_freeflight")
            log_line(string.format(
                "FREE_FLIGHT_RESEED act=%s combat=%s", actn, tostring(violent)))
        elseif now - (ctrl.free_aim_t or -999) >= 0.40 then
            ctrl.free_aim_t = now
            local target = update_flight_target(chr, ctrl, now, true)
            if target then
                pcall(function()
                    local dm = chr:get_AIDecisionMaker()
                        and chr:get_AIDecisionMaker():get_DecisionModule()
                    local execute = dm and dm._ExecuteActInter
                    if execute then execute:set_Target(target) end
                end)
            end
            if now - (ctrl.free_aim_log_t or -999) >= 2.0 then
                ctrl.free_aim_log_t = now
                local tw = ctrl.flight_target_world
                local pos = chr:get_Transform():get_Position()
                log_line(string.format(
                    "FREE_AIM pos=(%.1f,%.1f,%.1f) target=(%.1f,%.1f,%.1f) nose=%s",
                    pos.x, pos.y, pos.z,
                    tw and tw.x or 0, tw and tw.y or 0, tw and tw.z or 0,
                    tostring(ctrl.mesh_nose or "+Z")))
            end
        end
        return
    end
    adjust_sector_bounds(ctrl, chr:get_Transform():get_Position())
    yaw_slide_toward_city(chr, ctrl, now)
    detect_mesh_face(chr, ctrl, now)
    local hdist, _, pos = city_distance(chr, ctrl)
    note_wall_stuck(chr, ctrl, now, pos, hdist)
    if ctrl.phase == PHASE.APPROACH then
        begin_fall_grace(FALL_GRACE_SECS, "approach_tick")
    end
    -- Keep DecisionMaker off every tick so wild land/combat cannot win.
    hold_above_lift_floor(chr, ctrl, now)
    disable_native_think(chr, ctrl, now, "stable_soar_tick")
    local store = ctrl.store
    if type(store) == "table" then
        store._ride_scenic = true
        store._ride_native_roam = nil
        store.do_no_friendlyfire = true
        store.ride_inf_stamina = true
        store.hostile_to_all = false
        store.summon_behavior = nil
        store.following = nil
        store._ride_cmd_pin = store._ride_cmd_pin or { scenic_soar = true }
        store.command_coords = store._ride_cmd_pin
    end
    if ctrl.real_cling or ctrl.phase == PHASE.CRUISE or ctrl.phase == PHASE.APPROACH then
        if now - (ctrl.hate_wipe_t or -999) >= PACIFY_INTERVAL then
            ctrl.hate_wipe_t = now
            wipe_hate_and_threat(chr)
        end
    end

    local current = get_act(chr)
    if cancel_violent_act(chr, ctrl, now, current, "stable_soar") then
        if now - (ctrl.flight_mode_t or -999) >= 2.5 then
            resume_waypoint_cruise(chr, ctrl, now, "after_violent_cancel")
        end
    end

    ctrl.best_hdist = math.min(ctrl.best_hdist or hdist, hdist)
    enforce_cruise_level_lock(chr, ctrl, now)

    -- v83: no soar→waypoint handoff, no bank hold resume thrash.

    if cruise_stabilizing(ctrl, now) then
        update_flight_target(chr, ctrl, now, false)
        return
    end

    if is_collision_stun_act(current) then
        try_obstacle_recovery(chr, ctrl, now, hdist, pos)
        update_flight_target(chr, ctrl, now, false)
        return
    end

    check_soar_stall(chr, ctrl, now, pos)
    try_obstacle_recovery(chr, ctrl, now, hdist, pos)
    maybe_bank_for_turn(chr, ctrl, now)
    apply_path_assist(chr, ctrl, now)
    -- Smooth AITarget only; keep soar pack warm without re-PATH_START spam.
    local target, refreshed = update_flight_target(chr, ctrl, now, false)
    if refreshed and target then
        pcall(function()
            local dm = chr:get_AIDecisionMaker()
                and chr:get_AIDecisionMaker():get_DecisionModule()
            local execute = dm and dm._ExecuteActInter
            if execute then execute:set_Target(target) end
        end)
    end
    if ctrl.phase == PHASE.CRUISE and not ctrl.banking and not ctrl.cruise_trace then
        if ctrl.flight_pack ~= FLIGHT_PACK.soar then
            start_native_flight_mode(chr, ctrl, now, true, "soar")
        end
    end
    if ctrl.detour_reaim_pending then
        ctrl.detour_reaim_pending = nil
        retarget_city_path(chr, ctrl, now, "detour_reaim")
    end

    current = get_act(chr)
    if ctrl.phase == PHASE.CRUISE and current:find("Fall", 1, true)
        and now - (ctrl.flight_mode_t or -999) >= 1.5 then
        begin_fall_grace(FALL_GRACE_SECS, "fall_recover")
        resume_waypoint_cruise(chr, ctrl, now, "fall_recover")
        log_line(string.format(
            "PATH_REISSUE reason=fall_recover act=%s restore_soar=true", current))
    elseif ctrl.phase == PHASE.CRUISE
        and not ctrl.banking
        and not is_cruise_path_act(current)
        and not is_collision_stun_act(current)
        and now - (ctrl.flight_mode_t or now) >= (
            current:find("HoverWait", 1, true) and 6.0 or PATH_REISSUE_SECS) then
        local displaced_for = now - (ctrl.flight_mode_t or now)
        ctrl.wall_aim = nil
        ctrl.wall_escape_until = 0
        resume_waypoint_cruise(chr, ctrl, now, "displaced_repath")
        log_line(string.format(
            "PATH_REISSUE reason=displaced act=%s elapsed=%.1f restore_soar=true",
            current, displaced_for))
    end

    if ctrl.phase == PHASE.CRUISE then
        if hdist <= APPROACH_TRIGGER_M then
            start_approach(chr, ctrl, now, "arrival_radius")
            return
        end
        if (ctrl.best_hdist or math.huge) < APPROACH_TRIGGER_M * 1.5
            and hdist > ctrl.best_hdist + 30.0 then
            start_approach(chr, ctrl, now, "overshoot_guard")
            return
        end
    elseif ctrl.phase == PHASE.APPROACH and hdist <= APPROACH_STAGE_M then
        if not ctrl.approach_close_t then
            ctrl.approach_close_t = now
            if not ctrl.approach_hover_started then
                ctrl.approach_hover_started = true
                start_takeoff_pack(
                    chr, ctrl, now, FLIGHT_PACK.hover_to_land, "approach_hover",
                    "HoverWait")
            else
                request_act(chr, "HoverWait", ctrl, now)
            end
            log_line(string.format("APPROACH_STAGE hdist=%.1f hover=%.2fs native=true",
                hdist, APPROACH_HOVER_SECS))
        elseif now - ctrl.approach_close_t >= APPROACH_HOVER_SECS then
            start_land(chr, ctrl, now)
        end
    elseif ctrl.phase == PHASE.APPROACH
        and now - ctrl.phase_t >= APPROACH_TIMEOUT_SECS then
        log_line(string.format("APPROACH_TIMEOUT_FORCE_STAGE hdist=%.1f", hdist))
        start_land(chr, ctrl, now)
    end
end

local function apply_soft_land(chr, ctrl, now)
    local dt = now - (ctrl.motion_t or now)
    if dt < MOTION_INTERVAL then return end
    ctrl.motion_t = now
    dt = math.min(dt, 0.20)
    local tr = chr:get_Transform()
    local pos = tr:get_Position()
    local pad = pad_local(ctrl)
    if not pad then return end
    local target_y = pad.y + LAND_GROUND_OFFSET_M
    local dx, dz = pad.x - pos.x, pad.z - pos.z
    local hdist = math.sqrt(dx * dx + dz * dz)
    local xz_step = math.min(hdist, LAND_XZ_M_PER_SEC * dt)
    local nx, nz = pos.x, pos.z
    if hdist > 0.01 then
        nx = pos.x + dx / hdist * xz_step
        nz = pos.z + dz / hdist * xz_step
    end
    local ny = math.max(target_y, pos.y - LAND_DROP_M_PER_SEC * dt)
    pcall(function() tr:set_Position(Vector3f.new(nx, ny, nz)) end)
    begin_fall_grace(FALL_GRACE_SECS, "landing_tick")
    if ny <= target_y + 0.10 and hdist <= 1.5 then
        finish_trip(chr, ctrl.store, ctrl, now)
    elseif now - ctrl.phase_t > 12.0 then
        pcall(function()
            tr:set_Position(Vector3f.new(pad.x, target_y, pad.z))
        end)
        log_line("LAND_TIMEOUT_FINALIZE controlled=true")
        finish_trip(chr, ctrl.store, ctrl, now)
    end
end

-- Legacy cling-zone steer removed — v83 cruise is stable soar + AITarget only.

local function telemetry(chr, ctrl, now)
    local tele_dt = now - (ctrl.tele_t or -999)
    if tele_dt < TELEMETRY_INTERVAL then return end
    ctrl.tele_t = now
    local pos = chr:get_Transform():get_Position()
    local prev = ctrl.tele_prev
    local dx, dy, dz = 0, 0, 0
    if prev then dx, dy, dz = pos.x - prev.x, pos.y - prev.y, pos.z - prev.z end
    local speed_dx, speed_dz = dx, dz
    if speed_dx > 64.0 then speed_dx = speed_dx - 128.0
    elseif speed_dx < -64.0 then speed_dx = speed_dx + 128.0 end
    if speed_dz > 64.0 then speed_dz = speed_dz - 128.0
    elseif speed_dz < -64.0 then speed_dz = speed_dz + 128.0 end
    ctrl.flight_xz_speed = math.sqrt(speed_dx * speed_dx + speed_dz * speed_dz)
        / math.max(tele_dt, 0.001)
    ctrl.tele_prev = { x = pos.x, y = pos.y, z = pos.z }
    local hdist = math.huge
    local pad = pad_local(ctrl)
    if pad then
        local px, pz = pad.x - pos.x, pad.z - pos.z
        hdist = math.sqrt(px * px + pz * pz)
    end
    local target = ctrl.flight_target_world
    local pack = ctrl.flight_pack
    log_line(string.format(
        "TRIP phase=%s city=%s hdist=%.1f speedXZ=%.2f pos=(%.1f,%.1f,%.1f) d=(%.1f,%.1f,%.1f) target=(%.1f,%.1f,%.1f) targetKind=%s mode=%s pack=%s act=%s assist=%s mountLock=%s",
        tostring(ctrl.phase), tostring(ctrl.city and ctrl.city.name or "none"), hdist,
        ctrl.flight_xz_speed or 0.0, pos.x, pos.y, pos.z, dx, dy, dz,
        target and target.x or 0.0, target and target.y or 0.0,
        target and target.z or 0.0, tostring(ctrl.flight_target_kind or "city"),
        tostring(ctrl.flight_mode or "none"),
        pack and (pack:match("([^/\\]+)$") or pack) or "none",
        get_act(chr), tostring(ctrl.path_assist_active == true),
        tostring(ctrl.phase ~= PHASE.IDLE and ctrl.phase ~= PHASE.CLING_WAIT)))
    ctrl.target_written_since_telemetry = false
    ctrl.assist_written_since_telemetry = false
end

-- Before a grab, wild patrol walks the griffin off ledges. Leave the body
-- where it spawned and sit it. Moving it, skipping its think, or force-ending
-- its action freezes the pose and locks the game when takeoff starts.
function park_near_player(chr, ctrl, now)
    ctrl.park_ready_t = ctrl.park_ready_t or (now + 2.0)
    if now < ctrl.park_ready_t then return end
    disable_native_think(chr, ctrl, now, "idle_park")
    request_act(chr, "Ch253000_SitLoop", ctrl, now)
    if not ctrl.park_logged then
        ctrl.park_logged = true
        log_line("PARK_SIT")
    end
end

local function tick_one(chr, store, ctrl, now)
    ctrl.chr, ctrl.store = chr, store
    store._ride_freeflight = false
    store._ride_scenic = ctrl.phase ~= PHASE.IDLE and ctrl.phase ~= PHASE.CLING_WAIT
        and ctrl.phase ~= PHASE.DONE
    -- Cruise leaves the decision maker on. Other phases do not advertise roam.
    store._ride_native_roam = (ctrl.native_roam and ctrl.phase == PHASE.CRUISE) and true or nil
    store._ride_cmd_pin = store._ride_cmd_pin or { scenic_soar = true }
    store.summon_behavior = nil
    store.following = nil
    store.command_coords = store._ride_cmd_pin

    local real, why, rider_pos = detect_real_cling(chr)
    local near_player = false
    local climb_attempt = false
    pcall(function()
        local pl = get_player()
        if not pl then return end
        near_player = (pl:get_Transform():get_Position()
            - chr:get_Transform():get_Position()):length() < 18.0
        local pan = get_act(pl)
        climb_attempt = pan:find("Climb") ~= nil or pan:find("Grab") ~= nil
            or pan:find("Cling") ~= nil or pan:find("Hang") ~= nil
            or pan:find("Wrestle") ~= nil or pan:find("EmClimb") ~= nil
    end)
    local was_real = ctrl.real_cling == true
    local trip_airborne = ctrl.phase == PHASE.TAKEOFF or ctrl.phase == PHASE.CRUISE
        or ctrl.phase == PHASE.APPROACH or ctrl.phase == PHASE.LAND
    -- ClimbersInfo can blink during native action transitions. Once a trip is
    -- airborne, retain the logical mount flags until the pad is grounded; this
    -- prevents SkillMaker from treating a one-frame gap as an ejection.
    if trip_airborne and was_real and not real then
        if not ctrl.mount_gap_latched then
            begin_fall_grace(FALL_GRACE_SECS, "mount_gap_tick")
            ctrl.mount_gap_latched = true
        end
        real, why = true, "trip_mount_lock"
        if not rider_pos then rider_pos = ctrl.last_rider_pos end
    elseif real then
        ctrl.mount_gap_latched = nil
    end
    if rider_pos then ctrl.last_rider_pos = rider_pos end
    ctrl.real_cling = real
    if real ~= was_real then
        log_line(string.format("CLING_STATE %s->%s why=%s phase=%s",
            tostring(was_real), tostring(real), tostring(why), tostring(ctrl.phase)))
    end
    if real then
        ctrl.last_real_cling_t = now
        ctrl.lost_t = nil
        ctrl.cling_started_t = ctrl.cling_started_t or now
        store._ride_climbing = true
        store.player_climbing = true
        max_stamina()
        local local_pos = compute_cling_local(chr, rider_pos)
        ctrl.local_pos = local_pos
        ctrl.zone, ctrl.lateral = "MID", "CENTER"
        log_cling_position(ctrl, now)
    else
        ctrl.lost_t = ctrl.lost_t or now
        store._ride_climbing = nil
        store.player_climbing = nil
    end

    -- Pacification starts before ClimbersInfo exists, so the wild climber
    -- response cannot win the race on the first grab frame. Keep clearing hate
    -- for the nearby/attachment window AND the entire flight trip — enabling
    -- DecisionMaker for roam must not re-open combat vs the rider.
    if near_player or climb_attempt or real or trip_airborne then
        if not ctrl.pacify_active then
            log_line(string.format(
                "PACIFY_ACTIVE near=%s climb_attempt=%s cling=%s hate=cleared ally=true act=%s",
                tostring(near_player or trip_airborne), tostring(climb_attempt),
                tostring(real), get_act(chr)))
        end
        ctrl.pacify_active = true
        pacify(chr, store, ctrl, now, get_act(chr))
    else
        ctrl.pacify_active = nil
    end

    if ctrl.phase == PHASE.IDLE then
        if real then
            start_cling_wait(ctrl, now)
        else
            park_near_player(chr, ctrl, now)
        end
    elseif ctrl.phase == PHASE.CLING_WAIT then
        if not real and now - (ctrl.lost_t or now) >= CLING_LOST_GRACE_SECS then
            ctrl.cling_started_t = nil
            enter_idle(store, ctrl, now, "cling_wait_reset")
        elseif real and now - ctrl.phase_t >= CLING_WAIT_SECS then
            log_line(string.format("CLING_WAIT_OK elapsed=%.1fs", now - ctrl.phase_t))
            start_takeoff(chr, store, ctrl, now)
        elseif real then
            -- Stay on the pose it already had. A flying grab keeps HoverWait
            -- so SitLoop cannot drop it; a grounded grab stays seated.
            hold_grab_altitude(chr, ctrl, now)
            local actn = get_act(chr)
            if is_violent_act(actn) or actn:find("Fall", 1, true) then
                force_safe_act(chr, ctrl, now, "HoverWait")
            elseif grab_hold_act(actn) == "Ch253000_SitLoop" and not actn:find("SitLoop", 1, true) then
                force_safe_act(chr, ctrl, now, "Ch253000_SitLoop")
            end
        end
    elseif ctrl.phase == PHASE.TAKEOFF then
        -- Do not force HoverWait over PatrolTakeOff/PatrolToHover — that fights
        -- the native chain and restarts clips. Only recover true Fall.
        local actn = get_act(chr)
        if actn:find("Fall", 1, true) and not ctrl.phase_act_recovered then
            guard_phase_act(chr, ctrl, now, "Ch253000_PatrolTakeOff")
        end
        apply_lift(chr, ctrl, now)
        log_act_trace(chr, ctrl, now)
    elseif ctrl.phase == PHASE.CRUISE then
        -- Game patrol flight. No city aim, no yaw, no wall-escape target.
        apply_city_path(chr, ctrl, now)
        log_act_trace(chr, ctrl, now)
    elseif ctrl.phase == PHASE.APPROACH then
        apply_city_path(chr, ctrl, now)
        log_act_trace(chr, ctrl, now)
    elseif ctrl.phase == PHASE.LAND then
        store._ride_native_roam = nil
        apply_soft_land(chr, ctrl, now)
    elseif ctrl.phase == PHASE.DONE then
        store._ride_native_roam = nil
        request_act(chr, "Ch253000_SitLoop", ctrl, now)
        if now - ctrl.phase_t >= LANDED_LOCK_SECS then
            store._ride_climbing = nil
            store.player_climbing = nil
            ctrl.real_cling = false
            enter_idle(store, ctrl, now, "trip_complete_safe_release")
        end
    end

    if real or trip_airborne then
        telemetry(chr, ctrl, now)
    end

    local p = ctrl.local_pos
    if real then
        local remaining = 0.0
        if ctrl.phase == PHASE.CLING_WAIT then
            remaining = math.max(0.0, CLING_WAIT_SECS - (now - ctrl.phase_t))
        elseif ctrl.phase == PHASE.TAKEOFF then
            remaining = math.max(0.0,
                NATIVE_LIFT_SECS + HOVER_HOLD_SECS - (now - ctrl.phase_t))
        end
        hud_text = p and string.format(
            "Ride Griffon\nPhase %s  remaining %.1fs\nFlight %s\nFB %.2f LR %.2f UD %.2f (debug only)",
            ctrl.phase, remaining,
            ctrl.native_roam and "game default" or tostring(ctrl.flight_mode or "takeoff"),
            p.fb, p.lr, p.ud)
            or string.format("Ride Griffon\nPhase %s\nFlight %s",
                ctrl.phase, ctrl.native_roam and "game default" or "takeoff")
    end
end

local live_log_bytes = 0
local live_absent_t = -999

local function live_append(line)
    if live_log_bytes > LIVE_LOG_MAX then
        pcall(function()
            local f = io.open(LIVE_GRIFFON_LOG, "w")
            if f then f:write(string.format("%.3f LOG_TRUNCATED\n", os.clock())); f:close() end
        end)
        live_log_bytes = 32
    end
    local ok, f = pcall(io.open, LIVE_GRIFFON_LOG, "a")
    if ok and f then
        f:write(line .. "\n")
        f:close()
        live_log_bytes = live_log_bytes + #line + 1
    end
end

local function live_write_latest(body)
    _G.cursor_live_griffon = body
    pcall(function()
        local f = io.open(LIVE_GRIFFON_PATH, "w")
        if f then f:write(body); f:close() end
    end)
end

local function short_name(text)
    text = tostring(text or "")
    return text:match("([^\\/%.]+)$") or text
end

-- One readable sample of the ridden griffon: where it is, which way the mesh
-- points, which way it actually moved, and whether the saddle pose is frozen.
local function sample_griffon(chr, ctrl, now)
    if now - (ctrl.live_t or -999) < LIVE_SAMPLE_SECS then return nil end
    ctrl.live_t = now
    local pos = { x = 0, y = 0, z = 0 }
    local ax, az = 0, 1
    local act0, act1 = "", ""
    local freeze, playspeed = "?", "?"
    local gname = ""
    pcall(function()
        local tr = chr:get_Transform()
        local p = tr:get_Position()
        pos.x, pos.y, pos.z = p.x, p.y, p.z
        local zax = tr:get_AxisZ()
        ax, az = zax.x or 0, zax.z or 0
        local len = math.sqrt(ax * ax + az * az)
        if len > 0.01 then ax, az = ax / len, az / len end
    end)
    pcall(function()
        local fsm = chr:get_ActionManager().Fsm
        act0 = tostring(fsm:getCurrentNodeName(0) or "")
        act1 = tostring(fsm:getCurrentNodeName(1) or "")
    end)
    pcall(function()
        local go = chr:get_GameObject()
        gname = tostring(go and go:get_Name() or "")
        local td = sdk.find_type_definition("via.motion.Motion")
        local motion = td and go and go:call("getComponent(System.Type)", td:get_runtime_type())
        if motion then
            local ok_f, fr = pcall(function() return motion:get_Freeze() end)
            if ok_f then freeze = tostring(fr) end
            local ok_s, sp = pcall(function() return motion:get_PlaySpeed() end)
            if ok_s and type(sp) == "number" then playspeed = string.format("%.2f", sp) end
        end
    end)
    local prev = ctrl.live_prev
    local dx, dy, dz, spd, wrap = 0, 0, 0, 0, false
    if prev then
        local dt = now - prev.t
        if dt < 0.05 then dt = 0.05 end
        dx = wrap_sector_delta(pos.x - prev.x)
        dy = pos.y - prev.y
        dz = wrap_sector_delta(pos.z - prev.z)
        if math.abs(pos.x - prev.x) > 64 or math.abs(pos.z - prev.z) > 64 then wrap = true end
        spd = math.sqrt(dx * dx + dy * dy + dz * dz) / dt
    end
    local tlen = math.sqrt(dx * dx + dz * dz)
    local tx, tz = 0, 0
    local align_z, align_head = 0, 0
    if tlen > 0.05 then
        tx, tz = dx / tlen, dz / tlen
        align_z = ax * tx + az * tz
        align_head = (-ax) * tx + (-az) * tz
    end
    local cling = ctrl.local_pos
    local dfb, dlr, dud, stiff = 0, 0, 0, false
    if cling and prev and prev.fb then
        dfb = cling.fb - prev.fb
        dlr = cling.lr - prev.lr
        dud = cling.ud - prev.ud
        stiff = spd > 4.0 and math.abs(dfb) < 0.02 and math.abs(dlr) < 0.02 and math.abs(dud) < 0.02
    end
    ctrl.live_prev = {
        t = now, x = pos.x, y = pos.y, z = pos.z,
        fb = cling and cling.fb, lr = cling and cling.lr, ud = cling and cling.ud,
    }
    local aim = ctrl.flight_target_world
    local pack = short_name(ctrl.flight_pack)
    local elapsed = now - (ctrl.phase_t or now)
    local face = "still"
    if tlen > 0.05 then
        if align_head > 0.5 then face = "head"
        elseif align_z > 0.5 then face = "axisZ"
        elseif align_head < -0.5 then face = "head_back"
        elseif align_z < -0.5 then face = "axisZ_back"
        else face = "side" end
    end
    local line = string.format(
        "%.3f phase=%s t=%.1f face=%s spd=%.1f pos=%.1f,%.1f,%.1f d=%.1f,%.1f,%.1f alignZ=%.2f alignHead=%.2f stiff=%s cling=%s act=%s mode=%s pack=%s wrap=%s",
        now, tostring(ctrl.phase), elapsed, face, spd,
        pos.x, pos.y, pos.z, dx, dy, dz, align_z, align_head, tostring(stiff),
        cling and string.format("%.2f,%.2f,%.2f", cling.fb, cling.lr, cling.ud) or "none",
        short_name(act0), tostring(ctrl.flight_mode or "none"), pack, tostring(wrap))
    local block = table.concat({
        string.format("clock=%.3f name=%s", now, gname),
        string.format("phase=%s elapsed=%.1f mode=%s pack=%s", tostring(ctrl.phase), elapsed, tostring(ctrl.flight_mode or "none"), pack),
        string.format("act=%s", act0),
        string.format("layer1=%s", act1),
        string.format("pos=%.2f, %.2f, %.2f", pos.x, pos.y, pos.z),
        string.format("delta=%.2f, %.2f, %.2f speed=%.2f wrap=%s", dx, dy, dz, spd, tostring(wrap)),
        string.format("axisZ=%.3f, %.3f head=%.3f, %.3f travel=%.3f, %.3f", ax, az, -ax, -az, tx, tz),
        string.format("align_axisZ=%.2f align_head=%.2f facing=%s", align_z, align_head, face),
        cling and string.format("cling fb=%.2f lr=%.2f ud=%.2f d=%.3f,%.3f,%.3f stiff=%s",
            cling.fb, cling.lr, cling.ud, dfb, dlr, dud, tostring(stiff))
            or "cling=none",
        aim and string.format("aim=%.1f, %.1f, %.1f kind=%s", aim.x, aim.y, aim.z, tostring(ctrl.flight_target_kind or "none"))
            or "aim=none",
        string.format("motion_freeze=%s play_speed=%s", freeze, playspeed),
    }, "\n")
    local flying = ctrl.phase == PHASE.TAKEOFF or ctrl.phase == PHASE.CRUISE
        or ctrl.phase == PHASE.APPROACH or ctrl.phase == PHASE.LAND
    return block, line, flying or stiff or spd > 1.0
end

re.on_frame(function()
    local ok, err = pcall(function()
        local now = os.clock()
        tick_fall_grace(now)
        hud_text = nil
        local cling_any = false
        local saw_griffon = false
        local live_blocks, live_lines = {}, {}
        local summons = _G.SM_Summons or _G.sm_summons
        local processed = 0
        if type(summons) == "table" then
            for chr, store in pairs(summons) do
                if valid_chr(chr) and is_ride_store(store, chr) then
                    local addr = chr:get_address()
                    local ctrl = state[addr]
                    if not ctrl then
                        ctrl = { phase = PHASE.IDLE, phase_t = now, zone = "MID", lateral = "CENTER" }
                        state[addr] = ctrl
                        enter_idle(store, ctrl, now, "register_v83")
                        log_line("REGISTER v83 addr=" .. tostring(addr))
                    end
                    if processed < MAX_CONTROLLERS_PER_UPDATE
                        and now - (ctrl.update_t or -999) >= UPDATE_INTERVAL then
                        ctrl.update_t = now
                        processed = processed + 1
                        local tick_ok, tick_err = pcall(tick_one, chr, store, ctrl, now)
                        if not tick_ok then log_line("TICK_ERR " .. tostring(tick_err)) end
                    end
                    if ctrl.real_cling then cling_any = true end
                    saw_griffon = true
                    local block, line, keep = sample_griffon(chr, ctrl, now)
                    if block then
                        live_blocks[#live_blocks + 1] = block
                        if keep or now - (ctrl.live_hist_t or -999) >= 2.0 then
                            ctrl.live_hist_t = now
                            live_lines[#live_lines + 1] = line
                        end
                    end
                end
            end
        end
        _G._RideGriffonClingActive = cling_any
        if SHOW_CLING_HUD and hud_text and draw and draw.text then
            draw.text(hud_text, 35, 90, 0xFFFFFFFF)
        end
        for addr, ctrl in pairs(state) do
            if not ctrl.chr or not valid_chr(ctrl.chr) then state[addr] = nil end
        end
        if #live_blocks > 0 then
            live_write_latest(table.concat(live_blocks, "\n---\n") .. "\n")
            for i = 1, #live_lines do live_append(live_lines[i]) end
        elseif not saw_griffon and now - live_absent_t >= 1.0 then
            live_absent_t = now
            live_write_latest(string.format("clock=%.3f griffons=0\n", now))
        end
    end)
    if not ok then log_line("FRAME_ERR " .. tostring(err)) end
end)

re.on_draw_ui(function()
    if imgui.tree_node("Ride Griffon Native Flight") then
        imgui.text(hud_text or "Grab 5s → takeoff → hover hold → game flight.")
        imgui.separator()
        imgui.text("After takeoff the griffin uses its own flight AI.")
        imgui.text("No city route. No yaw. Hate stays empty.")
        imgui.tree_pop()
    end
end)

-- Neutralize hit reactions only for a genuinely ridden rideable griffon.
local skip_reaction = false
pcall(function()
    local td = sdk.find_type_definition("app.HitController")
    local m = td and td:get_method("getReactionDamageType(app.HitController.DamageInfo)")
    if not m then return end
    sdk.hook(m, function(args)
        skip_reaction = false
        pcall(function()
            local this = sdk.to_managed_object(args[2])
            local chr = this and this:get_CachedCharacter()
            if not valid_chr(chr) then return end
            local ctrl = state[chr:get_address()]
            if ctrl and ctrl.real_cling and ctrl.store and is_ride_store(ctrl.store, chr) then
                skip_reaction = true
            end
        end)
    end, function(retval)
        if skip_reaction then return sdk.to_ptr(0) end
        return retval
    end)
    log_line("HOOK v83 ridden hit-reaction neutralize installed")
end)

pcall(function()
    log.info("[RideableGriffon] v83 live-track cursor_live_griffon.txt")
end)

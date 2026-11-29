local fx = require("DragonCore.game.actor_fx")
local frame = require("DragonCore.game.frame")
local runtime = require("DragonCore.game.runtime")
local vfx = require("GravityMagic.vfx")

local pack = "gravity_magic"
local magic = "AppSystem/Shell/UserData/HumanShellParamData_JobMagic.user"
local vortex = "AppSystem/ch/ch230/UserData/Shell/ch230VortexRageShellParamData.user"
local seism = "AppSystem/ch/ch254/UserData/ch253_SeismSpellShellParamData.user"
local meteor = "AppSystem/ch/ch230/UserData/Shell/ch310027ShellParamData.user"
local presets = {
    driver = { path = magic, index = 36, duration = 2.2, impact = .45,
        moving = true, cast = { mode = "owner", face = "crosshair", offset = { 0, 1.25, .9 } } },
    wave = { path = vortex, index = 1, duration = .65, ground = "ground",
        cast = { mode = "owner", offset = { 0, 0, 1.1 } } },
    feather = { duration = .88, moving = true },
    crush = { path = seism, index = 1, duration = 1.0, ground = "ground",
        cast = { mode = "target", lock_range = 2.5 } },
    crush_echo = { path = seism, index = 1, duration = 1.0, ground = "ground", render = "crush",
        cast = { mode = "target", offset = { 0, 0, 1.8 } } },
    singularity = { path = vortex, index = 0, duration = 4.0, ground = "ground",
        cast = { mode = "target", lock_range = 2.5 } },
    orbit = { path = meteor, index = 1, duration = 4.0, impact = 1.05, moving = true,
        cast = { mode = "skyfall", lock_range = 2.5, skyfall = { height = 14, spread = 0, camera_relative = false } } },
}

local active, shell_visuals, rendered = {}, {}, {}
local invisible = { 0, 0, 0, 0 }
local trails = 14

-- Only visit effect containers belonging to the damage shells spawned by this pack.
-- DragonCore has already applied the zero tint. finishAll also stops effects with additive materials.
local function suppress_shell_visuals(record, seen)
    local alive = not record.found
    for _, part in ipairs(record.parts) do
        if not part.dead then
            alive = true
            local list = part.efx2 and part.efx2.CreatedEffectDataList
            if list then
                for _, data in pairs(list._items) do
                    if not data then break end
                    local entries = data.list
                    local items = entries and (entries._items or entries.mItems or entries)
                    if items and items.get_elements then
                        for _, effect in ipairs(items:get_elements()) do
                            local address = effect:get_address()
                            if not seen[address] then
                                if not effect.IsFinished then effect:call("finishAll") end
                                seen[address] = true
                            end
                        end
                    end
                end
            end
        end
    end
    return alive
end

local function push_trail(effect, now)
    if effect.last_sample and now - effect.last_sample < 1/45 then return end
    effect.last_sample = now
    if #effect.trail == trails then table.remove(effect.trail, 1) end
    effect.trail[#effect.trail + 1] = effect.pos
end

local function update_effect(effect, now)
    local age = now - effect.born
    if age >= effect.duration then return false end
    local record = effect.record
    if record then
        if not effect.impact then
            effect.pos = record.pos
            if record.hit and effect.preset.impact then
                effect.impact = true
                effect.born, effect.duration = now, effect.preset.impact
            end
        end
    elseif effect.actor:valid() then
        effect.pos = effect.actor.game_object:get_Transform():get_Position()
    else
        return false
    end
    if effect.preset.moving and effect.pos and not effect.impact then push_trail(effect, now) end
    return true
end

local function update()
    local now = runtime.game_time()
    for i = #shell_visuals, 1, -1 do
        local tracked = shell_visuals[i]
        local ok, alive = pcall(suppress_shell_visuals, tracked.record, tracked.seen)
        if not ok or not alive or now - tracked.born > tracked.limit then
            table.remove(shell_visuals, i)
            if not ok then log.warn("[Gravity Magic FX] Shell FX suppression: " .. tostring(alive)) end
        end
    end
    for i = #active, 1, -1 do
        if not update_effect(active[i], now) then table.remove(active, i) end
    end
end

local function draw_effects()
    if #active == 0 or runtime.paused() then return end
    local now = runtime.game_time()
    for _, effect in ipairs(active) do
        if effect.pos then
            local t = math.max(0, now - effect.born)
            local u = math.min(1, t / effect.duration)
            local opacity = math.min(1, (t + .02) / .09, (1-u) / .25)
            effect.render(effect, t, u, opacity)
            if not rendered[effect.style] then
                rendered[effect.style] = true
                log.info("[Gravity Magic FX] Rendered " .. effect.style)
            end
        end
    end
end

local function clear()
    active, shell_visuals = {}, {}
end

local function start_effect(ctx, node)
    if ctx.skill.pack_id ~= pack then return end
    local preset = presets[node.style]
    if not preset or not ctx.actor:valid() then return end

    local now = runtime.game_time()
    local record
    local scale = node.scale or 1
    local lifetime = node.shell_lifetime or 0
    if preset.path then
        local result = ctx.actor:spawn_shell({
            shell = preset.path, shell_id = preset.index, cast = preset.cast, ground = preset.ground,
            attack_rate = node.attack_rate or 1, lifetime = lifetime, scale = scale,
            speed = node.shell_speed or 1, color = invisible,
        }, node.style == "crush_echo" and { aim = ctx.vars.crush_aim } or nil)
        if not (result and result.record) then
            log.warn(("[Gravity Magic FX] %s failed to spawn: %s"):format(node.style,
                tostring(ctx.actor.errors and ctx.actor.errors.spawn_shell)))
            return
        end
        if node.style == "crush" then ctx.vars.crush_aim = result.aim end
        record = result.record
        shell_visuals[#shell_visuals + 1] = {
            record = record, seen = {}, born = now, limit = math.max(12, lifetime + 4),
        }
    end
    active[#active + 1] = {
        style = node.style, render = vfx[preset.render or node.style], preset = preset, born = now,
        duration = preset.duration, actor = ctx.actor, record = record, scale = scale,
        pos = record and record.pos or nil, trail = {},
    }
end

local function setup(api)
    local ok, why = api.register_step("gravity_magic.fx", {
        label = "Gravity Magic FX",
        instant = true,
        fields = {
            style = { type = "string", default = "driver",
                enum = { "driver", "wave", "feather", "crush", "crush_echo", "singularity", "orbit" } },
            attack_rate = { type = "number", default = 1, min = 0, label = "Damage multiplier" },
            shell_lifetime = { type = "number", default = 0, min = 0, label = "Damage shell lifetime (seconds)" },
            shell_speed = { type = "number", default = 1, min = 0, label = "Damage shell speed" },
            scale = { type = "number", default = 1, min = .1, label = "Scale" },
        },
        start = start_effect,
    })
    if not ok then
        log.warn("[Gravity Magic FX] " .. tostring(why))
        return
    end

    api.on("loaded", clear)
    local preload = { magic, vortex, seism, meteor }
    frame.add("pre", pack, function()
        local path = table.remove(preload)
        if not path then return end
        local loaded, err = fx.preload_shell(path)
        if not loaded then log.warn("[Gravity Magic FX] " .. tostring(err)) end
    end)
    frame.add("late", pack, update)
    frame.add("frame", pack, draw_effects)
    frame.add("reset", pack, clear)
    log.info("[Gravity Magic FX] Registered six procedural spell effects")
end

_G.VSB_API_QUEUE = _G.VSB_API_QUEUE or {}
table.insert(_G.VSB_API_QUEUE, setup)

local pack = "gravity_magic"

local function setup(api)
    local skills = api.skills(pack)
    local order = {
        "mass_driver", "repulsion_wave", "featherfall",
        "crushing_field", "singularity", "orbital_collapse",
    }
    local by_id = {}
    local selected, steps, message
    local labels = {
        mass_driver = "Mass Driver", repulsion_wave = "Repulsion Wave",
        featherfall = "Featherfall", crushing_field = "Crushing Field",
        singularity = "Singularity", orbital_collapse = "Orbital Collapse",
    }
    for _, skill in ipairs(skills) do by_id[skill.id] = skill.uuid end
    api.on("step_fired", function(event)
        if event.pack_id == pack and event.uuid == selected then
            steps[#steps + 1] = event.step
        end
    end)
    api.on("skill_end", function(event)
        if event.pack_id == pack and event.uuid == selected then
            message = ("%s: %s [%s]"):format(labels[event.skill], event.reason, table.concat(steps, ", "))
            log.info("[Gravity Magic smoke] " .. message)
            selected = nil
        end
    end)
    re.on_draw_ui(function()
        if not imgui.tree_node("Gravity Magic Smoke Test") then return end
        for _, id in ipairs(order) do
            local uuid = by_id[id]
            if uuid and imgui.button(labels[id]) and not selected then
                selected, steps = uuid, {}
                local function failed(why)
                    message = labels[id] .. ": " .. tostring(why)
                    log.info("[Gravity Magic smoke] " .. message)
                    selected = nil
                end
                local ok, why = api.cast(uuid, { level = 1, free = true, done = function(started, err)
                    if not started then failed(err) end
                end })
                if not ok then failed(why) end
            end
        end
        if message then imgui.text(message) end
        imgui.tree_pop()
    end)
end

_G.VSB_API_QUEUE = _G.VSB_API_QUEUE or {}
table.insert(_G.VSB_API_QUEUE, setup)

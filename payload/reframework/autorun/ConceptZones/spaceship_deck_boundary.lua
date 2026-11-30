local deck = {}

function deck.validate(layout)
    assert(type(layout) == "table", "Missing blue deck bounds")
    for _, key in ipairs({"min_x", "max_x", "min_z", "max_z", "floor_y", "body_inset"}) do
        local value = layout[key]
        assert(type(value) == "number" and math.abs(value) < math.huge, "Invalid blue deck bound " .. key)
    end
    assert(layout.body_inset > 0 and 2 * layout.body_inset < math.min(
        layout.max_x - layout.min_x, layout.max_z - layout.min_z), "Invalid blue deck inset")
    return layout
end

function deck.correction(layout, x, y, z, warp_lift)
    if x >= layout.min_x and x <= layout.max_x and z >= layout.min_z and z <= layout.max_z then return end
    local margin = layout.body_inset
    local inside_x = math.max(layout.min_x + margin, math.min(layout.max_x - margin, x))
    local inside_z = math.max(layout.min_z + margin, math.min(layout.max_z - margin, z))
    return inside_x, math.max(layout.floor_y, y - warp_lift), inside_z
end

return deck

-- Validate one entry against the compiled DD2 collision using the shipped reader.
local collision = dofile(assert(arg[1], "Missing collision reader path."))
local mesh = collision.open(assert(arg[2], "Missing collision mesh path."))
local x, y, z = tonumber(arg[3]), tonumber(arg[4]), tonumber(arg[5])
assert(x and y and z, "Supply DD2 map x, y and z in metres.")
local floor = assert(collision.floor(mesh, x, z, y - 1, y + 1),
    "No collision floor within one metre of the supplied height.")
for _, offset in ipairs({{0.45, 0}, {-0.45, 0}, {0, 0.45}, {0, -0.45}}) do
    local px, pz = x + offset[1], z + offset[2]
    assert(collision.floor(mesh, px, pz, floor - 0.35, floor + 0.35),
        "The entry needs level collision around the player.")
    assert(not collision.blocked(mesh, x, floor + 0.9, z, px, pz),
        "The entry is obstructed. Choose a clear location.")
end
mesh.file:close()
print(("%.8f"):format(floor))

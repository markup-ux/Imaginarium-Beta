-- A read-only query for the triangle BVH in the build's DD2 .mcol.29030 files.
local collision = {}
local PAGE_SIZE = 65536
local MAX_PAGES = 128
local LEAF_BIT = 0x80000000

function collision.open(path)
    local file = assert(io.open(path, "rb"))
    local header = assert(file:read(144))
    if header:sub(1, 4) ~= "MCOL" or header:sub(33, 36) ~= "BVHM" then
        file:close()
        error("Invalid DD2 collision mesh: " .. path)
    end
    local tree_size = string.unpack("<I4", header, 77)
    local tree, vertices, indices = string.unpack("<I8I8I8", header, 81)
    local node_count = (tree_size - 16) // 32
    if node_count < 1 or tree + tree_size > vertices or vertices >= indices then
        file:close()
        error("The collision mesh has no usable triangle hierarchy.")
    end
    return {
        file = file, pages = {}, order = {}, next_page = 1, nodes = node_count,
        tree = 32 + tree + 16, vertices = 32 + vertices, indices = 32 + indices,
    }
end

local function read(mesh, offset, width, format)
    local page_number = offset // PAGE_SIZE
    local index = offset % PAGE_SIZE + 1
    if index + width - 1 > PAGE_SIZE then
        assert(mesh.file:seek("set", offset))
        return string.unpack(format, assert(mesh.file:read(width)))
    end
    local page = mesh.pages[page_number]
    if not page then
        assert(mesh.file:seek("set", page_number * PAGE_SIZE))
        page = assert(mesh.file:read(PAGE_SIZE))
        local slot = mesh.next_page
        local old = mesh.order[slot]
        if old then mesh.pages[old] = nil end
        mesh.pages[page_number], mesh.order[slot] = page, page_number
        mesh.next_page = slot % MAX_PAGES + 1
    end
    return string.unpack(format, page, index)
end

function collision.bounds(mesh)
    local min_x, min_y, min_z, _, max_x, max_y, max_z = read(mesh, mesh.tree, 32, "<fffI4fff")
    return {min_x = min_x, min_y = min_y, min_z = min_z, max_x = max_x, max_y = max_y, max_z = max_z}
end

local function triangle(mesh, leaf)
    local a, b, c = read(mesh, mesh.indices + leaf * 68 + 44, 12, "<I4I4I4")
    local ax, ay, az = read(mesh, mesh.vertices + a * 16, 12, "<fff")
    local bx, by, bz = read(mesh, mesh.vertices + b * 16, 12, "<fff")
    local cx, cy, cz = read(mesh, mesh.vertices + c * 16, 12, "<fff")
    return ax, ay, az, bx, by, bz, cx, cy, cz
end

local function query(mesh, x, z, min_y, max_y, other_x, other_z)
    local node, result = 0, nil
    local min_x, max_x = math.min(x, other_x or x), math.max(x, other_x or x)
    local min_z, max_z = math.min(z, other_z or z), math.max(z, other_z or z)
    while node < mesh.nodes do
        local lx, ly, lz, index, hx, hy, hz = read(mesh, mesh.tree + node * 32, 32, "<fffI4fff")
        local overlaps = min_x <= hx and max_x >= lx and min_z <= hz and max_z >= lz
            and min_y <= hy and max_y >= ly
        if index & LEAF_BIT == 0 then
            node = overlaps and node + 1 or index
        else
            node = node + 1
            if overlaps then
                local ax, ay, az, bx, by, bz, cx, cy, cz = triangle(mesh, index & 0x7fffffff)
                local ux, uy, uz = bx - ax, by - ay, bz - az
                local vx, vy, vz = cx - ax, cy - ay, cz - az
                if not other_x then
                    local det = ux * vz - uz * vx
                    if math.abs(det) > 1e-8 then
                        local u = ((x - ax) * vz - (z - az) * vx) / det
                        local v = (ux * (z - az) - uz * (x - ax)) / det
                        local y = ay + u * uy + v * vy
                        if u >= -1e-5 and v >= -1e-5 and u + v <= 1.00001 and y >= min_y and y <= max_y then
                            result = not result and y or math.max(result, y)
                        end
                    end
                else
                    local dx, dz = other_x - x, other_z - z
                    local px, py, pz = -dz * vy, dz * vx - dx * vz, dx * vy
                    local det = ux * px + uy * py + uz * pz
                    if math.abs(det) > 1e-8 then
                        local tx, ty, tz = x - ax, min_y - ay, z - az
                        local u = (tx * px + ty * py + tz * pz) / det
                        local qx, qy, qz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
                        local v = (dx * qx + dz * qz) / det
                        local t = (vx * qx + vy * qy + vz * qz) / det
                        if u >= 0 and v >= 0 and u + v <= 1 and t >= 0 and t <= 1 then return true end
                    end
                end
            end
        end
    end
    return result
end

function collision.floor(mesh, x, z, min_y, max_y)
    return query(mesh, x, z, min_y, max_y)
end

function collision.blocked(mesh, x, y, z, other_x, other_z)
    return query(mesh, x, z, y, y, other_x, other_z) == true
end

return collision

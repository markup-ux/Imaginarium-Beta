local VFX = {}
local pi, sin, cos, sqrt = math.pi, math.sin, math.cos, math.sqrt
local tau = 2 * pi
local violet, lavender, cyan, white, ink = 0xFF608D, 0xFFB9E4, 0xFFED87, 0xFFF5F8, 0x250B16
local function clamp(x) return math.max(0, math.min(1, x)) end
local function color(rgb, opacity) return rgb | (math.floor(clamp(opacity) * 255 + 0.5) << 24) end
local function point(center, x, y, z) return center + Vector3f.new(x, y, z) end
local function polar(center, angle, radius, height)
    return point(center, cos(angle) * radius, height, sin(angle) * radius)
end
local function project(p) return draw.world_to_screen(p) end

local function stroke(a, b, rgb, opacity, width)
    if not a or not b or opacity <= 0 then return end
    local dx, dy = b.x - a.x, b.y - a.y
    local len = sqrt(dx * dx + dy * dy)
    if len < 0.1 or len > 600 then return end
    local x, y = -dy / len * width, dx / len * width
    draw.filled_quad(a.x+x, a.y+y, b.x+x, b.y+y, b.x-x, b.y-y, a.x-x, a.y-y, color(rgb, opacity))
end

local function light(a, b, rgb, opacity, width)
    stroke(a, b, rgb, opacity * 0.15, width * 4)
    stroke(a, b, rgb, opacity * 0.38, width * 1.9)
    stroke(a, b, white, opacity * 0.82, width * 0.58)
end

local function curve(steps, sample, rgb, opacity, width)
    local prev = project(sample(0))
    for i = 1, steps do
        local next_point = project(sample(i / steps))
        light(prev, next_point, rgb, opacity, width)
        prev = next_point
    end
end

local function arc(center, radius, height, start, sweep, rgb, opacity, width, aspect)
    curve(math.max(6, math.ceil(32 * math.abs(sweep) / tau)), function(u)
        local a = start + u * sweep
        return point(center, cos(a) * radius, height, sin(a) * radius * (aspect or 1))
    end, rgb, opacity, width)
end

local function gem(p, size, rgb, opacity, angle)
    if not p or opacity <= 0 or size < 0.7 then return end
    local ux, uy = cos(angle) * size, sin(angle) * size
    local vx, vy = -uy * .36, ux * .36
    draw.filled_circle(p.x, p.y, size * 1.45, color(rgb, opacity * .12), 12)
    draw.filled_quad(p.x+ux, p.y+uy, p.x+vx, p.y+vy,
        p.x-ux, p.y-uy, p.x-vx, p.y-vy, color(rgb, opacity))
end

local function orb(center, radius, opacity)
    local p, edge = project(center), project(point(center, 0, radius, 0))
    if not p or not edge then return end
    local r = math.min(105, math.max(2, sqrt((edge.x-p.x)^2 + (edge.y-p.y)^2)))
    draw.filled_circle(p.x, p.y, r * 1.55, color(violet, opacity * .10), 32)
    draw.filled_circle(p.x, p.y, r * 1.18, color(violet, opacity * .28), 32)
    draw.filled_circle(p.x, p.y, r, color(ink, opacity * .98), 32)
    draw.outline_circle(p.x, p.y, r, color(lavender, opacity * .85), 32)
    gem(p, r * .72, white, opacity * .65, -.4)
end

local function trail(e, rgb, opacity, width)
    for i = 2, #e.trail do
        local density = i / #e.trail
        light(project(e.trail[i-1]), project(e.trail[i]), rgb, opacity * density^2, width * density)
    end
end

function VFX.driver(e, t, u, fade)
    trail(e, cyan, fade, 2.5)
    if e.impact then
        arc(e.pos, .22 + u * 1.3, .12, t * 2, tau, cyan, fade, 1.2)
        for i = 1, 8 do
            gem(project(polar(e.pos, i * tau / 8, .3 + u * 1.8, .12 + sin(u*pi) * .65)),
                6 * fade, lavender, fade, i * .62)
        end
        return
    end
    orb(e.pos, .23, fade)
    for i = 1, 5 do
        local a = t * 18 + i*tau/5
        gem(project(polar(e.pos, a, .38, sin(a)*.24)), 5.5 * fade, cyan, fade, a)
    end
end

function VFX.wave(e, t, u, fade)
    local radius = .25 + 3.5 * (1 - (1 - u)^2)
    for i = 0, 2 do
        local r = math.max(.15, radius - i*.35)
        arc(e.pos, r, .12 + i*.13, .35*i + t*.8, tau, i == 1 and cyan or violet,
            fade * (1 - i*.23), 2 - i*.3)
    end
    for i = 1, 15 do
        local a = i*tau/15
        gem(project(polar(e.pos, a, radius*1.06, .2 + sin(u*pi)*(.1 + .22*(i%3)))),
            7 * fade, lavender, fade * .8, a)
    end
end

function VFX.feather(e, t, u, fade)
    trail(e, lavender, fade * .45, 2.0)
    for i = 0, 1 do
        local a = t * (i == 0 and 7 or -8) + i * pi
        arc(e.pos, .82 + i*.22, .2 + i*.42, a, pi * 1.22, i == 0 and cyan or lavender, fade, 1.65)
        arc(e.pos, .82 + i*.22, .2 + i*.42, a + pi, pi * .43, lavender, fade * .55, 1)
    end
    for i = 1, 14 do
        local a = i * 2.4 + t * 2.8
        local fall = (i * .193 + t * 1.5) % 1
        gem(project(polar(e.pos, a, .55 + fall*.58, .85 - fall*1.7)),
            6.5 * (1 - fall), cyan, fade * (1 - fall), a * .6)
    end
end

function VFX.crush(e, t, u, fade)
    local size = e.scale
    local pinch = u < .42 and (1 - u/.42) or 0
    local flare = math.max(0, (u-.36)/.64)
    local radius = (.52 + 2.45*pinch + 1.05*flare) * size
    arc(e.pos, radius, .12, -t*.8, tau, lavender, fade, 2.0)
    for i = 1, 8 do
        local a = i*tau/8
        local foot = polar(e.pos, a, radius, .14)
        local tip = polar(e.pos, a + .12, radius*.68, .25 + sin(u*pi)*2.25*size)
        light(project(foot), project(tip), violet, fade, 1.45)
        gem(project(tip), 8 * sin(u*pi), white, fade, -a)
    end
    if flare > 0 then arc(e.pos, (.5+2.8*flare)*size, .10, 0, tau, cyan, fade*.8, 1.3) end
end

function VFX.singularity(e, t, u, fade)
    local center = point(e.pos, 0, 1.15, 0)
    local swell = math.min(1, .2 + t * 2.9)
    for arm = 0, 2 do
        curve(24, function(s)
            local a = t*3.7 + arm*tau/3 + s*1.5*pi
            return polar(center, a, swell * (2.8 - 2.45*s), .22*sin(a) + (1-s)*.28)
        end, arm == 1 and cyan or violet, fade * .9, 2)
    end
    orb(center, swell * .43, fade)
    for i = 1, 18 do
        local phase = (t*.9 + i*.19) % 1
        local a = t*5.3 + i*tau/18 + phase*pi
        gem(project(polar(center, a, swell*(2.9 - phase*2.4), sin(a)*(.15+phase*.4))),
            5.2, lavender, fade*(.35 + .6*phase), a)
    end
end

function VFX.orbit(e, t, u, fade)
    if e.impact then
        local radius = .35 + 5.1 * (1 - (1-u)^2)
        arc(e.pos, radius, .12, t * .9, tau, cyan, fade, 2.6)
        arc(e.pos, radius*.70, .20, t * -.9, tau, violet, fade*.80, 1.6)
        for i = 1, 12 do
            local a = i*tau/12
            local shard = polar(e.pos, a, (.3+u*3.2), .15 + (i%3+1)*.7*sin(u*pi))
            gem(project(shard), 11 * fade, lavender, fade, a + t*3)
        end
        return
    end
    trail(e, violet, fade, 5.5)
    orb(e.pos, .56, fade)
    for i = 1, 3 do
        local a = t*7 + i*tau/3
        arc(e.pos, .82, .18*sin(a), a, pi*.62, cyan, fade, 2)
    end
end

return VFX

-- North-up camp maps. The triangles and rings come from the server's local
-- terrain and roaming polygons. They describe areas, never live monster dots.
local F = require('core.foundations')
local Map = {}
local atan2 = math.atan2 or math.atan
local C = F.u32
local ink, ground, edge = 0xff18110c, 0xff554330, 0xff887053
local grass, mint = 0xba347013, 0xff90ffab
local directions = { 'east', 'northeast', 'north', 'northwest', 'west', 'southwest', 'south', 'southeast' }

-- Even/odd crossings include islands and exclude holes. Use the nearest
-- point on any edge for a bearing, not a route through terrain.
function Map.guide(spot, x, z, live)
    local inside, best, dx, dz = false, math.huge
    for _, ring in ipairs(spot.pack.edges) do
        for i = 3, #ring, 2 do
            local ax, az = ring[i-2], ring[i-1]
            local bx, bz = ring[i], ring[i+1]
            local u, v = bx-ax, bz-az
            if (az > z) ~= (bz > z) and x < ax + u*(z-az)/v then inside = not inside end
            local len = u*u + v*v
            if len > 0 then
                local t = math.max(0, math.min(1, ((x-ax)*u + (z-az)*v)/len))
                local a, b = ax + u*t - x, az + v*t - z
                local d = a*a + b*b
                if d < best then best, dx, dz = d, a, b end
            end
        end
    end
    if inside or best < 0.000001 then
        return live and 'In hunting area' or 'You land in the hunting area'
    end
    if best < 1 then
        return live and 'At the edge' or 'You land at the edge of the hunting area'
    end
    local dir = directions[math.floor(atan2(dz, dx)*4/math.pi + 0.5) % 8 + 1]
    local distance = math.floor(math.sqrt(best) + 0.5)
    if live then return string.format('Hunt area  %dy %s', distance, dir) end
    return string.format('Hunt area  %d yalm%s %s of landing', distance, distance == 1 and '' or 's', dir)
end

-- Pick a label anchor inside a broad triangle away from the arrow. The
-- bounding box centre can be in a wall or outside a curved hunting area.
local function huntAnchor(points, start)
    local best, anchor = -1
    for i = 1, #points, 3 do
        local a, b, c = points[i], points[i+1], points[i+2]
        local x, y = (a[1]+b[1]+c[1])/3, (a[2]+b[2]+c[2])/3
        local area = math.abs((b[1]-a[1])*(c[2]-a[2]) - (b[2]-a[2])*(c[1]-a[1]))
        local score = math.sqrt(area) * ((x-start[1])^2 + (y-start[2])^2)
        if score > best then best, anchor = score, {x, y} end
    end
    return anchor
end

-- Zoom changes the world bounds, keeping the same north-up projection for
-- terrain, target rings, player and exit. Camp crops the middle of Area.
local function project(cache, spot, info, zoom, cx, cy, width)
    if cache and cache.spot == spot and cache.zoom == zoom and cache.x == cx and cache.y == cy and cache.width == width then
        return cache
    end
    local view = zoom == 1 and info.zone or zoom == 2 and info.area or spot
    local tile = zoom == 1 and info.zone or info.area
    local uv, crop = tile.uv, (1 - view.width/tile.width)/2
    local du, dv = (uv[3]-uv[1])*crop, (uv[4]-uv[2])*crop
    local scale = width / view.width
    local function point(x, z)
        return {cx + (x-view.cx)*scale, cy - (z-view.cz)*scale}
    end
    local function points(values)
        local out = {}
        for i = 1, #values, 2 do out[#out+1] = point(values[i], values[i+1]) end
        return out
    end
    local function layer(shape)
        local edges = {}
        for _, ring in ipairs(shape.edges) do edges[#edges+1] = points(ring) end
        return {fill = points(shape.fill), edges = edges}
    end
    local start, pack = point(spot.x, spot.z), layer(spot.pack)
    return {spot=spot, x=cx, y=cy, width=width, scale=scale, point=point, landing=start,
        zoom=zoom, tile=tile.sheet, uv0={uv[1]+du, uv[2]+dv}, uv1={uv[3]-du, uv[4]-dv},
        exit=info.exit and point(info.exit.x, info.exit.z),
        land=layer(spot.land), pack=pack, anchor=huntAnchor(pack.fill, start),
        landingCue=Map.guide(spot, spot.x, spot.z)}
end

local function layer(dl, shape, fill, stroke, thickness)
    local pts = shape.fill
    if fill then
        for i = 1, #pts, 3 do dl:AddTriangleFilled(pts[i], pts[i+1], pts[i+2], fill) end
    end
    for _, line in ipairs(shape.edges) do
        for i = 2, #line do dl:AddLine(line[i-1], line[i], stroke, thickness) end
    end
end

local function terrain(dl, g, s, prefs)
    local w, h = g.width/2, g.width/2.8
    local a, b = {g.x-w, g.y-h}, {g.x+w, g.y+h}
    dl:AddRectFilled(a, b, ink)
    local style = prefs.color and 'camp_color_' or 'camp_gray_'
    -- Each sheet occupies ~14 MiB on the device. Only one Camps view is
    -- submitted per frame, so keep just its sheet in the shared asset cache.
    local assets, key = prefs.assets, style .. g.tile
    local old = prefs.sheet
    if old and old ~= key and assets and assets.textures and assets.textures[old]
        and vana and vana.soulspire and vana.soulspire.free_texture then
        vana.soulspire.free_texture(assets.textures[old])
        assets.textures[old], assets.dims[old], assets.status[old] = nil, nil, nil
    end
    prefs.sheet = key
    local tex = assets and assets:load_texture(key)
    if tex and dl.AddImage then
        dl:AddImage(tex, a, b, g.uv0, g.uv1)
        if g.zoom == 3 then
            layer(dl, g.land, nil, prefs.color and 0xff99c5e2 or 0xffababab, 1.1*s)
        end
    elseif g.zoom ~= 3 then
        return false
    else
        layer(dl, g.land, ground, edge, s)
    end
    layer(dl, g.pack, grass, mint, 1.8*s)
    dl:AddRect(a, b, C.border_strong, 0, 0, 1)
    return true
end

local function arrow(dl, center, angle, color, s)
    local dx, dy = math.cos(angle), math.sin(angle)
    local function offset(f, r)
        return {center[1] + (dx*f - dy*r)*s, center[2] + (dy*f + dx*r)*s}
    end
    dl:AddCircleFilled(center, 12*s, ink, 24)
    dl:AddCircle(center, 12*s, color, 24, 1.6*s)
    dl:AddTriangleFilled(offset(15,0), offset(-7,-7), offset(-7,7), color)
    dl:AddTriangleFilled(offset(-2,0), offset(-8,-5), offset(-8,5), ink)
end

-- Put the two callouts on opposite sides, with short leaders to their
-- anchors. Keep the north marker and scale bar clear.
local function label(imgui, dl, g, p, side, title, color, s)
    local tw, th = F.measureText(imgui, title, 0.92*s)
    local w, h = tw+18*s, th+9*s
    local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
    local x = clamp(p[1] + side*(30*s+w/2), g.x-g.width/2+w/2+5*s, g.x+g.width/2-w/2-5*s)
    local y = clamp(p[2] + (p[2] < g.y and -1 or 1)*37*s, g.y-g.width/2.8+26*s+h/2, g.y+g.width/2.8-26*s-h/2)
    if math.abs(x-p[1]) < w/2+18*s and math.abs(y-p[2]) < h/2+18*s then
        y = p[2] + (p[2] < g.y and 1 or -1)*(h/2+23*s)
    end
    local endPoint = {clamp(p[1],x-w/2,x+w/2), clamp(p[2],y-h/2,y+h/2)}
    dl:AddLine(p, endPoint, ink, 3*s)
    dl:AddLine(p, endPoint, color, 1.3*s)
    local a, b = {x-w/2,y-h/2}, {x+w/2,y+h/2}
    dl:AddRectFilled(a,b,ink,4*s)
    dl:AddRect(a,b,color,4*s,0,1)
    F.drawShadowText(imgui, dl, x, y-th/2, title, color, 0.92*s, 'c')
end

function Map.preview(imgui, dl, prefs, spot, info, x, y, w, h, s)
    local g = project(prefs.geometry, spot, info, prefs.zoom, x+w/2, y+h/2, math.min(w,h*1.4))
    g.cue = g.landingCue
    if not terrain(dl, g, s, prefs) then
        g.cue = 'Switch to Camp for the local map.'
        F.drawShadowText(imgui, dl, g.x, g.y-9*s, 'Terrain missing. Run Sync / Repair.', C.warning, s, 'c')
        return g
    end
    if g.zoom == 1 then
        local away = g.exit and g.exit[1] or g.x
        label(imgui, dl, g, g.landing, g.landing[1] > away and 1 or -1, 'Camp', C.soul_gold_bright, s)
        dl:AddCircleFilled(g.landing, 7*s, ink, 24)
        dl:AddCircle(g.landing, 7*s, C.soul_gold_bright, 24, 2*s)
        dl:AddCircleFilled(g.landing, 3*s, C.soul_gold_bright, 16)
        g.cue = 'Zone overview   All floors'
        if g.exit then
            local close = (g.exit[1]-g.landing[1])^2 + (g.exit[2]-g.landing[2])^2 < (14*s)^2
            if close then
                dl:AddCircle(g.landing, 11*s, C.aether_cyan, 24, 2*s)
                g.cue = 'Camp near exit to '..info.exit.name
            else
                dl:AddCircleFilled(g.exit, 6*s, ink, 16)
                dl:AddCircle(g.exit, 4.5*s, C.aether_cyan, 16, 2.5*s)
                g.cue = 'Blue ring   Exit to '..info.exit.name
            end
        end
    else
        local side = g.landing[1] < g.anchor[1] and -1 or 1
        -- On small Area views keep the arrow tip clear of the hunt marker.
        local distance = math.sqrt((g.anchor[1]-g.landing[1])^2 + (g.anchor[2]-g.landing[2])^2)
        local markerScale = math.min(s, distance/20)
        label(imgui, dl, g, g.anchor, -side, 'Hunt area', mint, s)
        dl:AddCircleFilled(g.anchor, 4.5*markerScale, ink, 16)
        dl:AddCircleFilled(g.anchor, 3*markerScale, mint, 16)
        label(imgui, dl, g, g.landing, side, 'Landing', C.soul_gold_bright, s)
        arrow(dl, g.landing, spot.rot*math.pi/128, C.soul_gold_bright, markerScale)
    end
    local nx, ny = g.x + g.width/2 - 18*s, g.y - g.width/2.8 + 13*s
    F.drawShadowText(imgui, dl, nx-12*s, ny-7*s, 'N', C.white, 0.9*s, 'r')
    dl:AddTriangleFilled({nx,ny-7*s},{nx-5*s,ny+6*s},{nx+5*s,ny+6*s},C.white)
    local bx, by = g.x - g.width/2 + 11*s, g.y + g.width/2.8 - 13*s
    local units = g.zoom == 1 and 200 or g.zoom == 2 and 50 or 20
    local ex = bx + units*g.scale
    dl:AddLine({bx,by},{ex,by},C.white,2)
    for _, px in ipairs({bx,ex}) do dl:AddLine({px,by-4*s},{px,by+3*s},C.white,1.5) end
    F.drawShadowText(imgui, dl, ex+7*s, by-7*s, units..' y', C.white, 0.86*s)
    return g
end

-- Passive background draw list. No ImGui window, mouse capture or new input lease.
function Map.minimap(imgui, trip, prefs)
    if not imgui.GetBackgroundDrawList or (imgui.GetVisible and not imgui.GetVisible()) then return end
    local vw, vh = F.getViewportSize(imgui)
    local w = math.floor(math.min(290, math.max(204, vh*0.235), vw*0.34, vh*0.46))
    if w < 160 then return end
    local h, x, y = w/1.4, vw-w-24, math.floor(vh*0.10)
    local g = project(trip.geometry, trip.spot, trip.info, 3, x+w/2, y+h/2, w)
    trip.geometry = g
    local dl = imgui.GetBackgroundDrawList()
    if not dl then return end
    local function text(tx, ty, label, color, align, limit)
        F.drawShadowText(imgui, dl, tx, ty, F.fitText(imgui, label, limit, 1), color, 1, align)
    end
    dl:AddRectFilled({x-6,y-30}, {x+w+6,y+h+30}, 0xec16100b, 6)
    text(x+2, y-24, trip.spot.mob, mint, 'l', w-34)
    text(x+w-2, y-24, 'N', C.white, 'r', 28)
    terrain(dl, g, 0.8, prefs)
    local p = g.point(trip.x, trip.z)
    if (p[1]-g.landing[1])^2 + (p[2]-g.landing[2])^2 > 14^2 then
        dl:AddCircleFilled(g.landing, 4, ink, 12)
        dl:AddCircle(g.landing, 4, C.soul_gold_bright, 12, 1.5)
    end
    arrow(dl, p, trip.heading, C.aether_cyan, 0.72)
    text(x+2, y+h+6, 'You', C.aether_cyan, 'l', 36)
    text(x+w-2, y+h+6, trip.cue, C.white, 'r', w-40)
end

return Map

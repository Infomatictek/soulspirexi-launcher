-- Run in the assembled VanaCore add-on. Drive the actual hub and wire format.
local handlers, packets, now = {}, {}, 1
local player, zone, status = 321, 118, 0
local me = { id=player, index=77, x=0, y=0, z=1000, heading=0 }
local settings, saves, seen = {}, 0, {}
addon = {}
vana = {
    time = { clock = function() return now end },
    events = { on = function(key, fn) handlers[key] = fn end },
    imgui = { GetIO = function() return {} end },
    game = {
        world = function() return {} end,
        self = function() return player, zone, 1, 10, 0, 0, status end,
        entity_by_id = function(id) seen[id] = (seen[id] or 0)+1; return me end,
        entity = function(idx) if idx == me.index then return me end end,
    },
    settings = { register = function(t)
        if t.name == 'soulspire_core' then
            settings = t.defaults
            return {data=settings, save=function() saves=saves+1 end}
        end
    end },
    soulspire = { enabled = function() return true end },
    packets = { inject = function(incoming, id, data)
        if id ~= 0x0B5 then return end
        assert(not incoming and data:byte(5) == 0x18 and #data % 4 == 0)
        packets[#packets+1] = data:match('^......([^%z]+)')
    end },
}
local core = dofile('soulspire_core.lua')
handlers.load()
local focus = core.get_state().focus
assert(not handlers.text_out({ message = '!camp menu' }))
assert(not handlers.text_out({ message = '!camp go' }))
assert(not handlers.command({ command = '/camp' }))
assert(handlers.text_out({ message = '!camp' }))
local camps = focus:active_module().controller
assert(focus:active_module().id == 'camps')
camps:tick()
assert(packets[1] == '!camp ui 1001 auto.0.0.1.2', packets[1])
local function response(msg, injected)
    local data = string.rep('\0',4)..string.char(29,0,100,0)..'_SS_CAMP'..string.rep('\0',7)..'C1|'..msg..'\0'
    assert(handlers.packet_in({id=0x017, data=data, size=#data, injected=injected}))
end
local ok = '|ok|solo|10|10|0|1|1|1|0|17219919|17256501|1|2|3|3|2'
response('1000'..ok)
response('1001'..ok,true)
assert(not camps.offer)
response('1001'..ok)
assert(camps.offer and camps.offer.level == 10)
local F = require('core.foundations')
local Map = require('modules.camp_map')
local ring = {pack={edges={{0,0,10,0,10,10,0,10,0,0},{3,3,3,7,7,7,7,3,3,3}}}}
assert(Map.guide(ring, 2, 4, true) == 'In hunting area')
assert(Map.guide(ring, 5, 5, true):find('2y'))
assert(Map.guide(ring, 2, -5, true):find('5y north'))
assert(Map.guide(ring, -1, 4, false) == 'Hunt area  1 yalm east of landing')
local hit, labels, tris, image, boxes = nil, {}, 0, nil, {}
local function noop() end
local dl = {
    AddRect = noop, AddLine = noop, AddCircle = noop, AddCircleFilled = noop, AddRectFilled = noop,
    AddTriangleFilled = function(_,a,b,c)
        for _, p in ipairs({a,b,c}) do
            assert(p[1] >= 0 and p[1] <= 1000 and p[2] >= 0 and p[2] <= 520)
        end
        tris = tris+1
    end,
    AddImage = function(_,texture,a,b,u,v)
        assert(0 <= u[1] and u[1] < v[1] and v[1] <= 1)
        assert(0 <= u[2] and u[2] < v[2] and v[2] <= 1)
        image = texture
    end,
    AddText = function(_,_,_,str) labels[str] = true end,
}
local ui = { SetCursorScreenPos = noop, InvisibleButton = function(id) return id == hit end }
local function draw(button)
    hit = button and '##camp_'..button or nil
    camps:draw(ui,dl,F,{uiScale=1},0,0,1000,520)
end
assert(not camps.minimap and camps.color and camps.zoom == 3 and not camps.trip)
local freed = {}
vana.soulspire.free_texture = function(texture) freed[#freed+1] = texture end
camps.assets = {textures={}, dims={}, status={}, load_texture=function(self,key)
    if self.textures[key] then return self.textures[key] end
    local file = assert(io.open('assets/'..key..'.png','rb'))
    assert(file:read(8) == '\137PNG\r\n\26\n')
    file:close()
    self.textures[key], self.dims[key], self.status[key] = key, {1960,1800}, 'loaded'
    return key
end}
draw()
assert(labels['Landing'] and labels['Hunt area'] and labels['You land in the hunting area'])
assert(image:find('camp_color_'))
local assets = camps.assets
camps.assets = nil
draw('zoom1')
assert(labels['Terrain missing. Run Sync / Repair.'] and camps.geometry.cue:find('Switch to Camp'))
draw('zoom3')
assert(camps.geometry.cue == 'You land in the hunting area')
camps.assets = assets
draw('zoom1')
assert(camps.zoom == 1 and camps.geometry.cue:find('Valkurm Dunes'))
ui.IsMouseHoveringRect = function() return true end
ui.GetIO = function() return {MouseWheel=1} end
draw()
assert(camps.zoom == 2)
ui.IsMouseHoveringRect = function() return false end
local previous, releases = image, #freed
draw('color')
assert(#freed == releases+1 and freed[#freed] == previous)
assert(not assets.textures[previous] and not assets.dims[previous] and not assets.status[previous])
assert(assets.textures[image] == image)
draw()
assert(#freed == releases+1)
assert(camps.zoom == 2 and image:find('camp_gray_') and not settings.camp_color)
draw('minimap')
assert(camps.minimap and settings.camp_minimap and saves >= 2 and not camps.trip)
local saved = require('modules.camps').new(function() return now end,settings)
assert(saved.minimap and not saved.color and not saved.trip)
focus:handle_action('confirm')
assert(not camps.minimap and not settings.camp_minimap and not camps.confirming)
focus:handle_action('up')
focus:handle_action('confirm')
assert(camps.color and settings.camp_color)
focus:handle_action('up')
focus:handle_action('right')
assert(camps.zoom == 3 and not camps.trip and #packets == 1)
assert(tris > 3 and labels['Konschtat Highlands'])
draw('choice2')
assert(camps.selected == 2 and #packets == 1)
draw('review')
assert(camps:has_modal() and #packets == 1)
focus:handle_action('cancel')
assert(not camps.confirming and focus:is_hub_open())
draw('next1')
draw('next1')
now = now+0.3
camps:tick()
assert(packets[2] == '!camp ui 1002 auto.12.0.1.2')
draw('field3')
now = now+0.3
camps:tick()
assert(packets[3] == '!camp ui 1003 auto.12.1.1.2')
response('1002'..ok)
assert(not camps.offer)
response('1003|ok|duo|12|10|1|3|0|2|1|17195428|0|1|1|2|0|2')
draw()
assert(labels['In rain, Water Elementals can aggro magic'])
assert(labels['Hunt area  38 yalms north of landing'])
focus:handle_action('down')
focus:handle_action('confirm')
assert(camps.confirming and not camps.accept)
focus:handle_action('right')
focus:handle_action('confirm')
focus:handle_action('confirm')
assert(#packets == 4 and packets[4] == '!camp pick 1003 17195428')
response('1003|expired')
assert(not camps.trip)
assert(camps.error and not camps.offer)
draw('retry')
camps:tick()
response('1004|denied')
assert(camps.error and not camps.offer)
focus:handle_action('cancel')
assert(not focus:is_hub_open() and not camps.active)
assert(handlers.command({command='/camps'}))
camps:tick()
response('1005'..ok)
local ids = camps.offer.ids
local n, inside, zones = 0, 0, {}
local function overlaps(a, b, gap)
    return math.max(a[1],b[1]) <= math.min(a[3],b[3])+gap and math.max(a[2],b[2]) <= math.min(a[4],b[4])+gap
end
local function point(p) return {p[1],p[2],p[1],p[2]} end
for id, spot in pairs(camps.offer.maps) do
    ids[1] = id
    assert(#spot.pack.fill > 0 and #spot.land.fill > 0)
    local info = camps.offer.terrain[id]
    assert(info.zoneId == math.floor(id/4096)%4096 and info.exit.name and info.minY < info.maxY)
    assert(info.area.cx == spot.cx and info.area.cz == spot.cz and info.area.width > spot.width)
    assert(info.zone.width > info.area.width)
    zones[info.zoneId] = true
    if Map.guide(spot,spot.x,spot.z,true) == 'In hunting area' then inside = inside+1 end
    for zoom=1,3 do
        camps.zoom = zoom
        draw()
        local g = camps.geometry
        assert(g.spot == spot and g.zoom == zoom)
        assert(math.abs(g.landing[1]-g.x) < g.width/2 and math.abs(g.landing[2]-g.y) < g.width/2.8)
        if zoom == 1 then
            assert(math.abs(g.exit[1]-g.x) < g.width/2 and math.abs(g.exit[2]-g.y) < g.width/2.8)
        end
        boxes = {}
        dl.AddRectFilled = function(_,a,b,_,r)
            if r then table.insert(boxes,{a[1],a[2],b[1],b[2]}) end
        end
        local radii = {}
        dl.AddCircleFilled = function(_,center,r)
            radii[center] = math.max(radii[center] or 0,r)
        end
        g = Map.preview(ui,dl,camps,spot,info,0,0,400,211,1)
        dl.AddRectFilled, dl.AddCircleFilled = noop, noop
        if zoom == 1 then
            assert(not overlaps(boxes[1],point(g.exit),5),id)
        else
            local separation = math.sqrt((g.landing[1]-g.anchor[1])^2+(g.landing[2]-g.anchor[2])^2)
            assert(radii[g.landing]*15/12 + radii[g.anchor] < separation, id)
            assert(#boxes == 2 and not overlaps(boxes[1],boxes[2],1),id)
            for _,box in ipairs(boxes) do
                assert(not overlaps(box,point(g.landing),13) and not overlaps(box,point(g.anchor),4),id)
            end
        end
    end
    n = n + 1
end
local count = 0
for _ in pairs(zones) do count = count+1 end
assert(n == 152 and count == 56 and inside == 87)
ids[1] = 17219919
draw('review')
draw('warp')
assert(packets[#packets] == '!camp pick 1005 17219919')
local beforeTravel = #packets
assert(not camps.trip)
response('1005|travel')
assert(not focus:is_hub_open() and camps.trip.spot.mob == 'Rock Eater')
local mapDraws = 0
vana.imgui.GetIO = function() return {DisplaySize={x=1000,y=520}} end
vana.imgui.GetBackgroundDrawList = function() mapDraws=mapDraws+1; return dl end
local function frame()
    now = now + 0.2
    handlers.present()
end
local function packet(id)
    handlers.packet_in({id=id, data=string.rep(string.char(0),64), size=64})
end
frame()
assert(not seen[player] and mapDraws == 0)
assert(handlers.command({command='/camps map on'}))
assert(not focus:is_hub_open() and camps.minimap and #packets == beforeTravel)
frame()
assert(mapDraws == 0)
packet(0x00B)
zone = 108
me.x,me.y = camps.trip.spot.x, camps.trip.spot.z
frame()
assert(mapDraws == 0 and camps.trip)
packet(0x00A)
handlers.zone_change({zone=zone})
frame()
assert(mapDraws == 0) -- same horizontal position on a different floor
me.z = (camps.trip.info.minY + camps.trip.info.maxY) / 2
frame()
assert(camps.trip.arrived and mapDraws == 1 and labels['You'] and labels['In hunting area'])
vana.imgui.GetVisible = function() return false end
frame()
assert(mapDraws == 1)
vana.imgui.GetVisible = nil
local scanCount = seen[player]
local oldY = camps.trip.geometry.point(me.x,me.y)[2]
me.y,me.heading = me.y + 1, 0.3
frame()
assert(seen[player] == scanCount and camps.trip.heading == 0.3 and mapDraws == 2)
assert(camps.trip.geometry.point(camps.trip.x,camps.trip.z)[2] < oldY)
assert(handlers.command({command='/camps map'}))
frame()
assert(mapDraws == 2 and not camps.minimap)
assert(handlers.command({command='/camps map on'}))
status = 4
frame()
status = 0
me.status_server = 4
frame()
me.status_server = 0
me.x = 10000
frame()
assert(mapDraws == 2)
me.x = camps.trip.spot.x
frame()
assert(mapDraws == 3)
packet(0x00B)
assert(not camps.trip)
packet(0x00A)
assert(handlers.command({command='/camps map off'}))
assert(not camps.minimap and not focus:is_hub_open())
handlers.command({command='/camps'})
camps:tick()
now = now+7
camps:tick()
assert(camps.error)
draw('retry')
camps:tick()
response('1007'..ok)
focus:handle_action('details')
assert(focus.help_open)
focus:handle_action('cancel')
assert(not focus.help_open)
draw('choice2')
assert(camps.row == 5 and camps.selected == 2)
now = now + 86
camps:tick()
assert(camps.error and not camps.offer)
draw('retry')
camps:tick()
response('1008'..ok)
assert(camps.selected == 1 and camps.row == 4)
focus:handle_action('down')
assert(camps.selected == 2 and camps.row == 5)
draw('review')
local sent = #packets
now = now + 86
draw('warp')
assert(camps.error and #packets == sent)
draw('retry')
camps:tick()
response('1009|ko')
assert(camps.error:find('alive'))
draw('retry')
camps:tick()
response('1010|empty')
draw('auto')
camps:tick()
assert(packets[#packets] == '!camp ui 1011 auto.0.0.1.2')
handlers.packet_in({id=0x00B, data=string.rep(string.char(0),32), size=32})
assert(not camps.active and not focus:is_hub_open())
response('1011'..ok)
for _, cmd in ipairs({'/camps','/ss camps','/soulspire camps'}) do
    assert(handlers.command({command=cmd}))
end
assert(not camps.active and not camps.offer)
handlers.zone_change()
assert(not camps.active)


-- Same-zone travel has no zone packets. A mismatched zone or logout still
-- clears the current guide, leaving only display preferences behind.
packet(0x00A)
local function same_zone()
    handlers.command({command='/camps'})
    camps:tick()
    response(camps.serial..ok)
    draw('review')
    draw('warp')
    response(camps.serial..'|travel')
    frame()
    assert(camps.trip and camps.trip.arrived)
end
-- While the minimap is off a later same-zone transition must still clear it.
same_zone()
packet(0x00B)
packet(0x00A)
handlers.zone_change({zone=zone})
assert(not camps.trip)
-- Paged choices and every manual group size use the same private protocol.
handlers.command({command='/camps'})
camps:tick()
local paged = '|ok|full|70|70|1|6|0|6|0|17481771|17481750|1|3|3|4|2'
camps.party = true
response(camps.serial..paged)
draw()
assert(camps.offer.mode == 'Full (6)' and camps.offer.pages == 2 and camps.offer.sizes[1] == 3)
local old = camps.serial
labels = {}
draw('nextPage')
assert(labels['Checking camps...'])
assert(not camps.offer and not camps.confirming)
camps:tick()
assert(packets[#packets] == '!camp ui '..camps.serial..' auto.0.1.2.2')
response(old..paged)
assert(not camps.offer)
response(camps.serial..'|ok|full|70|70|1|6|0|6|0|17481742|0|2|3|2|0|2')
assert(camps.offer.page == 2 and camps.selected == 1 and #camps.offer.ids == 1)
focus:handle_action('left')
camps:tick()
assert(packets[#packets] == '!camp ui '..camps.serial..' auto.0.1.1.2')
response(camps.serial..paged)
for _, mode in ipairs({'solo','duo','trio','four','five','full','auto'}) do
    draw('next2')
    now=now+0.3
    camps:tick()
    assert(packets[#packets] == '!camp ui '..camps.serial..' '..mode..'.0.1.1.2')
    response(camps.serial..paged)
end
focus:handle_action('cancel')
-- Reject unversioned paged replies, with both moved and replaced spawn IDs.
for _, fields in ipairs({'17195428|0|1|1|2|0', '17256642|0|1|1|3|0', '17195428|0|1|1|2|0|3'}) do
    handlers.command({command='/camps'})
    camps:tick()
    response(camps.serial..'|ok|solo|13|10|0|1|0|1|0|'..fields)
    assert(camps.error:find('location changed') and not camps.offer and not camps.confirming)
    focus:handle_action('cancel')
end
-- Previous server builds only understand the old format. Retry once with
-- the same self-only choice and never auto-confirm travel.
local original = '|ok|solo|10|10|0|1|1|1|0|17219919|0'
handlers.command({command='/camps'})
camps:tick()
response(camps.serial..'|invalid')
camps:tick()
assert(packets[#packets] == '!camp ui '..camps.serial..' auto.0.0')
response(camps.serial..original)
assert(camps.legacy and camps.offer.pages == 1 and not camps.confirming)
for _, mode in ipairs({'solo','duo','trio','auto'}) do
    draw('next2')
    now = now+0.3
    camps:tick()
    assert(packets[#packets] == '!camp ui '..camps.serial..' '..mode..'.0.0')
    response(camps.serial..original)
end
-- An older service knows this spawn, but its original landing has moved.
for _, id in ipairs({17195428, 17256642}) do
    camps:refresh()
    camps:tick()
    response(camps.serial..'|ok|solo|13|10|0|1|0|1|0|17219919|'..id)
    assert(camps.error:find('location changed') and not camps.offer and not camps.confirming)
end
focus:handle_action('cancel')
-- An unsupported manual size falls back to Auto. Never retry twice or retry a pick.
handlers.command({command='/camps'})
camps:adjust(2,-1)
now = now+0.3
camps:tick()
assert(packets[#packets] == '!camp ui '..camps.serial..' full.0.0.1.2')
response(camps.serial..'|invalid')
camps:tick()
assert(camps.mode == 1 and packets[#packets] == '!camp ui '..camps.serial..' auto.0.0')
local sent = #packets
response(camps.serial..'|invalid')
camps:tick()
assert(camps.error and #packets == sent)
focus:handle_action('cancel')
handlers.command({command='/camps'})
camps:tick()
response(camps.serial..ok)
draw('review')
draw('warp')
assert(camps.sending and not camps.legacy)
sent = #packets
response(camps.serial..'|invalid')
camps:tick()
assert(camps.error and not camps.trip and #packets == sent)
focus:handle_action('cancel')
handlers.command({command='/camps map on'})
same_zone()
handlers.zone_change({zone=999})
assert(not camps.trip)
same_zone()
handlers.logout()
assert(not camps.trip and settings.camp_minimap)

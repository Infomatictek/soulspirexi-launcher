-- Run in the assembled VanaCore add-on. Drive the actual hub and wire format.
local handlers, packets, now = {}, {}, 1
addon = {}
vana = {
    time = { clock = function() return now end },
    events = { on = function(key, fn) handlers[key] = fn end },
    imgui = { GetIO = function() return {} end },
    game = { world = function() return {} end },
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
assert(packets[1] == '!camp ui 1001 auto.0.0', packets[1])
local function response(msg, injected)
    local data = string.rep('\0',4)..string.char(29,0,100,0)..'_SS_CAMP'..string.rep('\0',7)..'C1|'..msg..'\0'
    assert(handlers.packet_in({id=0x017, data=data, size=#data, injected=injected}))
end
local ok = '|ok|solo|10|10|0|1|1|1|0|17219919|17256642'
response('1000'..ok)
response('1001'..ok,true)
assert(not camps.offer)
response('1001'..ok)
assert(camps.offer and camps.offer.level == 10)
local F = require('core.foundations')
local hit, labels, tris = nil, {}, 0
local function noop() end
local dl = {
    AddRect = noop, AddLine = noop, AddCircle = noop, AddCircleFilled = noop, AddRectFilled = noop,
    AddTriangleFilled = function(_,a,b,c)
        for _, p in ipairs({a,b,c}) do
            assert(p[1] >= 0 and p[1] <= 1000 and p[2] >= 0 and p[2] <= 520)
        end
        tris = tris+1
    end,
    AddText = function(_,_,_,str) labels[str] = true end,
}
local ui = { SetCursorScreenPos = noop, InvisibleButton = function(id) return id == hit end }
local function draw(button)
    hit = button and '##camp_'..button or nil
    camps:draw(ui,dl,F,{uiScale=1},0,0,1000,520)
end
draw()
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
assert(packets[2] == '!camp ui 1002 auto.12.0')
draw('field3')
now = now+0.3
camps:tick()
assert(packets[3] == '!camp ui 1003 auto.12.1')
response('1002'..ok)
assert(not camps.offer)
response('1003|ok|duo|12|10|1|3|0|2|1|17195428|0')
draw()
assert(labels['In rain, Water Elementals can aggro magic'])
focus:handle_action('down')
focus:handle_action('confirm')
assert(camps.confirming and not camps.accept)
focus:handle_action('right')
focus:handle_action('confirm')
focus:handle_action('confirm')
assert(#packets == 4 and packets[4] == '!camp pick 1003 17195428')
response('1003|expired')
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
local n = 0
for id, spot in pairs(camps.offer.maps) do
    ids[1] = id
    assert(#spot.pack.fill > 0 and #spot.land.fill > 0)
    draw()
    n = n + 1
end
assert(n == 71)
ids[1] = 17219919
draw('review')
draw('warp')
assert(packets[#packets] == '!camp pick 1005 17219919')
response('1005|travel')
assert(not focus:is_hub_open())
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
assert(packets[#packets] == '!camp ui 1011 auto.0.0')
handlers.packet_in({id=0x00B, data=string.rep(string.char(0),32), size=32})
assert(not camps.active and not focus:is_hub_open())
response('1011'..ok)
for _, cmd in ipairs({'/camps','/ss camps','/soulspire camps'}) do
    assert(handlers.command({command=cmd}))
end
assert(not camps.active and not camps.offer)
handlers.zone_change()
assert(not camps.active)

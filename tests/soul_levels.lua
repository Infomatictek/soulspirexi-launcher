-- Run from an assembled VanaCore soulspire_core directory.
local handlers, windows, triggers, sent, labels = {}, {}, {}, {}, {}
local clock, viewer, click, width, height = 1, 12345, false, 1280, 720
local x, y, w, h, scale = 0, 0, 0, 0, 1
local function noop() end
local draw = {
    AddRectFilled = noop,
    AddText = function(_, at, color, label)
        assert(at[1] >= 0 and at[1] + #label * 9 * scale <= width and at[2] < height, label)
        labels[#labels + 1] = label
    end,
}
addon = {}
vana = {
    time = { clock = function() return clock end },
    game = { self = function() return viewer end },
    events = { on = function(event, fn) handlers[event] = fn end },
    packets = { inject = function(incoming, id, packet)
        assert(not incoming and id == 0x11F and #packet == 16 and packet:byte(10) == 11)
        sent[#sent + 1] = packet
    end },
    ui = { screen = function() return width, height end },
    gameui = {
        window = function(name) return windows[name] end,
        catch = function(name, event, id, fn)
            assert(name == 'status' and (event == 'cancel' or id == 7))
            triggers[event] = fn or id
            return event
        end,
        off = function(event) triggers[event] = nil end,
        press = function(_, id, key)
            assert(id == 7 and key == 0)
            windows.status.rows[1].cursor = true
            return true
        end,
    },
    imgui = {
        SetNextWindowPos = function(p) x,y = unpack(p) end,
        SetNextWindowSize = function(p) w,h = unpack(p) end,
        Begin = function() assert(x >= 0 and x+w <= width and y >= 0 and y+h <= height) return true end,
        End = noop, PushStyleColor = noop, PopStyleColor = noop, PushStyleVar = noop, PopStyleVar = noop,
        GetWindowDrawList = function() return draw end,
        GetCursorScreenPos = function() return x + 8, y + 32 end,
        GetContentRegionAvail = function() return w - 16, h - 40 end,
        SetWindowFontScale = function(s) scale = s end,
        GetFontSize = function() return 18 end,
        CalcTextSize = function(str) return #str * 9 * scale, 18 * scale end,
        Button = function(label) assert(label:find('Soul Levels')) return click end,
    },
}
dofile('soulspire_core.lua')
local levels = require('core.soul_levels')
local function frame()
    labels = {}
    levels.present(clock, false)
end
local function receive(data, size)
    local raw = string.rep('\0',4) .. 'OXTL' .. string.char(1,0,#data,0) .. data
    return handlers.packet_in({id=0x1FD, data=raw, size=size or #raw})
end
local row = {text='Job Levels', id=7, cursor=true, x=1000, y=80, w=140, h=24}
windows.status = {x=996, y=30, w=150, focused=true, rows={row}}
handlers.menu_open({name='status'})
frame()
assert(x + w < windows.status.x and y == row.y and not triggers.select and #sent == 0)
levels.present(clock, true)
assert(not next(triggers))
frame()
triggers.left()
frame()
assert(#sent == 1 and sent[1]:byte(11) == 1 and labels[1]:find('Loading'))
local payload = 'SSLEVELS|12345|1|1421075' .. string.rep('0000000',20) .. '0101019'
assert(receive(payload, 21))
assert(receive((payload:gsub('1421075','1421076'))))
assert(receive((payload:gsub('12345','12346'))))
frame()
assert(labels[1]:find('Loading'))
assert(receive(payload))
frame()
assert(#labels == 22 * 7 + 2 and labels[1] == 'WAR' and labels[2] == 'Commander')
assert(labels[3] == '42' and labels[5] == '10' and labels[7] == '75' and labels[10] == '--')
assert(labels[148] == 'RUN' and labels[154] == '19')
triggers.cancel()
assert(not triggers.cancel)
width, height, windows.status.x, row.cursor, click = 640, 480, 8, false, true
clock = 3
frame()
assert(triggers.right and not triggers.left and row.cursor)
frame()
assert(#sent == 2 and receive(payload))
frame()
assert(labels[1]:find('Loading'))
clock = 7
frame()
frame()
assert(#sent == 3)
clock = 11
frame()
assert(labels[1]:find('unavailable'))
viewer = 67890
frame()
assert(not next(triggers) and #labels == 0)
windows.joblevel = {x=350, y=90, w=260, rows={}}
handlers.menu_open({name='joblevel'})
frame()
assert(labels[1]:find('Loading'))
windows.joblevel = nil
frame()
assert(#labels == 0)
print('PASS: Soul Levels input, layout, 66 levels, stale replies, retry, character change and fallback')

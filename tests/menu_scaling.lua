-- Run from the assembled Testing VanaCore soulspire_core directory.
local UI = require('core.ui')
local dimensions = {}
local vector = newproxy(true)
getmetatable(vector).__index = dimensions
local io_state = { DisplaySize = vector }
local size, pos
local imgui = {
    GetIO = function() return io_state end,
    SetNextWindowSize = function(v) size = v end,
    SetNextWindowPos = function(v) pos = v end,
    Begin = function() return false end,
    End = function() end,
}
local hub = UI.new(imgui, {}, { hub_open = true })
local function frame(w, h, scale)
    hub:draw()
    local layout = hub.last_layout
    assert(layout.viewW == w and layout.viewH == h)
    assert(math.abs(layout.uiScale - scale) < 0.0001)
    for i, extent in ipairs({ w, h }) do
        assert(pos[i] >= 0 and pos[i] + size[i] <= extent)
        assert(math.abs(extent - size[i] - 2 * pos[i]) <= 1)
    end
end

-- Resize the same open window without changing its saved zoom.
for _, case in ipairs({
    { 1920, 1080, 1 }, { 1280, 720, 0.75 }, { 2560, 1440, 4/3 },
    { 3840, 2160, 2 }, { 3440, 1440, 4/3 }, { 1600, 1200, 5/6 },
}) do
    dimensions.x, dimensions.y = case[1], case[2]
    frame(unpack(case))
    assert(hub.ui_scale == 1)
end
dimensions.x, dimensions.y = 1280, 720
hub:set_scale(1.10)
frame(1280, 720, 0.825)
hub:set_scale(1.25)
io_state.DisplaySize = { 3840, 2160 }
frame(3840, 2160, 2.5)
io_state.DisplaySize = { x = 1920, y = 1080 }
frame(1920, 1080, 1.25)
hub:set_scale(1)
io_state.DisplaySize = { 0, 0 }
vana = { ui = { screen = function() return 2560, 1440, 1280, 720 end } }
frame(2560, 1440, 4/3)
vana.ui.screen = function() error('no screen') end
frame(1920, 1080, 1)

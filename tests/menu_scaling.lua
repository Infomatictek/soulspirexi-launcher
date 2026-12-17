-- Run from the assembled Testing VanaCore soulspire_core directory.
package.path = './?.lua;' .. package.path
local always = require('core.imgui_constants').Cond.Always
local UI = require('core.ui')
local dimensions = {}
local vector = newproxy(true)
getmetatable(vector).__index = dimensions
local io_state = { DisplaySize = vector }
local size, pos
local imgui = {
    GetIO = function() return io_state end,
    SetNextWindowSize = function(v, cond) assert(cond == always); size = v end,
    SetNextWindowPos = function(v, cond) assert(cond == always); pos = v end,
    Begin = function() return false end,
    End = function() end,
}
local saved
local hub = UI.new(imgui, {}, { hub_open = true }, nil, {
    on_scale_change = function(zoom) saved = zoom end,
})
local function frame(w, h, scale)
    size, pos = nil, nil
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
    dimensions[1], dimensions[2] = case[1], case[2]
    frame(unpack(case))
    assert(hub.ui_scale == 1 and saved == nil)
    if case[1] == 1920 then
        assert(size[1] == 1872 and size[2] == 1046 and hub.last_layout.mode == 'balanced')
    end
end
dimensions[1], dimensions[2] = nil, nil
dimensions.x, dimensions.y = 800, 600
frame(800, 600, 0.75)
assert(hub.last_layout.mode == 'focused' and hub.last_layout.drawerMode)
dimensions.x, dimensions.y = 1280, 720
hub:set_scale(1.10)
frame(1280, 720, 0.825)
assert(saved == 1.10)
hub:set_scale(1.25)
io_state.DisplaySize = { 3840, 2160 }
frame(3840, 2160, 2.5)
assert(saved == 1.25)
hub:set_scale(2)
frame(3840, 2160, 3)
assert(saved == 1.5)
hub:set_scale(0.5)
frame(3840, 2160, 1.5)
assert(saved == 0.75)
hub:set_scale(1.25)
io_state.DisplaySize = { x = 1920, y = 1080 }
frame(1920, 1080, 1.25)
hub:set_scale(1)
io_state.DisplaySize = vector
dimensions.x, dimensions.y = 0, 0
vana = { ui = { screen = function() return 2559.8, 1440.1, 1280, 720 end } }
frame(2560, 1440, 4/3)
dimensions.x, dimensions.y = math.huge, 1080
frame(2560, 1440, 4/3)
vana.ui.screen = function() error('no screen') end
frame(1920, 1080, 1)

-- At 900x540 the old 54px drawer buttons left only 42px for the active label.
-- Exercise the actual banner and its text fitting with a wider native font.
local F = require('core.foundations')
local drawn, boxes, cursor = {}, {}
local fontScale = 1
package.loaded.imgui = {
    GetWindowDrawList = function() return nil end,
    SetWindowFontScale = function(s) fontScale = s end,
    CalcTextSize = function(label) return #label * 12 * fontScale, 14 * fontScale end,
    SetCursorScreenPos = function(p) cursor = p end,
    InvisibleButton = function(id, wh) boxes[id] = { x = cursor[1], w = wh[1] } end,
}
local forge = require('soulforge.soulforge_ui')
local banner
for i = 1, 32 do
    local name, fn = debug.getupvalue(forge.drawEmbedded, i)
    if name == 'drawSoulforgeBanner' then banner = fn; break end
end
local identityRight
F.drawShadowText = function(api, _, x, _, text, _, scale)
    drawn[text] = true
    if text:match('^WAR') or text:match('^Soul:') then
        identityRight = math.max(identityRight, x + F.measureText(api, text, scale))
    end
end
for _, case in ipairs({{900, 540, 1}, {640, 480, 1.5}}) do
    local layout = F.computeViewportLayout(unpack(case))
    local w, s = layout.innerW, layout.uiScale
    local anchor
    for _, active in ipairs({'inspector', 'arsenal', false}) do
        drawn, boxes, identityRight = {}, {}, 0
        local state = {ui = {drawerOpen = active or nil}, jobKey = 'WAR', jobLevel = 99,
            effectiveLevel = 75, specName = 'Channeler'}
        banner(state, {}, layout, 0, 0, w, math.floor(64 * s))
        assert(drawn[active == 'inspector' and 'DETAILS*' or 'DETAILS'])
        assert(drawn[active == 'arsenal' and 'ARSENAL*' or 'ARSENAL'])
        local left, right = boxes['##sf_emb_tog_ars'], boxes['##sf_emb_tog_insp']
        assert(identityRight > 0 and identityRight < left.x)
        assert(left.x + left.w < right.x and right.x + right.w < w - 28*s - math.floor(114*s))
        anchor = anchor or left.x
        assert(left.x == anchor)
        assert((drawn['THE SOULFORGE'] == true) == (case[1] == 900))
    end
end

-- Each server section opens an ordinary FFXI choice menu. Only the fixed
-- section number crosses the private HUD transport, never user-entered text.
local Utilities = {}
Utilities.__index = Utilities
local sections = {
    { 'Character tools', 'EXP and progress', 'Authorized testers also have a Testing menu.' },
    { 'Soul options', 'Tools for your current Soul', 'Choose a Soul in Character to see its options.' },
    { 'Echoes and faeries', 'Party coordination', 'Ask Echoes to let you open a chain or dismiss a faerie.' },
    { 'Discord linking', 'Link your game account', 'Check status, request a one-use code or cancel it.' },
    { 'HUD settings', 'Customize the Soul HUD', 'Change visibility, layout, scale and positioning.' },
}

function Utilities.new(hud, close, zoning)
    return setmetatable({ hud = hud, close = close, zoning = zoning, selected = 1 }, Utilities)
end

function Utilities:on_activate()
    self.active, self.error = true, nil
end

function Utilities:on_close()
    self.active = false
end
Utilities.on_deactivate = Utilities.on_close

function Utilities:choose(index)
    if not self.active or self.zoning() or not sections[index] then return end
    self.selected = index
    if index == 5 then
        if not self.hud then self.error = 'HUD unavailable.' return end
        self.hud.config_open = true
    else
        local data = string.rep('\0', 4) .. string.char(0x18, 0) .. '!soulhud menu ' .. index .. '\0'
        data = data .. string.rep('\0', (-#data) % 4)
        local packets = vana and vana.packets
        local ok, sent = pcall(packets and packets.inject, false, 0x0B5, data)
        if not ok or sent == false then
            self.error = 'Could not open the menu. Try again.'
            return
        end
    end
    self:closePanel()
end

function Utilities:closePanel()
    self.active = false
    self.close('utilities')
end

function Utilities:on_action(action)
    if action == 'up' or action == 'down' then
        self.selected = (self.selected - 1 + (action == 'up' and -1 or 1)) % #sections + 1
        self.error = nil
    elseif action == 'confirm' then
        self:choose(self.selected)
    else
        return false
    end
    return true
end

function Utilities:get_prompt_pills(device, label)
    return { { label('nav', device), 'Choose' }, { label('confirm', device), 'Open' },
        { label('cancel', device), 'Close' } }
end

function Utilities:draw(imgui, dl, F, L, x, y, w, h)
    local s = math.min(L.uiScale, w / 780, h / 340)
    local C, pad, left = F.u32, 18*s, w * 0.37
    F.drawPanelFrame(dl, x, y, left, h, { accent = C.soul_gold })
    F.drawPanelFrame(dl, x+left+pad, y, w-left-pad, h, { accent = C.aether_cyan })
    local step = (h-2*pad) / #sections
    for i, row in ipairs(sections) do
        local selected = self.selected == i
        if F.drawBeveledCtaButton(imgui, dl, '##utility_' .. i, x+pad, y+pad+(i-1)*step,
            left-2*pad, step-7*s, row[1], selected and 'gold' or 'cyan',
            { focused = selected, fontScale = s }) then
            self:choose(i)
            return
        end
    end
    local function line(offset, text, color, scale)
        local size = s * scale
        F.drawShadowText(imgui, dl, x+left+2*pad, y+offset*s,
            F.fitText(imgui, text, w-left-3*pad, size), color, size, 'l')
    end
    local current = sections[self.selected]
    line(34, current[2], C.soul_gold_bright, 1.25)
    line(83, current[3], C.white, 1)
    line(143, self.error or (self.selected == 5 and 'Opens the HUD settings window.'
        or 'Opens a game menu and closes Soulspire.'), self.error and C.warning or C.aether_cyan, 0.95)
end

return Utilities

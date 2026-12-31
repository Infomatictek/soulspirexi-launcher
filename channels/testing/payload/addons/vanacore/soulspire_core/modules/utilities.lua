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
    { 'Motion previews', 'White Mage motion previews', 'Stand still and disengage to preview a motion locally.' },
}

function Utilities.new(hud, close, zoning, preview)
    return setmetatable({ hud = hud, preview = preview, close = close, zoning = zoning, selected = 1 }, Utilities)
end

function Utilities:on_activate()
    self.active, self.error = true, nil
end

function Utilities:on_close()
    if self.sub then self:back() end
    self.active = false
end
Utilities.on_deactivate = Utilities.on_close

local function hudChoices(hud)
    local cfg, choices = hud.cfg, {}
    local function add(label, value, change)
        choices[#choices+1] = { label .. (value and ' - ' .. value or ''), label, 'Select to change this setting.', change }
    end
    local function cycle(key, label, values)
        add(label, cfg[key], function()
            local nextValue = values[1]
            for i, v in ipairs(values) do
                if cfg[key] == v then nextValue = values[i % #values + 1] end
            end
            hud:handle_command(nextValue)
        end)
    end
    cycle('mode', 'Visibility', {'auto','show','hide'})
    cycle('layout', 'Layout', {'standard','expanded','minimal'})
    local function adjust(key, label, step, low, high, default)
        local value = cfg[key] or default
        add(label, string.format('%.2f', value), function(direction)
            local v = (cfg[key] or default) + direction * step
            cfg[key] = v > high+0.001 and low or v < low-0.001 and high or v
            if key == 'x' or key == 'y' then hud.reset_pos = true end
            hud:save()
        end)
    end
    adjust('scale','Scale',0.05,0.75,2.0,1)
    adjust('opacity','Opacity',0.05,0.25,1,0.95)
    for _, item in ipairs({{'locked','Lock position'}, {'autoHideOnMenu','Auto-hide'}, {'showShared','Party buffs'}, {'pill','Identity pill'}}) do
        local key = item[1]
        local enabled = cfg[key] ~= false
        add(item[2], enabled and 'On' or 'Off', function() cfg[key] = not enabled hud:save() end)
    end
    adjust('x','Horizontal',10,0,3840,560)
    adjust('y','Vertical',10,0,2160,40)
    add('Reset position and scale',nil,function() hud:handle_command('reset') end)
    return choices
end

function Utilities:back()
    self.selected, self.sub, self.error = self.sub, nil, nil
end

function Utilities:rows()
    if not self.sub then return sections end
    local rows = {}
    local last = math.min(self.start+3, #self.choices)
    for i=self.start,last do rows[#rows+1] = self.choices[i] end
    local function nav(name, start)
        rows[#rows+1] = { name, name, 'Browse this list.', function() self.start, self.selected = start, 1 end }
    end
    if self.start > 1 then nav('Previous', self.start-4) end
    if last < #self.choices then nav('Next', last+1) end
    rows[#rows+1] = { 'Back', 'Utilities', 'Return to Utilities.', function() self:back() end }
    return rows
end

function Utilities:choose(index, direction)
    local row = self:rows()[index]
    if not self.active or self.zoning() or not row then return end
    self.selected, self.error = index, nil
    if self.sub then
        row[4](direction or 1)
        if self.sub == 5 then self.choices = hudChoices(self.hud) end
        return
    elseif index >= 5 then
        if index == 5 then
            if not self.hud then self.error = 'HUD unavailable.' return end
            self.choices = hudChoices(self.hud)
        else
            local preview = self.preview()
            if not preview then self.error = 'Preview unavailable.' return end
            self.choices = {}
            for _, choice in ipairs(preview.menuChoices()) do
                self.choices[#self.choices+1] = { choice.name, choice.name, 'Local preview only. Stand still and disengage.', function()
                    if self.preview() ~= preview then
                        self.error = 'Preview unavailable.'
                        return
                    end
                    if not pcall(choice.play) then
                        preview.reset()
                        self.error = 'Preview unavailable.'
                        return
                    end
                    self:closePanel()
                end }
            end
        end
        self.sub, self.start, self.selected = index, 1, 1
        return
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
        self.selected = (self.selected - 1 + (action == 'up' and -1 or 1)) % #self:rows() + 1
        self.error = nil
    elseif action == 'cancel' and self.sub then
        self:back()
    elseif self.sub == 5 and (action == 'left' or action == 'right') then
        if self.selected <= math.min(4, #self.choices-self.start+1) then self:choose(self.selected, action=='left' and -1 or 1) end
    elseif action == 'confirm' then
        self:choose(self.selected)
    else
        return false
    end
    return true
end

function Utilities:get_prompt_pills(device, label)
    return { { label('nav', device), 'Choose' }, { label('confirm', device), 'Open' },
        { label('cancel', device), self.sub and 'Back' or 'Close' } }
end

function Utilities:draw(imgui, dl, F, L, x, y, w, h)
    local s = math.min(L.uiScale, w / 780, h / 340)
    local C, pad, left = F.u32, 18*s, w * 0.37
    F.drawPanelFrame(dl, x, y, left, h, { accent = C.soul_gold })
    F.drawPanelFrame(dl, x+left+pad, y, w-left-pad, h, { accent = C.aether_cyan })
    local rows, hover = self:rows(), nil
    local step = (h-2*pad) / #rows
    for i, row in ipairs(rows) do
        local selected = self.selected == i
        local clicked, hovered = F.drawBeveledCtaButton(imgui, dl, '##utility_' .. i, x+pad, y+pad+(i-1)*step,
            left-2*pad, step-7*s, row[1], selected and 'gold' or 'cyan',
            { focused = selected, fontScale = s })
        if hovered then hover = i end
        if clicked then
            self:choose(i)
            return
        end
    end
    local function line(offset, text, color, scale)
        local size = s * scale
        F.drawShadowText(imgui, dl, x+left+2*pad, y+offset*s,
            F.fitText(imgui, text, w-left-3*pad, size), color, size, 'l')
    end
    local current = rows[hover or self.selected]
    line(34, current[2], C.soul_gold_bright, 1.25)
    line(83, current[3], C.white, 1)
    line(143, self.error or (self.sub and 'Cancel to return to Utilities.' or (hover or self.selected) >= 5 and 'Opens a local menu.'
        or 'Opens a game menu and closes Soulspire.'), self.error and C.warning or C.aether_cyan, 0.95)
end

return Utilities

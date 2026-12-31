-- Soulspire Core / Camps. The server supplies the choices and rechecks the
-- group at travel time. Only the local map and presentation live here.
local Camps = {}
Camps.__index = Camps
local modes = { 'auto', 'solo', 'duo', 'trio' }
local names = { auto = 'Auto', solo = 'Solo', duo = 'Duo', trio = 'Trio' }
local messages = {
    ko = 'You must be alive to travel. Refresh after you are raised.',
    denied = 'Camps require tester or GM access.',
    expired = 'The group or preview changed. Refresh to continue.',
    empty = 'No matching camp. Try another level.',
    invalid = 'Update Testing to use Camps.',
}

-- Use the same private command route as the capability sync. Never send to Say.
local function send(command)
    local packet = string.rep('\0', 4) .. string.char(0x18, 0) .. command .. '\0'
    packet = packet .. string.rep('\0', (-#packet) % 4)
    local ok, result = pcall(vana.packets.inject, false, 0x0B5, packet)
    return ok and result ~= false
end

function Camps.new(clock)
    return setmetatable({ clock = clock, serial = math.floor(clock() * 1000) % 100000000 }, Camps)
end

function Camps:on_close()
    self.active, self.confirming, self.sending = false, false, false
    self.wait, self.offer, self.due, self.geometry = nil, nil, nil, nil
end
Camps.on_deactivate = Camps.on_close

function Camps:refresh(delay)
    self.confirming, self.offer, self.wait, self.error = false, nil, nil, nil
    self.selected, self.row = 1, math.min(self.row, 4)
    self.due = self.clock() + (delay or 0)
end

function Camps:on_activate(focus)
    if self.active then return end
    self.active, self.focus = true, focus
    self.level, self.mode, self.party, self.row = 0, 1, false, 4
    self:refresh()
end

function Camps:fail(message)
    self:on_close()
    self.active, self.error = true, message
end

function Camps:tick()
    if not self.active then return end
    local now = self.clock()
    if self.due and now >= self.due then
        self.serial = self.serial % 999999999 + 1
        self.due, self.wait = nil, now + 6
        local args = string.format('!camp ui %d %s.%d.%d', self.serial, modes[self.mode], self.level, self.party and 1 or 0)
        if not send(args) then self:fail('Cannot contact the camp service.') end
    elseif self.wait and now >= self.wait then
        self:fail('No reply. Refresh or use !camp menu.')
    elseif self.offer and not self.sending and now >= self.offer.expires then
        self:fail(messages.expired)
    end
end

function Camps:receive(e)
    local data = e.data
    if e.id ~= 0x017 or type(data) ~= 'string' or data:byte(5) ~= 29
        or data:sub(9, 17) ~= '_SS_CAMP\0' then return false end
    if e.injected or e.blocked or not self.active or not self.wait then return true end
    local message = data:sub(24, e.size or #data):match('^[^%z]*')
    local seq, status, body = message:match('^C1|(%d+)|(%a+)(.*)$')
    if tonumber(seq) ~= self.serial then return true end
    if status == 'travel' and self.sending then
        self.focus:close_hub()
    elseif messages[status] then
        self:fail(messages[status])
    elseif status == 'ok' and not self.sending then
        local mode, level, actual, party, count, echoes, traveling, skipped, first, second =
            body:match('^|(%a+)|(%d+)|(%d+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$')
        if not names[mode] or (party == '1') ~= self.party then return true end
        local ok, maps = pcall(require, 'data.camp_maps')
        local ids = { tonumber(first), second ~= '0' and tonumber(second) or nil }
        if not ok or not maps[ids[1]] or (ids[2] and not maps[ids[2]]) then
            self:fail('Map missing. Run Sync / Repair on Testing.')
            return true
        end
        self.wait = nil
        self.offer = { mode = names[mode], level = tonumber(level), actual = tonumber(actual),
            count = tonumber(count), echoes = tonumber(echoes), travelers = tonumber(traveling),
            skipped = tonumber(skipped), ids = ids, maps = maps, expires = self.clock() + 85 }
        self.row = math.min(self.row, 3 + #ids)
    end
    return true
end

function Camps:has_modal()
    return self.confirming or self.sending
end

function Camps:travel()
    if not self.confirming or self.sending or not self.offer then return end
    if self.clock() >= self.offer.expires then return self:fail(messages.expired) end
    self.sending, self.wait = true, self.clock() + 6
    if not send(string.format('!camp pick %d %d', self.serial, self.offer.ids[self.selected])) then
        self:fail('Cannot contact the camp service.')
    end
end

function Camps:adjust(row, step)
    if self:has_modal() then return end
    if row == 1 then
        local base = self.level > 0 and self.level or (self.offer and self.offer.level)
        if not base then return end
        self.level = step == 0 and 0 or math.max(1, math.min(75, base + step))
    elseif row == 2 then
        self.mode = (self.mode - 1 + step) % #modes + 1
    elseif row == 3 then
        self.party = not self.party
    else
        return
    end
    self.row = row
    self:refresh(0.25)
end

function Camps:on_action(action)
    if self.sending then return action ~= 'cancel' end
    if self.confirming then
        if action == 'cancel' then self.confirming = false
        elseif action == 'left' or action == 'right' then self.accept = not self.accept
        elseif action == 'confirm' then
            if self.accept then self:travel() else self.confirming = false end
        end
        return true
    end
    if action == 'cancel' or action == 'details' then return false end
    if action == 'context' then
        self.level, self.mode, self.row = 0, 1, 4
        self:refresh()
    elseif self.error then
        if action == 'confirm' then self:refresh() end
    elseif action == 'up' or action == 'down' then
        local n = 3 + (self.offer and #self.offer.ids or 1)
        self.row = (self.row - 1 + (action == 'up' and -1 or 1)) % n + 1
        if self.row > 3 then self.selected = self.row - 3 end
    elseif action == 'left' or action == 'right' then
        self:adjust(self.row, action == 'left' and -1 or 1)
    elseif action == 'confirm' then
        if self.row <= 3 then self:adjust(self.row, self.row == 1 and 0 or 1)
        elseif self.offer then self.confirming, self.accept = true, false end
    end
    return true
end

function Camps:get_prompt_pills(device, label)
    return {
        { label('nav', device), self.confirming and 'Back / Warp' or 'Choose / Adjust' },
        { label('confirm', device), self.confirming and 'Select' or 'Review' },
        { label('context', device), 'Auto' },
        { label('cancel', device), self.confirming and 'Back' or 'Close' },
    }
end

-- Project just once per selection/resize. Both the fill triangles and outlines
-- come from the same clipped floor polygons, including interior holes.
local function project(spot, x, y, width)
    local scale = width / spot.width
    local function point(u, v)
        return { x + (u - spot.cx) * scale, y - (v - spot.cz) * scale }
    end
    local function points(values)
        local out = {}
        for i = 1, #values, 2 do out[#out+1] = point(values[i], values[i+1]) end
        return out
    end
    local function layer(shape)
        local edges = {}
        for _, ring in ipairs(shape.edges) do edges[#edges+1] = points(ring) end
        return { fill = points(shape.fill), edges = edges }
    end
    return { spot = spot, x = x, y = y, width = width, scale = scale, landing = point(spot.x, spot.z),
        land = layer(spot.land), pack = layer(spot.pack) }
end

local function drawLayer(dl, layer, fill, stroke, thickness)
    local pts = layer.fill
    for i = 1, #pts, 3 do dl:AddTriangleFilled(pts[i], pts[i+1], pts[i+2], fill) end
    for _, line in ipairs(layer.edges) do
        for i = 2, #line do dl:AddLine(line[i-1], line[i], stroke, thickness) end
    end
end

function Camps:drawMap(dl, F, text, spot, x, y, w, h, s)
    local cx, cy, width = x + w / 2, y + h / 2, math.min(w, h * 1.4)
    local g = self.geometry
    if not g or spot ~= g.spot or g.x ~= cx or g.y ~= cy or width ~= g.width then
        g = project(spot, cx, cy, width)
        self.geometry = g
    end
    local left, right, top, bottom = cx - width / 2, cx + width / 2, cy - width / 2.8, cy + width / 2.8
    local C = F.u32
    dl:AddRectFilled({left,top}, {right,bottom}, C.abyss_solid)
    drawLayer(dl, g.land, 0xff45352a, 0xff8c7459, 1.2)
    drawLayer(dl, g.pack, 0xff746329, 0xffbaf768, 2)
    local step = 20 * g.scale
    for u = left + step, right, step do dl:AddLine({u,top}, {u,bottom}, 0x1affffff, 1) end
    for v = top + step, bottom, step do dl:AddLine({left,v}, {right,v}, 0x1affffff, 1) end
    dl:AddRect({left,top}, {right,bottom}, C.border_strong, 0, 0, 1)
    local a = spot.rot * math.pi / 128
    local dx, dy = math.cos(a), math.sin(a)
    local function offset(f, r)
        return {g.landing[1] + (dx*f - dy*r)*s, g.landing[2] + (dy*f + dx*r)*s}
    end
    dl:AddCircleFilled(g.landing, 11*s, C.abyss_solid, 24)
    dl:AddCircle(g.landing, 11*s, C.soul_gold, 24, 1.5)
    dl:AddTriangleFilled(offset(14,0), offset(-6,-6), offset(-6,6), C.soul_gold_bright)
    local nx, ny = right-21*s, top+30*s
    text(nx, ny-23*s, 'N', C.white, 0.9, 'c')
    dl:AddTriangleFilled({nx,ny-6*s},{nx-5*s,ny+6*s},{nx+5*s,ny+6*s},C.white)
    local bx, by = left + 12*s, bottom - 12*s
    dl:AddLine({bx,by},{bx+step,by},C.white,2)
    text(bx, by-19*s, '20 y', C.white, 0.83)
end

local function target(spot)
    local range = spot.low == spot.high and spot.low or spot.low .. '-' .. spot.high
    return spot.mob .. '   Lv.' .. range
end

function Camps:draw(imgui, dl, F, L, x, y, w, h)
    local C = F.u32
    local s = math.min(L.uiScale, w / 740, h / 385)
    local gap, pad = 12*s, 16*s
    local left = math.min(w * 0.40, 410*s)
    local right, rw = x + left + gap, w - left - gap
    local function text(tx, ty, str, color, scale, align, limit)
        local fs = (scale or 1) * s
        if limit then str = F.fitText(imgui, str, limit, fs) end
        F.drawShadowText(imgui, dl, tx, ty, str, color, fs, align or 'l')
    end
    local function button(id, bx, by, bw, bh, label, tone, disabled)
        return F.drawActionButton(imgui, dl, '##camp_'..id, bx, by, bw, bh, label, tone,
            { fontScale = 0.95*s, disabled = disabled or self.sending })
    end
    F.drawPanelFrame(dl, x, y, left, h, { accent = C.soul_gold })
    F.drawPanelFrame(dl, right, y, rw, h, { accent = C.aether_cyan })
    local offer, confirming = self.offer, self.confirming
    local lx, lw = x + pad, left - 2*pad
    text(lx, y+pad, self.confirming and 'Confirm travel' or 'Find a camp', C.soul_gold_bright, 1.3)
    if self.error then
        text(right+pad, y+pad, self.error, C.warning, 1, 'l', rw-2*pad)
        if button('auto', lx, y+110*s, lw, 38*s, 'Reset to Auto', 'neutral') then self:on_action('context') end
        if button('retry', lx, y+60*s, lw, 38*s, 'Refresh', 'cyan') then self:refresh() end
        return
    end

    if not self.confirming then
        if button('reset', lx+lw-72*s, y+10*s, 72*s, 28*s, 'Auto', 'neutral') then self:on_action('context') end
        local level = self.level > 0 and self.level or (offer and offer.level or '...')
        local fields = { (self.level == 0 and 'Auto  Lv.' or 'Lv.') .. level,
            self.mode == 1 and ('Auto' .. (offer and '  '..offer.mode or '')) or names[modes[self.mode]],
            self.party and 'Party' or 'Self only' }
        for i, caption in ipairs({ 'Level', 'Mode', 'Travel' }) do
            local yy, side = y+(50+(i-1)*39)*s, 31*s
            local start = lx+lw*0.27
            text(lx, yy+8*s, caption, self.row == i and C.aether_cyan or C.text_secondary, 0.94)
            if button('prev'..i, start, yy, side, side, i == 1 and '-' or '<') then self:adjust(i,-1) end
            if button('field'..i, start+side+3*s, yy, lw*0.73-2*side-6*s, side, fields[i],
                self.row == i and 'cyan' or 'neutral') then self:adjust(i, i == 1 and 0 or 1) end
            if button('next'..i, lx+lw-side, yy, side, side, i == 1 and '+' or '>') then self:adjust(i,1) end
        end
    end

    if not self.offer then
        text(right+rw/2, y+h/2, 'Checking camps...', C.text_secondary, 1.1, 'c')
        return
    end
    local details = string.format('%d player%s  /  %d Echo%s', offer.count, offer.count == 1 and '' or 's',
        offer.echoes, offer.echoes == 1 and '' or 'es')
    if offer.skipped > 0 then details = details .. '  /  '..offer.skipped..' skipped' end
    if not self.confirming then
        text(lx, y+172*s, details, C.text_secondary, 0.9, 'l', lw)
        local rowH = math.min(80*s, (h-264*s)/2)
        for i, id in ipairs(offer.ids) do
            local choice = offer.maps[id]
            local yy = y+199*s + (i-1)*(rowH+7*s)
            if button('choice'..i, lx, yy, lw, rowH, '', self.selected == i and 'cyan' or 'neutral') then
                self.selected, self.row = i, i+3
            end
            text(lx+gap, yy+rowH*0.5-18*s, target(choice), C.white, 1, 'l', lw-2*gap)
            text(lx+gap, yy+rowH*0.5+3*s, choice.zone, C.text_secondary, 0.9, 'l', lw-2*gap)
        end
        if button('review', lx, y+h-49*s, lw, 35*s, 'Review travel', 'gold') then
            self.confirming, self.accept = true, false
        end
    end

    local spot = offer.maps[offer.ids[self.selected]]
    text(right+pad, y+pad, spot.zone, C.white, 1.24, 'l', rw-2*pad)
    text(right+pad, y+44*s, target(spot), C.aether_cyan, 1.05, 'l', rw-2*pad)
    self:drawMap(dl, F, text, spot, right+pad, y+75*s, rw-2*pad, h-152*s, s)
    text(right+pad, y+h-64*s, 'Arrow   Landing & facing', C.soul_gold_bright, 0.9)
    text(right+rw-pad, y+h-64*s, 'Green   Roaming area', 0xffbaf768, 0.9, 'r')
    local risk = spot.warning or (spot.links and 'Can link. Nearby enemies may join the fight.' or 'Check nearby enemies before pulling.')
    text(right+pad, y+h-34*s, risk, (spot.links or spot.warning) and C.soul_gold or C.text_secondary, 0.92, 'l', rw-2*pad)

    if confirming then
        local n = offer.travelers
        local high = spot.high >= offer.actual + 8
        text(lx, y+70*s, target(spot), C.white, 1.08, 'l', lw)
        text(lx, y+99*s, spot.zone, C.aether_cyan, 1.03, 'l', lw)
        text(lx, y+156*s, n == 1 and 'Only you will travel.' or n..' players will travel together.', C.white, 1, 'l', lw)
        text(lx, y+185*s, details, C.text_secondary, 0.92, 'l', lw)
        text(lx, y+216*s, (n == 1 and 'Your level   Lv.' or 'Lowest traveler   Lv.')..offer.actual, C.text_secondary, 1, 'l', lw)
        if high then text(lx, y+250*s, 'Very high level for this group!', C.danger, 1, 'l', lw) end
        local bw = (lw-gap)/2
        if button('back', lx, y+h-53*s, bw, 38*s, 'Back', not self.accept and 'cyan' or 'neutral') then
            self.confirming = false
        end
        if button('warp', lx+bw+gap, y+h-53*s, bw, 38*s, self.sending and 'Traveling...' or 'Warp',
            self.accept and 'gold' or 'neutral') then self:travel() end
    end
end

return Camps

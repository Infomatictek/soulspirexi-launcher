-- Soulspire Core / Camps. The server supplies the choices and rechecks the
-- group at travel time. Only the local map and presentation live here.
local Map = require('modules.camp_map')
-- Must match the server's landing catalog, even when the spawn IDs remain unchanged.
local catalogRevision = '2'
local Camps = {}
Camps.__index = Camps
local modes = { 'auto', 'solo', 'duo', 'trio', 'four', 'five', 'full' }
local names = { auto = 'Auto', solo = 'Solo', duo = 'Duo', trio = 'Trio', four = '4 players', five = '5 players', full = 'Full (6)' }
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

function Camps.new(clock, settings, save, assets)
    settings = settings or {}
    return setmetatable({ clock = clock, serial = math.floor(clock() * 1000) % 100000000,
        save = save, assets = assets, zoom = 3, color = settings.camp_color ~= false,
        minimap = settings.camp_minimap == true }, Camps)
end

function Camps:set_minimap(enabled)
    self.minimap = enabled
    if self.trip then self.trip.nextSample = 0 end
    if self.save then self.save() end
end

function Camps:toggle_color()
    self.color = not self.color
    if self.save then self.save() end
end

-- The server acknowledges a pick just before setPos. Keep that one trip
-- through the initial zone transition, then forget it at the next zone-out.
function Camps:zone_out()
    local trip = self.trip
    if not trip then return end
    if trip.arrived or trip.crossing then self.trip = nil else trip.crossing = true end
end

function Camps:zone_change(zone)
    if not self.trip then return end
    if zone ~= self.trip.info.zoneId then self.trip = nil else self.trip.arrived = true end
end

function Camps:draw_minimap(imgui, now)
    local trip = self.trip
    if not self.minimap or not trip or not vana.game then return end
    if now >= trip.nextSample then
        trip.nextSample, trip.x = now + 0.1, nil
        local game = vana.game
        local id, zone, _, _, _, _, status = game.self()
        if not id or id == 0 or status == 4 then return end
        if id ~= trip.owner then self.trip = nil; return end
        if zone ~= trip.info.zoneId then
            if now > trip.deadline then self.trip = nil end
            return
        end
        local entity = trip.index and game.entity(trip.index)
        if not entity or entity.id ~= id then
            entity = game.entity_by_id(id)
            if not entity or entity.id ~= id then return end
            trip.index = entity.index
        end
        -- VanaCore X/Y are horizontal. Its Z is server Y (height).
        -- Hide outside the exported elevation band, including other floors.
        if entity.status_server == 4 or not entity.z
            or not (entity.z >= trip.info.minY and entity.z <= trip.info.maxY) then return end
        local x, z, spot = entity.x, entity.y, trip.spot
        if not (x and z and math.abs(x-spot.cx) <= spot.width/2 and math.abs(z-spot.cz) <= spot.width/2.8
            and entity.heading and math.abs(entity.heading) < 100) then return end
        trip.x, trip.z, trip.heading, trip.arrived = x, z, entity.heading, true
        trip.cue = Map.guide(spot, x, z, true)
    end
    if trip.x then Map.minimap(imgui, trip, self) end
end

function Camps:on_close()
    self.active, self.confirming, self.sending, self.owner = false, false, false, nil
    self.wait, self.offer, self.due, self.geometry = nil, nil, nil, nil
end
Camps.on_deactivate = Camps.on_close

function Camps:refresh(delay, page)
    self.page = page or 1
    self.confirming, self.offer, self.wait, self.error = false, nil, nil, nil
    self.selected, self.row = 1, math.min(self.row, 4)
    self.due = self.clock() + (delay or 0)
end

function Camps:on_activate(focus)
    if self.active then return end
    self.active, self.focus, self.legacy = true, focus, false
    self.level, self.mode, self.party, self.row, self.zoom = 0, 1, false, 4, 3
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
        if not self.legacy then args = args .. '.' .. self.page .. '.' .. catalogRevision end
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
        local spawn = self.offer.ids[self.selected]
        self.trip = self.owner and { owner = self.owner, info = self.offer.terrain[spawn],
            arrived = self.startZone == self.offer.terrain[spawn].zoneId,
            spot = self.offer.maps[spawn], deadline = self.clock() + 90, nextSample = 0 } or nil
        self.focus:close_hub()
    elseif status == 'invalid' and not self.legacy and not self.sending then
        -- Older servers do not understand the landing revision.
        -- Retry its original view once, never a pick or an alternate warp.
        self.legacy = true
        if self.mode > 4 then self.mode = 1 end
        self:refresh()
    elseif messages[status] then
        self:fail(messages[status])
    elseif status == 'ok' and not self.sending then
        local mode, level, actual, party, count, echoes, traveling, skipped, first, second, extra =
            body:match('^|(%a+)|(%d+)|(%d+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)(.*)$')
        if not names[mode] or (party == '1') ~= self.party then return true end
        local page, total, sizes = 1, second == '0' and 1 or 2, {}
        if extra ~= '' then
            local a,b,c,d,revision = extra:match('^|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$')
            if revision ~= catalogRevision then
                self:fail('Camp location changed. The server needs an update.')
                return true
            end
            page, total, sizes = tonumber(a), tonumber(b), {tonumber(c), tonumber(d)}
            if page < 1 or page > math.ceil(total / 2) or (second == '0') ~= (2*page > total) then return true end
        end
        local ok, maps = pcall(require, 'data.camp_maps')
        local hasTerrain, terrain = pcall(require, 'data.camp_terrain')
        local ids = { tonumber(first), second ~= '0' and tonumber(second) or nil }
        for _, id in ipairs(ids) do
            -- A previous service may offer an old pack or the original
            -- landing of a relocated pack. Never preview a different pin.
            if ok and extra == '' and (not maps[id] or maps[id].expanded) then
                self:fail('Camp location changed. The server needs an update.')
                return true
            end
            if not ok or not hasTerrain or not maps[id] or not terrain[id] then
                self:fail('Map missing. Run Sync / Repair on Testing.')
                return true
            end
        end
        self.wait = nil
        self.offer = { page = page, pages = math.ceil(total / 2), sizes = sizes,
            mode = names[mode], level = tonumber(level), actual = tonumber(actual),
            count = tonumber(count), echoes = tonumber(echoes), travelers = tonumber(traveling),
            skipped = tonumber(skipped), ids = ids, maps = maps, terrain = terrain, expires = self.clock() + 85 }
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
    if vana.game and vana.game.self then self.owner, self.startZone = vana.game.self() end
    self.sending, self.wait = true, self.clock() + 6
    if not send(string.format('!camp pick %d %d', self.serial, self.offer.ids[self.selected])) then
        self:fail('Cannot contact the camp service.')
    end
end

function Camps:adjust(row, step)
    if self:has_modal() then return end
    if row == 4 or row == 5 then
        local offer = self.offer
        if offer and offer.pages > 1 then
            self:refresh(0, (offer.page - 1 + step) % offer.pages + 1)
        end
        return
    elseif row == 6 then
        self.zoom = math.max(1, math.min(3, self.zoom + step))
        return
    elseif row == 7 then
        return self:toggle_color()
    elseif row == 8 then
        return self:set_minimap(not self.minimap)
    elseif row == 1 then
        local base = self.level > 0 and self.level or (self.offer and self.offer.level)
        if not base then return end
        self.level = step == 0 and 0 or math.max(1, math.min(75, base + step))
    elseif row == 2 then
        self.mode = (self.mode - 1 + step) % (self.legacy and 4 or #modes) + 1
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
        -- Rows 4/5 are choices. Zoom, color and minimap stay at 6/7/8.
        local step = action == 'up' and -1 or 1
        repeat
            self.row = (self.row - 1 + step) % (self.offer and 8 or 4) + 1
        until self.row ~= 5 or self.offer.ids[2]
        if self.row == 4 or self.row == 5 then self.selected = self.row - 3 end
    elseif action == 'left' or action == 'right' then
        self:adjust(self.row, action == 'left' and -1 or 1)
    elseif action == 'confirm' then
        if self.row == 6 then self.zoom = self.zoom % 3 + 1
        elseif self.row <= 3 or self.row >= 7 then self:adjust(self.row, self.row == 1 and 0 or 1)
        elseif self.offer then self.confirming, self.accept = true, false end
    end
    return true
end

function Camps:get_prompt_pills(device, label)
    local row = self.row or 4
    local paging = (row == 4 or row == 5) and self.offer and self.offer.pages > 1
    local confirm = ({'Auto level', 'Mode', 'Travel', 'Review', 'Review', 'Zoom', 'Toggle', 'Toggle'})[row]
    return {
        { label('nav', device), self.confirming and 'Back / Warp' or paging and 'Choose / Page' or 'Choose / Adjust' },
        { label('confirm', device), self.confirming and 'Select' or self.error and 'Refresh' or confirm },
        { label('context', device), 'Auto' },
        { label('cancel', device), self.confirming and 'Back' or 'Close' },
    }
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
        if self.offer and offer.pages > 1 then
            local edge, top = lx + lw, y+165*s
            if button('prevPage', edge-108*s, top, 28*s, 26*s, '<') then self:adjust(4,-1) end
            text(edge-54*s, top+5*s, offer.page..' / '..offer.pages, C.aether_cyan, 0.93, 'c')
            if button('nextPage', edge-28*s, top, 28*s, 26*s, '>') then self:adjust(4,1) end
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
        local paging = offer.pages > 1
        local summary = offer.skipped > 0 and (offer.travelers..' going  /  '..offer.skipped..' skipped') or details
        text(lx, y+172*s, summary, C.text_secondary, 0.9, 'l', paging and lw-112*s or lw)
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
        local bw = (lw-gap)*0.46
        if button('minimap', lx, y+h-49*s, bw, 35*s, self.minimap and 'Minimap ON' or 'Minimap OFF',
            self.row == 8 and 'cyan' or 'neutral') then
            self.row = 8
            self:set_minimap(not self.minimap)
        end
        if button('review', lx+bw+gap, y+h-49*s, lw-bw-gap, 35*s, 'Review travel', 'gold') then
            self.confirming, self.accept = true, false
        end
    end

    local spot = offer.maps[offer.ids[self.selected]]
    text(right+pad, y+pad, spot.zone, C.white, 1.24, 'l', rw-2*pad)
    local count = offer.sizes[self.selected]
    local pack = count and ('   /   '..count..(count == 1 and ' spawn' or ' spawns')) or ''
    text(right+pad, y+44*s, target(spot)..pack, C.aether_cyan, 1.05, 'l', rw-2*pad)
    local top, width = y+72*s, rw-2*pad
    local section = (width-18*s)/4
    for i, name in ipairs({ 'Zone', 'Area', 'Camp' }) do
        local tone = i == self.zoom and (not confirming and self.row == 6 and 'gold' or 'cyan') or 'neutral'
        if button('zoom'..i, right+pad+(i-1)*(section+6*s), top, section, 27*s, name, tone) then
            self.zoom = i
            if not confirming then self.row = 6 end
        end
    end
    if button('color', right+rw-pad-section, top, section, 27*s, self.color and 'Color' or 'Gray',
        not confirming and self.row == 7 and 'cyan' or 'neutral') then
        if not confirming then self.row = 7 end
        self:toggle_color()
    end
    local mx, my, mh = right+rw/2, top+35*s, h-174*s
    local mw = math.min(width, mh*1.4)
    if not self.sending and imgui.GetIO and imgui.IsMouseHoveringRect
        and imgui.IsMouseHoveringRect({mx-mw/2,my}, {mx+mw/2,my+mh}) then
        local wheel = imgui.GetIO().MouseWheel or 0
        if wheel ~= 0 then self.zoom = math.max(1, math.min(3, self.zoom + (wheel > 0 and 1 or -1))) end
    end
    self.geometry = Map.preview(imgui, dl, self, spot, offer.terrain[offer.ids[self.selected]],
        right+pad, my, width, mh, s)
    text(right+pad, y+h-58*s, self.geometry.cue, self.zoom == 1 and C.aether_cyan or C.white, 0.98, 'l', width)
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

-- Soul Sanctum reader. Selection here never changes the equipped Soul.
local roster = require('data.soul_guides')
local Ratings = require('modules.soul_ratings')
local Guide = {}
Guide.__index = Guide

function Guide.open(selected, job, service)
    local index, first = nil, nil
    for i, row in ipairs(roster) do
        if row.key == selected or row.id == selected or
           (selected == 'aegistemplar' and row.key == 'defender') then index = i end
        if row.job == job and not first then first = i end
    end
    return setmetatable({ service = service, index = index or first or 1, page = 1, pages = 1 }, Guide)
end

function Guide:select(index)
    self.index = (index - 1) % #roster + 1
    self.page, self.pages, self.lines, self.reference = 1, 1, nil, false
end

function Guide:action(action)
    if action == 'up' then self:select(self.index - 1)
    elseif action == 'down' then self:select(self.index + 1)
    elseif action == 'left' then self.page = math.max(1, self.page - 1)
    elseif action == 'right' then self.page = math.min(self.pages, self.page + 1)
    elseif action == 'confirm' then
        self.reference = not self.reference
        self.page, self.pages, self.lines = 1, 1, nil
    elseif action == 'cancel' or action == 'details' then return false end
    return true
end

local kinds = { ability = 'Ability', trait = 'Trait', spell = 'Spell', weaponskill = 'Weapon skill' }

local function timing(action)
    local recast = action.recast or ''
    if recast == '' then return '' end
    -- Keep the native help verbatim. Avoid repeating an existing cooldown.
    local detail = action.description or ''
    if detail:match(' (%d+s) recast%.$') == recast or detail:match(' (%d+s) base recast%.$') == recast then
        return ''
    end
    if recast:find(' ', 1, true) then return ' / Recast ' .. recast end
    return ' / ' .. recast .. ' recast'
end

function Guide:paragraphs()
    local entry = roster[self.index]
    if not self.reference then return entry.lines end

    local lines, hasSpells = {}, false
    if self.service and self.service.get_abilities_for_soul then
        local ok, actions = pcall(self.service.get_abilities_for_soul, self.service, entry.id)
        if ok and type(actions) == 'table' then
            for _, action in ipairs(actions) do
                if action.kind == 'spell' then hasSpells = true end
                local level = tonumber(action.unlockLevel)
                local title = (level and ('Lv. ' .. level .. ' ') or '') .. action.name
                lines[#lines + 1] = '#' .. title .. ' / ' .. (kinds[action.kind] or 'Action') .. timing(action)
                lines[#lines + 1] = action.description
            end
        end
    end

    -- Include the spellbook even before the cache has loaded. Souls without
    -- separate action entries can still jump straight to their mechanics.
    local include = false
    local fallback = #lines == 0
    for _, line in ipairs(entry.lines) do
        if line:sub(1, 1) == '#' then
            include = (not hasSpells and line == '#Thorn Magic by level')
                or (fallback and line:lower():find('^#key mechanics'))
        end
        if include then lines[#lines + 1] = line end
    end
    return #lines > 0 and lines or entry.lines
end

-- Measure once per selection or resize. Keep every wrapped line, including
-- long spell lists which the compact inspector only shows in part.
function Guide:layout(imgui, F, width, height, scale)
    if self.lines and self.width == width and self.height == height and self.scale == scale then return end
    self.width, self.height, self.scale = width, height, scale
    local _, fontH = F.measureText(imgui, 'Mg', scale)
    self.step = math.ceil(math.max(21 * scale, fontH + 5 * scale))
    self.perPage = math.max(1, math.floor(height / self.step))
    local lines = {}
    for _, paragraph in ipairs(self:paragraphs()) do
        local heading = paragraph:sub(1, 1) == '#'
        local line = ''
        for word in paragraph:gsub('^#', ''):gmatch('%S+') do
            local nextLine = line == '' and word or line .. ' ' .. word
            if line ~= '' and F.measureText(imgui, nextLine, scale) > width then
                lines[#lines + 1] = { line, heading }
                line = word
            else
                line = nextLine
            end
        end
        lines[#lines + 1] = { line, heading }
    end
    self.lines = lines
    -- Reserve line slots ahead of the prose, without modifying generated
    -- guide content or adding any rows to the action reference.
    self.profile = not self.reference and Ratings.get(roster[self.index].id)
    self.ratingRows = self.reference and 0 or (self.profile and Ratings.rows or 1)
    if self.profile and self.profile.alternate then
        self.ratingRows = self.ratingRows + Ratings.rows
    end
    self.pages = math.max(1, math.ceil((#lines + self.ratingRows) / self.perPage))
    self.page = math.min(self.page, self.pages)
end

function Guide:draw(imgui, dl, F, x, y, w, h, s)
    local pad, gap, rowH = 18 * s, 8 * s, 29 * s
    local side = math.min(w * 0.32, 245 * s)
    local left, top = x + side + pad, y + 60 * s
    local bodyH, width = h - 117 * s, w - side - pad * 2
    local visible = math.max(1, math.floor(bodyH / rowH))
    local first = math.max(1, math.min(#roster - visible + 1, self.index - math.floor(visible / 2)))
    local function button(id, bx, by, bw, label, variant)
        return F.drawActionButton(imgui, dl, '##guide_' .. id, bx, by, bw, rowH - 2 * s,
            label, variant or 'neutral', { fontScale = 0.84 * s })
    end
    F.drawOrnatePanel(dl, x, y, w, h, { fillTop = F.u32.midnight_alt, fillBot = F.u32.abyss_solid,
        border = F.u32.soul_gold, corners = true, shadow = false })
    F.drawShadowText(imgui, dl, x + pad, y + pad, 'SOUL GUIDES', F.u32.soul_gold_bright, s, 'l')
    F.drawDivider(dl, x + pad, top - gap * 1.5, w - pad * 2, F.u32.soul_gold_dim)
    for n = first, math.min(first + visible - 1, #roster) do
        local entry = roster[n]
        local label = F.fitText(imgui, entry.job .. '   ' .. entry.name, side - pad * 2, s * 0.84)
        if button(n, x + pad, top + (n - first) * rowH, side - pad, label, n == self.index and 'gold' or 'neutral') then
            self:select(n)
        end
    end
    self:layout(imgui, F, width, bodyH, s)
    local entry = roster[self.index]
    F.drawShadowText(imgui, dl, left, y + pad, entry.name .. '  /  ' .. (self.reference and 'Reference' or entry.job), F.u32.aether_cyan, 1.12 * s, 'l')
    F.drawShadowText(imgui, dl, x + w - pad, y + pad, self.page .. ' / ' .. self.pages, F.u32.soul_gold, s, 'r')
    local offset = (self.page - 1) * self.perPage
    for line = 1, self.perPage do
        local n = offset + line
        local rowY = top + (line - 1) * self.step
        if n <= self.ratingRows then
            local profile = self.profile
            if n > Ratings.rows then
                profile = profile.alternate
                n = n - Ratings.rows
            end
            Ratings.drawRow(imgui, dl, F, profile, n, left, rowY, width, self.step, s)
        else
            local row = self.lines[n - self.ratingRows]
            if not row then break end
            F.drawShadowText(imgui, dl, left, rowY, row[1],
                row[2] and F.u32.soul_gold_bright or F.u32.text_primary, s, 'l')
        end
    end
    local bottom, half = y + h - pad - rowH, (side - pad - gap) / 2
    if button('up', x + pad, bottom, half, 'Up') then self:action('up') end
    if button('down', x + pad + half + gap, bottom, half, 'Down') then self:action('down') end
    local bw = (width - 3 * gap) / 4
    if button('prev', left, bottom, bw, '< Prev') then self:action('left') end
    if button('next', left + bw + gap, bottom, bw, 'Next >') then self:action('right') end
    if button('toggle', left + 2 * (bw + gap), bottom, bw, self.reference and 'Guide' or 'Reference') then
        self:action('confirm')
    end
    return button('close', left + 3 * (bw + gap), bottom, bw, 'Back', 'gold')
end

return Guide

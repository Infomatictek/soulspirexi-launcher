-- Presentation only. Every job uses the same 0-100 scale for a given row.
-- Keep the five columns in label order. false is unrated, not a measured zero.
local registry = require('core.soul_registry_generated')
local Ratings = {}
local labels = { 'Damage', 'Survivability', 'Party Protection', 'Self-Sustain', 'Utility' }
local help = {
    'Damage you and your pets deal over a whole fight, including the time spent preparing attacks.',
    'How well you prevent damage to yourself by blocking, dodging or reducing hits.',
    'How well you keep allies from taking damage. Examples include shielding an ally, intercepting a hit or drawing an enemy away.',
    'How well you restore your own HP through heals, regeneration or drains.',
    'Other help you bring to the party, such as healing allies, removing ailments, boosting attacks, restoring MP or interrupting enemies.',
}
local scores = {
    war_support    = { 60, false, 16, false, 50 }, -- Commander
    war_dps        = { 100, false, false, false, false }, -- Berserker
    war_tank       = { 48, 88, 33, false, false }, -- Spartan
    mnk_tank       = { 43, 75, 44, 20, false }, -- Sensei
    mnk_healer     = { 43, false, false, false, 92 }, -- Stillwater
    mnk_dps        = { 95, false, false, false, false }, -- Wayfarer
    whm_healer     = { 14, false, 56, false, 100 }, -- Bishop
    whm_dps        = { 95, false, false, false, false }, -- Penitent
    whm_support    = { 50, false, 11, false, 78 }, -- Intercessor
    blm_dps        = { 95, false, false, false, false }, -- Goetist
    blm_support    = { 50, false, 33, false, 53 }, -- Channeler
    blm_tank       = { 24, 88, 33, 80, 8 }, -- Necromancer
    rdm_tank       = { 19, 88, 56, false, 33 }, -- Thornveil
    rdm_support    = { 45, false, 22, false, 75 }, -- Arbiter
    rdm_dps        = { 95, false, false, false, false }, -- Conflux
    thf_support    = { 49, false, 27, false, 62 }, -- Trickster
    thf_dps        = { 95, false, false, false, false }, -- Opportunist
    thf_tank       = { 22, 88, 49, 40, 17 }, -- Phantom
    pld_healer     = { 29, false, 33, false, 92 }, -- Lightkeeper
    pld_tank       = { 12, 50, 100, 20, 28 }, -- Martyr
    pld_dps        = { 95, false, false, false, false }, -- Oathbreaker
    drk_tank       = { 14, 75, 78, 60, 17 }, -- Dreadnought
    bst_tank       = { 24, 63, 33, 100, 17 }, -- Alpha Warden
    rng_tank       = { 19, 75, 56, 80, 8 }, -- Fangbound
    rng_support    = { 55, false, 22, false, 53 }, -- Spellfletcher
    pup_tank       = { 19, 75, 56, 80, 8 }, -- Ironlink
    dnc_dps        = { 70, false, false, false, 43 }, -- Bladewheel
    dnc_tank       = { 17, 100, 64, 20, 13 }, -- Dervish
}
scores.blm_tank.mode = 'Defensive lead'
scores.rng_tank.mode = 'Tusker'
scores.rng_tank.alternate = { 58, false, 4, false, 62, mode = 'Saurian' }

function Ratings.get(idOrKey)
    local entry = registry.resolve(idOrKey)
    return entry and scores[entry.id]
end

-- Six lines per profile: a heading and five fixed-width tracks. Keep the
-- scale independent of the selected Soul, its level and the equipped crystal.
Ratings.rows = 1 + #labels
function Ratings.rowCount(profile)
    if not profile then return 1 end
    return profile.alternate and 2 * Ratings.rows or Ratings.rows
end

function Ratings.drawRow(imgui, dl, F, profile, row, x, y, width, step, scale, overlayOpen)
    if row > Ratings.rows then
        profile, row = profile.alternate, row - Ratings.rows
    end
    local font = 0.85 * scale
    if not profile then
        F.drawShadowText(imgui, dl, x, y, 'Ratings pending', F.u32.text_secondary, font, 'l')
        return
    end
    if row == 1 then
        local title = (profile.mode or 'CAPABILITIES') .. '  /  100'
        F.drawShadowText(imgui, dl, x, y, title, F.u32.soul_gold, font, 'l')
        local note = 'Estimates - hover for help'
        if F.measureText(imgui, title .. '   ' .. note, font) < width then
            F.drawShadowText(imgui, dl, x + width, y, note, F.u32.text_secondary, font, 'r')
        end
        return
    end
    local index = row - 1
    local score = profile[index]
    local hovered = not overlayOpen and imgui and imgui.IsMouseHoveringRect
        and imgui.IsMouseHoveringRect({x, y}, {x + width, y + step})
        and (not imgui.IsWindowHovered or imgui.IsWindowHovered())
    if hovered then
        F.drawTooltipCard(imgui, labels[index], { { text = help[index] } }, {
            subtitle = score and ('Estimated rating: ' .. score .. ' / 100') or 'No separate rating yet',
            wrapWidth = math.max(260, 315 * scale),
        })
    end
    local gap = math.max(1, math.floor(2 * scale))
    local digits = F.measureText(imgui, '100', font) + 9 * scale
    local labelW = math.min(width * 0.46, F.measureText(imgui, 'Party Protection', font) + 12 * scale)
    local left, right = x + labelW, x + width - digits
    local _, textH = F.drawShadowText(imgui, dl, x, y,
        F.fitText(imgui, labels[index], labelW - 6 * scale, font), hovered and F.u32.soul_gold_bright or F.u32.text_primary, font, 'l')
    F.drawShadowText(imgui, dl, x + width, y, score and tostring(score) or '-',
        score and F.u32.white or F.u32.text_secondary, font, 'r')

    if not dl or not dl.AddRectFilled then return end
    local barH = math.floor(math.min(10 * scale, step * 0.55))
    local top = math.floor(y + (textH - barH) / 2)
    local stride = (right - left + gap) / 20
    if stride < gap + 2 then
        -- Very narrow layouts cannot fit twenty separate segments.
        if right > left then
            dl:AddRectFilled({left, top}, {right, top + barH}, F.u32.border_strong)
            if score and score > 0 then dl:AddRectFilled({left, top}, {left + (right - left) * score / 100, top + barH}, F.u32.success) end
        end
        return
    end
    for i = 0, 19 do
        local a = math.floor(left + i * stride)
        local b = math.floor(left + (i + 1) * stride) - gap
        local fill = score and math.max(0, math.min(1, (score - i * 5) / 5)) or 0
        if fill < 1 then dl:AddRectFilled({a, top}, {b, top + barH}, F.u32.border_strong) end
        if fill > 0 then dl:AddRectFilled({a, top}, {a + (b - a) * fill, top + barH}, F.u32.success) end
    end
end

return Ratings

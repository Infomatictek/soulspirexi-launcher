package.path = './?.lua;channels/testing/payload/addons/vanacore/soulspire_core/?.lua;addons/vanacore/soulspire_core/?.lua;' .. package.path
local Guide = require('modules.soul_guide')
local Character = require('modules.character')
local roster = require('data.soul_guides')
local F = require('core.foundations')
assert(#roster == 66)
local reader = Guide.open('crimsonduelist')
assert(roster[reader.index].name == 'Thornveil')
local seen = {}
for i = 1, 66 do
    local item = roster[reader.index]
    assert(not seen[item.key] and #item.lines > 8, item.name)
    seen[item.key] = true
    for _, width in ipairs({ 370, 800 }) do
        reader:layout(nil, F, width, 240, 1)
        local function flat(s) return s:gsub('%s+', ''):gsub('#','') end
        local output = {}
        for _, row in ipairs(reader.lines) do
            assert(F.measureText(nil, row[1], 1) <= width, row[1])
            output[#output+1] = row[1]
        end
        assert(flat(table.concat(output)) == flat(table.concat(item.lines)), item.key)
        for page = 1, reader.pages do reader:action('right') end
        assert(reader.page == reader.pages)
        reader:action('left')
    end
    reader:action('down')
    assert(reader.page == 1)
end
assert(roster[reader.index].name == 'Thornveil')
local text = table.concat(roster[reader.index].lines)
assert(text:find('1 MP every 3 seconds', 1, true) and text:find('4% of maximum MP', 1, true))
for _, lvl in ipairs({10, 20, 30, 40, 50, 60, 70, 75}) do assert(text:find('Lv. ' .. lvl .. ' ', 1, true)) end
assert(text:find('cannot cast cures or Regen', 1, true) and text:find('Thorn Ward', 1, true))
assert(not text:find('40% of maximum MP', 1, true))
local service = { get_abilities_for_soul = function(_, id)
    assert(id == 'rdm_tank')
    local actions = {}
    for n = 1, 9 do
        actions[n] = { name = 'Test ' .. n, kind = 'ability', unlockLevel = 10, recast = '25s', description = 'Detail ' .. n }
    end
    actions[1].recast = '90s on activation'
    actions[2].description = 'Use a staff. 25s recast.'
    actions[3].description = 'Send your avatar. 25s base recast.'
    actions[4].description = 'Shortens another 15s recast.'
    return actions
end }
local ref = Guide.open('crimsonduelist', 'RDM', service)
ref:action('confirm')
local lines = ref:paragraphs()
assert(lines[1]:find(' / Recast 90s on activation$', 1))
assert(not lines[3]:find('25s') and lines[4] == 'Use a staff. 25s recast.')
assert(not lines[5]:find('25s') and lines[6] == 'Send your avatar. 25s base recast.')
assert(lines[8] == 'Shortens another 15s recast.')
local details = table.concat(lines)
assert(details:find('Lv. 10 Test 9 / Ability / 25s recast', 1, true))
assert(details:find('Detail 9', 1, true) and details:find('Garden of Thorns', 1, true))
ref:action('confirm')
assert(ref:paragraphs() == roster[ref.index].lines)
local fallback = Guide.open('bladewheel')
fallback:action('confirm')
assert(fallback:paragraphs()[1] == '#Key Mechanics & Stacks')
local c = setmetatable({ selected_idx = 1, get_entries = function()
    return {{ key = 'crimsonduelist', branch = 1 }}, {}, 1, 'RDM'
end }, Character)
assert(c:on_action('details') and c:has_modal())
assert(c:on_action('down') and c:on_action('confirm') and c.selected_idx == 1 and not c.confirm_entry)
assert(c:on_action('cancel') and not c:has_modal())
local file = io.open('cache/abilities.json', 'rb') or
    assert(io.open('channels/testing/payload/addons/vanacore/soulspire_core/cache/abilities.json', 'rb'))
local ability_package = assert(require('core.json').decode(file:read('*a')))
file:close()
local cache = setmetatable({ is_cache_usable = function() return true end },
    { __index = require('core.data_service') })
assert(cache:_index_abilities(ability_package))
local count = 0
for _, row in ipairs(require('data.soul_guides')) do
    local reader = Guide.open(row.key, row.job, cache)
    reader:action('confirm')
    local text = table.concat(reader:paragraphs(), ' ')
    for _, item in ipairs(cache:get_abilities_for_soul(row.id)) do
        assert(text:find(item.name, 1, true) and text:find(item.description, 1, true), item.id)
        count = count + 1
    end
end
assert(count == #ability_package.entries)
print('66 Soul guides, page content, input, MP help and all action descriptions passed', count)

-- Exercise the Testing payload with the actual UI helpers and a recording
-- draw list. No tooltip should need a button or change the socket target.
local Ratings = require('modules.soul_ratings')
local rated = 0
for _, entry in ipairs(roster) do
    local profile = Ratings.get(entry.id)
    assert(profile == Ratings.get(entry.key), entry.name)
    if profile then
        rated = rated + 1
        for _, mode in ipairs({profile, profile.alternate}) do
            for i = 1, 5 do
                local v = mode[i]
                assert(v == false or (v >= 0 and v <= 100 and v == math.floor(v)))
            end
        end
    end
end
assert(rated == 28 and Ratings.get('base') == nil and Ratings.get('skyborn') == nil)
assert(Ratings.get('aegistemplar') == Ratings.get('pld_tank'))
assert(Ratings.get('war_dps')[1] == 100 and Ratings.get('spartan')[1] == 48)
assert(Ratings.get('sensei')[1] == 43 and Ratings.get('pld_tank')[3] == 100)

local mx, my, tooltip, drawn, stack, wrapped, blocked = -1, -1, {}, {}, 0, 0, false
local function noop() end
local ui = {
    SetCursorScreenPos = noop,
    InvisibleButton = function() return false end,
    IsMouseHoveringRect = function(a, b)
        return mx >= a[1] and mx < b[1] and my >= a[2] and my < b[2]
    end,
    PushStyleColor = function() stack = stack + 1 end,
    PopStyleColor = function(n) stack = stack - (n or 1) end,
    PushTextWrapPos = function() wrapped = wrapped + 1 end,
    PopTextWrapPos = function() wrapped = wrapped - 1 end,
    BeginTooltip = function() return not blocked end,
    TextUnformatted = function(value) tooltip[#tooltip + 1] = value end,
    EndTooltip = function() assert(not blocked) end,
}
local dl = setmetatable({
    AddText = function(_, pos, _, text) drawn[text] = pos end,
}, { __index = function() return noop end })
local labels = { 'Damage', 'Survivability', 'Party Protection', 'Self-Sustain', 'Utility' }
local phrases = { 'whole fight', 'blocking', 'intercepting', 'own HP', 'removing ailments' }
for index, label in ipairs(labels) do
    for _, x in ipairs({ 21, 245, 419 }) do -- label, meter, number
        mx, my, tooltip = x, 40, {}
        Ratings.drawRow(ui, dl, F, Ratings.get('war_tank'), index + 1, 20, 32, 400, 21, 1)
        assert(tooltip[1] == label and tooltip[3]:find(phrases[index], 1, true), label)
        assert(stack == 0 and wrapped == 0)
    end
end
assert(tooltip[2] == 'No separate rating yet')
blocked, tooltip = true, {}
Ratings.drawRow(ui, dl, F, Ratings.get('war_tank'), 2, 20, 32, 400, 21, 1)
assert(#tooltip == 0 and stack == 0 and wrapped == 0)
blocked, mx, my = false, -1, -1

local preview = Character.new({soul_registry = require('core.soul_registry_generated')})
preview.player_info.main_job = 1
preview.refresh_player_context, preview.tick = noop, noop
local function inspect(height)
    drawn, tooltip = {}, {}
    preview:draw(ui, dl, F, {uiScale=1, mode='balanced'}, 0, 0, 1300, height or 620)
end
inspect()
assert(not drawn.Damage and not drawn['Ratings pending'])
preview.selected_idx = 4
inspect()
assert(drawn.Damage and drawn['48'] and drawn.Utility and not drawn['100'])
mx, my = unpack(drawn['Party Protection'])
inspect()
assert(tooltip[1] == 'Party Protection' and preview.selected_idx == 4 and not preview.confirm_entry)
preview.region, preview.confirm_entry = 'confirm_socket', preview:get_entries()[4]
inspect()
assert(#tooltip == 0 and not drawn.Damage)
mx, my = -1, -1

local guide = Guide.open('huntsman')
local function guidePage()
    drawn, tooltip = {}, {}
    guide:draw(ui, dl, F, 0, 0, 800, 250, 1)
end
guidePage()
assert(drawn['19'] and guide.perPage == 6 and guide.ratingRows == 12)
guide:action('right')
guidePage()
assert(drawn['58'])
mx, my = unpack(drawn.Utility)
guidePage()
assert(tooltip[1] == 'Utility')
guide:action('right')
guidePage()
assert(drawn[guide.lines[1][1]] and not drawn.Utility)
guide:action('confirm')
guidePage()
assert(guide.ratingRows == 0 and guide.page == 1 and #tooltip == 0)
guide:select(Guide.open('skyborn').index)
guidePage()
assert(drawn['Ratings pending'] and not drawn.Damage)
print('Soul ratings, selection, modal, guide pagination and hover help passed')

-- The inspector shows whole profiles or points to Guides. Locked Souls
-- from the verified cache and the legacy server catalog use the same scale.
preview.region, preview.confirm_entry = 'browse', nil
preview.player_info.main_job, preview.selected_idx = 11, 3
inspect(911)
assert(drawn['Tusker  /  100'] and drawn['19'] and drawn['Saurian  /  100'] and drawn['58'])
mx, my = unpack(drawn.Damage)
inspect(911)
assert(tooltip[1] == 'Damage' and tooltip[2]:find('58 / 100', 1, true))
mx, my = -1, -1
inspect()
assert(drawn['19'] and drawn['Saurian ratings in Guides'] and not drawn['58'])
inspect(500)
assert(drawn['Both modes in Guides'] and not drawn.Damage)
preview.player_info.main_job = 14
inspect()
assert(drawn['Ratings pending'] and not drawn.Damage)
preview.player_info.main_job, preview.selected_idx = 7, 2
preview.data_service = {
    is_cache_usable = function() return true end,
    get_souls_for_job = function()
        return {{ id='pld_tank', branchId=2, displayName='Martyr' }}
    end,
}
inspect()
assert(drawn['12'] and drawn['100'])
preview.data_service = nil
preview.crystal_state = { snapshot = function()
    return {catalog={entries={{id=2, key='aegistemplar'}}}}
end }
inspect()
assert(drawn['12'] and drawn['100'])
preview.crystal_state = nil

-- Check a page that contains both modes, then the transition to guide text.
guide = Guide.open('huntsman')
for page = 1, 2 do
    guide.page, drawn = page, {}
    guide:draw(ui, dl, F, 0, 0, 800, 290, 1)
    assert(guide.perPage == 8)
    if page == 1 then
        assert(drawn['19'] and drawn['58'])
    else
        assert(drawn['62'] and drawn[guide.lines[1][1]] and not drawn.Damage)
    end
end

-- Each full or empty segment needs a single rectangle. A partial segment
-- has a background and a fractional fill. Zero must not draw a sliver.
local function checkMeter(value, width, empty, filled)
    local counts = {[F.u32.success]=0, [F.u32.border_strong]=0}
    local meter = { AddRectFilled = function(_, a, b, color)
        assert(a[1] < b[1] and b[1] <= width and a[2] < b[2])
        counts[color] = counts[color] + 1
    end }
    Ratings.drawRow(ui, meter, F, {value}, 2, 0, 0, width, 21, 1)
    assert(counts[F.u32.border_strong] == empty and counts[F.u32.success] == filled)
end
checkMeter(false, 400, 20, 0)
checkMeter(0, 400, 20, 0)
checkMeter(4, 400, 20, 1)
checkMeter(48, 400, 11, 10)
checkMeter(100, 400, 0, 20)
checkMeter(0, 150, 1, 0)
checkMeter(48, 150, 1, 1)
Ratings.drawRow(ui, nil, F, {48}, 2, 0, 0, 400, 21, 1)

-- Help and Settings share the hub draw list with the underlying module.
local padding = require('core.imgui_constants').StyleVar.WindowPadding
local vars, windowHovered, insets = {}, true, nil
ui.PushStyleVar = function(key, value) vars[#vars + 1] = {key, value} end
ui.PopStyleVar = function(n) for _ = 1, n do assert(table.remove(vars)) end end
ui.BeginTooltip = function()
    local var = vars[#vars]
    if var and var[1] == padding then insets = var[2] end
    return not blocked
end
ui.IsWindowHovered = function() return windowHovered end
ui.GetWindowDrawList = function() return dl end
ui.GetIO = function() return {DisplaySize={1920,1080}} end
ui.Begin, ui.End = function() return true end, noop
local module = { id='character', label='Soul Sanctum', available=true, controller=preview }
local registry = { sections=function() return {module} end, index_of=function() return 1 end }
local focus = { hub_open=true, active_index=1, active_module=function() return module end }
local hub = require('core.ui').new(ui, registry, focus)
local function hubFrame()
    drawn, tooltip, insets = {}, {}, nil
    hub:draw_hub()
    assert(drawn.Damage and #vars == 0 and stack == 0 and wrapped == 0)
end
preview.player_info.main_job, preview.selected_idx = 1, 4
for _, showGuide in ipairs({false, true}) do
    preview.guide = showGuide and Guide.open('spartan') or nil
    mx, my = -1, -1
    hubFrame()
    mx, my = unpack(drawn.Damage)
    hubFrame()
    assert(tooltip[1] == 'Damage' and insets[1] > 0 and insets[2] > 0)
    blocked = true
    hubFrame()
    assert(insets and #tooltip == 0)
    blocked = false
    for _, cover in ipairs({'help', 'settings', 'other'}) do
        focus.help_open, hub.scale_panel_open, windowHovered = cover == 'help', cover == 'settings', cover ~= 'other'
        hubFrame()
        assert(not insets and #tooltip == 0, cover)
    end
    windowHovered = true
end
print('Alternate modes, meter geometry, catalog fallback, hub overlays and tooltip padding passed')

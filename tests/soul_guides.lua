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

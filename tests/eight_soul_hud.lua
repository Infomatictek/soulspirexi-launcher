-- Load the files that Testing ships. Its unmodified JSON and hash libraries
-- are inherited from the base package.
local root, base = ...
package.path = root .. '/?.lua;' .. base .. '/?.lua;' .. package.path
local hud = dofile(root .. '/soulhud/soulhud_layout.lua')
local tips = dofile(root .. '/soulhud/soulhud_tips.lua')
local function build(key, e8)
    return hud.build(key, { e8 = e8 })
end

for key, label in pairs({
    royaltactician = 'Composure', trickster = 'Momentum', bandit = 'Injury ranks',
    phantom = 'Slip', templar = 'Kindled Light', oathbreaker = 'Retaliation',
    blackbelt = 'TP', scarletweaver = 'Spell memory',
}) do
    local data = build(key, key == 'royaltactician' and '1000000' or '1')
    assert(data.bar.label == label and tips.isWired(key), key)
end

-- Snapshots from the server's eight_hud.pack, with base-36 timers and counters.
local cfl = build('scarletweaver', '1,1,Ice,,8,,,,Glacier,1,k,rs,1,1')
assert(cfl.sight[1].text == 'Glacier' and cfl.sight[1].focus and cfl.sight[1].copy)
assert(cfl.values.slot1_amount == 1000)
local arb = build('royaltactician', '101o001,06t0p003c004gb0000001016Rin').values
assert(arb.ally1 == 'Rin' and arb.ally1_bind == 'Cure x2, Haste' and arb.ally1_loan == 25)
assert(arb.ally1_debt == 120 and arb.ally1_cap == 160 and arb.ally1_ticks == 5)
assert(arb.ally1_paused == 1 and arb.ally1_core == 'Haste 42s')
local phantom = build('phantom', '1,1,Plain,2')
assert(phantom.pips.cur == 2 and phantom.pips.right:find('Plain', 1, true))
assert(build('phantom', '1').pips.right == 'Check loadout')
local keeper = build('templar', '1')
assert(keeper.pips.right == 'Check gear')
local lines = tips.element('templar', 'pips', { kv = keeper.values })
assert(lines[#lines].text == 'Equip a club and shield to resume healing.')

local service = require('core.data_service')
for _, key in ipairs({ 'thf_dps', 'thf_support', 'thf_tank' }) do
    local skills = service.resolve_eligible_weapon_skills('THF', key)
    assert(skills[2] and not skills[3] and not skills[9])
    assert((skills[26] == true) == (key == 'thf_tank'))
end

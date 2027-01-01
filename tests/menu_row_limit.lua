-- Run against the assembled Testing addon. The HUD and stats can arrive in either order.
local handlers, current, width = {}, {job=3, branch=3, known=true}, nil
addon = {path='.'}
vana = {
    time = {clock = function() return 1 end},
    events = {on = function(name, fn) handlers[name] = fn end},
    imgui = {GetIO = function() return {} end},
    game = {world = function() return {} end},
    soulspire = {
        enabled = function() return true end,
        identity = function() return current end,
        set_row_limit = function(chars) width = chars end,
        set_identity = function(job, branch) current = {job=job, branch=branch, known=true} end,
    },
}
dofile('soulspire_core.lua')
handlers.load()
local function packet(id, data)
    handlers.packet_in({id=id, data=data, size=#data})
end
local function stats(job)
    packet(0x061, string.rep('\0', 12) .. string.char(job, 0))
end
local function hud(key, job)
    packet(0x1FC, string.rep('\0', 4) .. 'OXHD' .. string.char(1, 1, job or 3, #key) .. string.rep('\0', 4) .. key)
end
assert(width == 19, 'load with Intercessor already selected')
stats(3)
assert(width == 19, 'first stats packet must preserve Intercessor labels')
stats(1)
assert(width == 16, 'switch to Warrior with stale Intercessor identity')
hud('valkyrie')
assert(width == 16, 'legacy HUD must not set the row width')
hud('whm_support')
assert(width == 19, 'HUD before job change')
stats(3)
assert(width == 19, 'matching job change must preserve Intercessor labels')
hud('whm_healer')
assert(width == 16, 'Bishop uses normal rows')
packet(0x00B, '')
packet(0x00A, '')
stats(3)
assert(width == 16, 'Bishop stats before Intercessor HUD')
hud('whm_support')
assert(width == 19, 'HUD after stats must restore full labels')
packet(0x00B, '')
packet(0x00A, '')
stats(3)
assert(width == 19, 'first stats after zoning')

-- The longest Dervish JA is Disorienting Flourish. A stale HUD must not
-- leave its wider rows enabled for a different job or another Dancer Soul.
hud('dnc_tank', 19)
assert(width == 21, 'Dervish HUD before Dancer stats')
stats(19)
assert(width == 21, 'Dancer stats must preserve Dervish labels')
for _, key in ipairs({'dnc_healer', 'dnc_dps'}) do
    hud(key, 19)
    assert(width == 16, key .. ' should restore normal rows')
    hud('dnc_tank', 19)
    assert(width == 21, 'Dervish should restore long labels')
end
stats(1)
assert(width == 16, 'job change with stale Dervish identity')
hud('whm_healer')
stats(19)
assert(width == 16, 'Dancer stats before Dervish HUD')
hud('dnc_tank', 19)
assert(width == 21, 'Dervish HUD after Dancer stats')
packet(0x00B, '')
packet(0x00A, '')
stats(19)
assert(width == 21, 'Dervish after zoning')
local skills = require('core.data_service').resolve_eligible_weapon_skills('DNC', 'dnc_tank')
assert(skills[3] and not skills[2], 'Dervish should list Sword')
local meters = {}
dofile('soulhud/souls/dnc_mirage_sentinel.lua')({registerSoul=function(def)
    for _, resource in ipairs(def.resources) do meters[resource.id] = resource end
end})
assert(meters.fan_dance_dt.max == 25)
assert(meters.deflecting_flourish.recastId == 152 and meters.deflecting_flourish.duration == 15)

local bridge = setmetatable({}, {__index = require('core.soulhud_bridge')})
local roster = require('soulhud.soulhud_roster')
bridge:handle_command('demo war_support')
assert(bridge.demo_key == nil)
bridge.dev_mode = true
local layout = require('soulhud.soulhud_layout')
local resets = 0
bridge.gauge_mod = {reset = function() resets = resets + 1 end}
bridge:handle_command('demo WAR_SUPPORT')
bridge:handle_command('demooff')
assert(bridge:handle_command('demo commander') == 'Unknown Soul role ID.')
assert(bridge.demo_key == 'commander' and resets == 1)
bridge:handle_command('demo')
assert(bridge.demo_key == nil and resets == 2)
assert(#roster.list == 66)
for _, row in ipairs(roster.list) do
    bridge:handle_command('demo ' .. row.id)
    assert(layout.hasBespoke(roster.get(row.id).key), row.id)
    assert(bridge.demo_key == row.key and roster.get(row.id) == row, row.id)
end
bridge:handle_command('demo off')
bridge:handle_command('demo commander')
assert(bridge.demo_key == nil)

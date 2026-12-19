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
local function hud(key)
    packet(0x1FC, string.rep('\0', 4) .. 'OXHD' .. string.char(1, 1, 3, #key) .. string.rep('\0', 4) .. key)
end
assert(width == 19, 'load with Intercessor already selected')
stats(3)
assert(width == 19, 'first stats packet must preserve Intercessor labels')
stats(1)
assert(width == 16, 'switch to Warrior with stale Intercessor identity')
hud('valkyrie')
assert(width == 19, 'HUD before job change')
stats(3)
assert(width == 19, 'matching job change must preserve Intercessor labels')
hud('bishop')
assert(width == 16, 'Bishop uses normal rows')
packet(0x00B, '')
packet(0x00A, '')
stats(3)
assert(width == 16, 'Bishop stats before Intercessor HUD')
hud('valkyrie')
assert(width == 19, 'HUD after stats must restore full labels')
packet(0x00B, '')
packet(0x00A, '')
stats(3)
assert(width == 19, 'first stats after zoning')

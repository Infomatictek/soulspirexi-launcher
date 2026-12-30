-- Run from the assembled Testing Ashita Core directory.
local handlers, messages = {}, {}
ashita = { events = { register = function(event, _, callback) handlers[event] = callback end } }
addon = {}
dofile('../soulspire_talents/soulspire_talents.lua')
assert(not next(handlers), 'Retired addon registered event handlers')
package.loaded.common = {}
package.loaded.imgui = {}
package.loaded['core.native_bridge'] = { query = function() end, main_menu_status = function() end }
local registry = require('core.registry').new()
assert(registry:find_index('character'))
assert(not registry:find_index('weapon_mastery') and not registry:find_index('soul_talents'))
local service = require('core.data_service')
local new = service.new
service.new = function(opts)
    local instance = new(opts)
    instance:record_sync_attempt({ reqId = 9, protocolVersion = 1, timeoutReason = 'no reply' })
    return instance
end
local output = print
print = function(message) messages[#messages + 1] = message end
addon.path = './'
dofile('soulspire_core.lua')
handlers.load()
addon.path = ''
for _, name in ipairs({ 'status', 'syncdiag' }) do
    local event = { command = '/soulspire ' .. name }
    handlers.command(event)
    assert(event.blocked)
end
local lines = table.concat(messages, '\n')
assert(lines:find('version=') and lines:find('syncdiag cache='), lines)
assert(lines:find('req=9 .-reason=no reply'), lines)
assert(not package.loaded['modules.weapon_mastery'] and not package.loaded['modules.soul_talents'])
output('PASS: retired Ashita addon, Core navigation and diagnostics')

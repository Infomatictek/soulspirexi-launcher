-- Exercise the registered handler and real focus stack on the assembled native addon.
local handlers, io_state, world = {}, {}, {}
addon = {}
vana = {
    events = { on = function(name, handler) handlers[name] = handler end },
    imgui = { GetIO = function() return io_state end },
    game = { world = function() return world end },
}
dofile('soulspire_core.lua')
handlers.load()
local key = handlers.key
local function open()
    assert(handlers.command({command = '/soulspire'}))
end
assert(not key(27, 1, false))
open()
assert(not key(27, 0xC0010001, false))
assert(not key(27, -1073676287, false))
assert(not key(27, 1, true))
world.chat_open = true
assert(not key(27, 1, false))
world.chat_open = false
io_state.WantTextInput = true
assert(not key(27, 1, false))
io_state.WantTextInput = false
assert(key(27, 0x10001, false))
assert(not key(27, 1, false), 'Esc should close Core')
open()
assert(not key({wparam = 27, down = false}))
local event = {wparam = 8, down = true}
assert(key(event) and event.blocked)
assert(not key(27, 1, false), 'Back should close Core')

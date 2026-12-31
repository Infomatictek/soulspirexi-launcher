-- Exercise the registered handler and real focus stack on the assembled native addon.
local handlers, io_state, world = {}, {}, {}
addon = {}
local held, reason
local now = 1
vana = {
    time = { clock = function() return now end },
    soulspire = {
        enabled = function() return true end,
        acquire_ui_input = function() held = true end,
        release_ui_input = function(_, why) held, reason = false, why end,
    },
    events = { on = function(name, handler) handlers[name] = handler end },
    imgui = { GetIO = function() return io_state end },
    game = { world = function() return world end },
}
local core = dofile('soulspire_core.lua')
handlers.load()
local registry = require('core.registry').new()
assert(registry:find_index('character') and registry:find_index('abilities'))
for _, name in ipairs({'weapon_mastery','soul_talents','soulforge','talents','forge','ws'}) do
    assert(not registry:find_index(name), name)
end
for _, command in ipairs({'/talents','/soulforge','/soulspire talents','/soulspire soulforge','/soulspire soultalents'}) do
    handlers.command({command=command})
    assert(not held and not core.get_state().focus:is_hub_open(), command)
end
local key = handlers.key
local function open()
    assert(handlers.command({command = '/soulspire'}))
    assert(held)
end
assert(not key(27, 1, false))
open()
local focus = core.get_state().focus
assert(focus:active_module().id == 'character')
focus:switch_module(1)
assert(focus:active_module().id == 'abilities')
focus:switch_module(1)
assert(focus:active_module().id == 'camps')
focus:switch_module(1)
assert(focus:active_module().id == 'utilities')
focus:switch_module(1)
assert(focus:active_module().id == 'character')
assert(not package.loaded['soulforge.soulforge_state'] and not package.loaded['modules.soul_talents'])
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
assert(not held and reason == 'keyboard_close')
open()
assert(not key(0x09, 0x200F0001, false))
assert(not key(0x1B, 0x20010001, false))
assert(not key(0x0D, 0x201C0001, false))
assert(not key(0x5A, 1, false))
assert(key(0x59, 0x00150001, false)) -- Help
assert(key(0x59, 0x40150001, false)) -- held, must not toggle back
assert(key(27, 0x00010001, false) and held) -- dismiss Help only
assert(key(27, 0x40010001, false) and held)
assert(key(8, 0x000E0001, false) and not held)
open()
local state = core.get_state()
local count = state.runtime_diag.actions_dispatched
local enter = {wparam = 13, down = true}
assert(key(enter) and enter.blocked)
assert(key(32, 1, false))
assert(state.runtime_diag.actions_dispatched == count)
now = now + 0.3
assert(not key(9, 0x600F0001, false))
assert(key(13, 0x401C0001, false))
assert(state.runtime_diag.actions_dispatched == count)
assert(key(0x28, 0x41500001, false))
assert(state.runtime_diag.actions_dispatched == count + 1)
assert(key(13, 1, false))
assert(state.runtime_diag.actions_dispatched == count + 2)
core.close_hub()
for i = 1, 2 do
    open()
    handlers.xinput_button({button = 13, state = 1})
    assert(not held, 'B should close Core on every reopen')
    handlers.xinput_button({button = 13, state = 0})
end
open()
handlers.xinput_button({button = 1, state = 1})
assert(next(state.input.pad_owner))
assert(key(27, 1, false) and not held)
assert(not next(state.input.pad_owner) and not next(state.input.repeat_state))
assert(state.input.confirm_guard_until == 0)

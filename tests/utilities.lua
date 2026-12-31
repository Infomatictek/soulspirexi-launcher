-- Exercise the actual assembled Testing hub with private packet capture.
local events, sent, fail = {}, {}, false
addon = { path = '.' }
vana = {
    time = { clock = function() return 10 end },
    events = { on = function(name, f) events[name] = f end },
    imgui = { GetIO = function() return {} end },
    game = { world = function() return {} end },
    soulspire = { enabled = function() return true end },
    packets = { inject = function(incoming, id, bytes)
        if id ~= 0x0B5 then return end
        if fail then return false end
        assert(not incoming and #bytes % 4 == 0 and bytes:byte(5) == 0x18)
        sent[#sent + 1] = bytes:match('^......([^%z]+)')
        return true
    end },
}
local core = dofile('soulspire_core.lua')
events.load()
local focus = core.get_state().focus
core.open_hub('camps')
focus:handle_action('module_next')
assert(focus:active_module().id == 'utilities')
local menu = focus:active_module().controller
local before = #sent
for i = 1, 4 do
    if i > 1 then core.open_hub('utilities') focus:handle_action('down') end
    focus:handle_action('confirm')
    assert(not focus:is_hub_open() and sent[before+i] == '!soulhud menu ' .. i)
    menu:choose(i)
    assert(#sent == before+i)
end
core.open_hub('utilities')
focus:handle_action('down')
focus:handle_action('confirm')
assert(not focus:is_hub_open() and menu.hud.config_open and #sent == before+4)
core.open_hub('utilities')
focus:handle_action('down')
fail = true
focus:handle_action('confirm')
assert(focus:is_hub_open() and menu.error and #sent == before+4)
fail = false
local F = { u32 = {}, drawPanelFrame = function() end,
    drawBeveledCtaButton = function(_, _, id) return id == '##utility_3' end }
menu:draw({}, {}, F, {uiScale=1}, 0, 0, 780, 340)
assert(not focus:is_hub_open() and sent[#sent] == '!soulhud menu 3')
core.open_hub('utilities')
focus:handle_action('cancel')
assert(not focus:is_hub_open() and #sent == before+5)

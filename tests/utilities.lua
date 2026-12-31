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
assert(focus:is_hub_open() and menu.sub==5 and #sent == before+4)
local mode=menu.hud.cfg.mode
focus:handle_action('confirm')
assert(menu.hud.cfg.mode~=mode and not menu.hud.config_open)
local cfg=menu.hud.cfg
cfg.scale=2
menu:choose(3)
assert(cfg.scale==0.75)
focus:handle_action('left')
assert(cfg.scale==2)
cfg.opacity=0.25
menu:choose(4,-1)
assert(cfg.opacity==1)
focus:handle_action('right')
assert(cfg.opacity==0.25)
menu:choose(5)
local locked=cfg.locked
menu:choose(1)
assert(cfg.locked~=locked)
menu:choose(6)
assert(menu.start==9)
menu:choose(3)
assert(cfg.scale==1 and cfg.x==560 and cfg.y==40)
menu:choose(4)
assert(menu.start==5)
focus:handle_action('cancel')
assert(focus:is_hub_open() and not menu.sub)
focus:handle_action('down')
focus:handle_action('confirm')
assert(menu.sub==6 and menu:rows()[1][1]=='Stop preview')
local getter=menu.preview
menu.preview=function() return nil end
menu:choose(2)
assert(menu.error and focus:is_hub_open())
menu.preview=getter
focus:handle_action('cancel')
focus:handle_action('cancel')
core.open_hub('utilities')
focus:handle_action('down')
fail = true
focus:handle_action('confirm')
assert(focus:is_hub_open() and menu.error and #sent == before+4)
fail = false
local F = { u32 = {}, drawPanelFrame = function() end,
    drawBeveledCtaButton = function(_, _, id) return id == '##utility_3' end }
local click=F.drawBeveledCtaButton
local lines={}
F.drawBeveledCtaButton=function(_,_,id) return false,id=='##utility_2' end
F.fitText=function(_,text) return text end
F.drawShadowText=function(_,_,_,_,text) lines[#lines+1]=text end
menu:draw({}, {}, F, {uiScale=1}, 0, 0, 780, 340)
assert(lines[1]=='Tools for your current Soul')
F.drawBeveledCtaButton=click
menu:draw({}, {}, F, {uiScale=1}, 0, 0, 780, 340)
assert(not focus:is_hub_open() and sent[#sent] == '!soulhud menu 3')
core.open_hub('utilities')
focus:handle_action('cancel')
assert(not focus:is_hub_open() and #sent == before+5)

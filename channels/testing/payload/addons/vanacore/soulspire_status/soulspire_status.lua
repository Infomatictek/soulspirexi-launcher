addon.name = 'soulspire_status'
addon.author = 'SoulspireXI'
addon.version = '1.0.0'
addon.desc = 'Float enemy HP and timed effects over the target. /ke'

local function word(s, i)
    return s:byte(i) + 256 * s:byte(i + 1)
end

local function uint(s, i)
    return word(s, i) + 65536 * word(s, i + 2)
end

local function target()
    local t = vana.game.target()
    if not t or not t.active then return end
    local e = vana.game.entity(t.index)
    if e and e.id == t.id and e.is_monster and e.valid_target and e.hpp > 0 then return e end
end

local prefs = vana.settings.register({defaults={visible=true}})
local catalog = {}
-- Custom effect names come from Core's generated status registry.
if addon.path then
    local path = addon.path:gsub('[/\\]+$', '') .. '/../soulspire_core/soulhud/status_catalog.lua'
    local ok, data = pcall(dofile,path)
    if ok and type(data) == 'table' then catalog = data.byEffectId or {} end
end

local snapshot
local function clear() snapshot = nil end
vana.events.on('zone_out',clear)
vana.events.on('zone_change',clear)
vana.events.on('logout',clear)
vana.events.on('command',function(e)
    local cmd = e.command:lower()
    if cmd ~= '/ke' and cmd ~= '/kazenoeye' then return false end
    prefs.data.visible = not prefs.data.visible
    prefs:save()
    clear()
    return true
end)

vana.events.on('packet_in',function(e)
    if e.id ~= 0x1FE or e.injected or e.blocked or not prefs.data.visible or vana.game.zoning() then return end
    local data = e.data
    if type(data) ~= 'string' or #data < 16 or #data ~= e.size or data:byte(9) ~= 1 then return end
    local tag, id = data:sub(5,8), uint(data,13)
    if tag ~= 'SSKE' and tag ~= 'OXKE' then return end
    local op, count = data:byte(10,11)
    if count > 30 or #data ~= 16+count*8 then return end
    if op == 2 and count == 0 and snapshot and snapshot.id == id then clear() end
    if op ~= 1 then return end
    local t = vana.game.target()
    if not t or not t.active or t.id ~= id then return end
    local now = vana.time.clock()
    local list = {id=id, expires=now+7}
    for i=17,#data,8 do
        local effect, ms = word(data,i+2), uint(data,i+4)
        local entry = catalog[effect] or (vana.gamedata and vana.gamedata.status_effects and vana.gamedata.status_effects[effect])
        local expiry
        if ms ~= 4294967295 then expiry = now + ms/1000 end
        list[#list+1] = {label=entry and entry.name or ('Effect ' .. effect), expires=expiry}
    end
    snapshot = list
end)

vana.events.on('present',function()
    if not prefs.data.visible or vana.game.zoning() then return end
    local e = target()
    if not e then clear() return end
    local ui, now = vana.imgui, vana.time.clock()
    local lines = { ('HP  %d%%'):format(e.hpp) }
    if snapshot and snapshot.id == e.id and snapshot.expires > now then
        local active = {}
        for _, item in ipairs(snapshot) do
            if not item.expires or item.expires > now then
                local time = item.expires and (' %ds'):format(math.ceil(item.expires-now)) or ''
                active[#active+1] = item.label .. time
            end
        end
        for i=1,math.min(#active,8),2 do
            lines[#lines+1] = table.concat(active, '     ', i, math.min(i+1,#active))
        end
        if #active > 8 then lines[#lines+1] = ('+%d more'):format(#active-8) end
    end
    local width, step = 164, ui.GetTextLineHeightWithSpacing()
    for _, line in ipairs(lines) do width = math.max(width, ui.CalcTextSize(line)+24) end
    local sw, sh = vana.ui.screen()
    local height = #lines*step+18
    local x = math.max(0, math.min(sw-width, (e.name_x or sw/2)-width/2))
    local y = math.max(0, math.min(sh-height, e.name_top and e.name_top-height-6 or sh*0.12))
    local dl = ui.GetBackgroundDrawList()
    dl:AddRectFilled({x,y}, {x+width,y+height}, 0xDB21170F, 6)
    dl:AddRectFilled({x+8,y+height-8}, {x+width-8,y+height-4}, 0xFF443931, 2)
    dl:AddRectFilled({x+8,y+height-8}, {x+8+(width-16)*e.hpp/100,y+height-4}, 0xFF7772F5, 2)
    for i, line in ipairs(lines) do
        dl:AddText({x+12,y+6+(i-1)*step}, i==1 and 0xFF94DEFF or 0xFFF6F2E9, line)
    end
end)

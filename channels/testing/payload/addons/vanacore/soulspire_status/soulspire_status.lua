addon.name = 'soulspire_status'
addon.author = 'SoulspireXI'
addon.version = '1.1.0'
addon.desc = 'Float enemy HP and timed effects over the target. /ke'

local visibility=dofile(addon.path..'/../soulspire_core/core/monster_visibility.lua')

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

local snapshot,plate
local function clear()
    visibility.destroy(plate)
    plate,snapshot=nil,nil
end
vana.events.on('unload',clear)
local function reset()
    clear()
    visibility.reset()
end
vana.events.on('zone_out',reset)
vana.events.on('zone_change',reset)
vana.events.on('logout',reset)
vana.events.on('command',function(e)
    local cmd = e.command:lower()
    if cmd ~= '/ke' and cmd ~= '/kazenoeye' then return false end
    prefs.data.visible = not prefs.data.visible
    prefs:save()
    clear()
    return true
end)

vana.events.on('packet_in',function(e)
    if visibility.receive(e) then return true end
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
    if not prefs.data.visible or vana.game.zoning() then clear() return end
    local e = target()
    if not e then clear() return end
    local entries=visibility.current()
    if not entries then
        visibility.destroy(plate)
        plate=nil
        return
    end
    if not visibility.visible(e,entries) or not vana.world.attach then
        if plate then visibility.show(plate,false) end
        return
    end
    local now=vana.time.clock()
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
    local text=table.concat(lines,'\n')
    if plate and plate.id==e.id and plate.text==text and plate.index==e.index then
        visibility.show(plate,true)
        return
    end
    visibility.destroy(plate)
    plate={id=e.id,index=e.index,text=text}
    local function box(kind,x,y,options)
        return visibility.attach(plate,e.index,'above',x,y,kind,options)
    end
    local label=box('text',0,-16,{text=text,size=15,color='#E9F2F6',padding=6,background='#0F1721DB'})
    local width=math.max(144,label.width)
    local fill=math.max(1,math.floor(width*e.hpp/100))
    box('rect',0,-10,{width=width,height=5,color='#313944',radius=2})
    box('rect',(fill-width)/2,-10,{width=fill,height=5,color='#F57277',radius=2})
    visibility.show(plate,true)
end)

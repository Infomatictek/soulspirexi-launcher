addon.name = 'soulspire_levels'
addon.author = 'SoulspireXI'
addon.version = '1.2.0'
addon.desc = 'Show the server level and difficulty beside visible monster names. /moblevels'

local visibility=dofile(addon.path..'/../soulspire_core/core/monster_visibility.lua')

-- Native widget colors are AARRGGBB. Use dark lettering on light fills.
local dark, white = 0xFF0D1520, 0xFFFFFFFF
local ranks = {
    [0] = {'TW',  'Too weak to be worthwhile', 'Slate',  0xFF596370, white},
    [1] = {'IEP', 'Incredibly easy prey',      'Blue',   0xFF1D3D96, white},
    [2] = {'EP',  'Easy prey',                 'Cyan',   0xFF65DAF8, dark},
    [3] = {'DC',  'Decent challenge',          'Green',  0xFF66DE91, dark},
    [4] = {'EM',  'Even match',                'Gold',   0xFFFFD654, dark},
    [5] = {'T',   'Tough',                     'Orange', 0xFFFF9447, dark},
    [6] = {'VT',  'Very tough',                'Red',    0xFFC33230, white},
    [7] = {'IT',  'Incredibly tough',          'Violet', 0xFF792FC1, white},
    [8] = {'IT+', 'Incredibly tough +, extreme risk', 'Magenta', 0xFFA01A72, white},
    [9] = {'IT++','Incredibly tough ++, avoid', 'Crimson', 0xFF80001B, white},
}
local prefs=vana.settings.register({defaults={visible=true,labels=false}})
local plates={}
local function removePlates()
    for index,plate in pairs(plates) do
        visibility.destroy(plate)
        plates[index]=nil
    end
end
local function reset()
    removePlates()
    visibility.reset()
end
vana.events.on('unload',reset)
vana.events.on('zone_out',reset)
vana.events.on('zone_change',reset)
vana.events.on('logout',reset)

vana.events.on('packet_in',function(e)
    if visibility.receive(e) then return true end
end)

local function draw(index,mob,entry,selected)
    local grade=ranks[entry.rank]
    local tag=selected and visibility.advice(entry) or (prefs.data.labels or entry.rank==9) and grade[1]
    local side=mob.name_x<100 and 'right' or 'left'
    local plate=plates[index]
    if plate and plate.id==entry.id and plate.rank==entry.rank and plate.lv==entry.lv
        and plate.side==side and plate.tag==tag then
        visibility.show(plate,true)
        return
    end
    visibility.destroy(plate)
    plate={id=entry.id,rank=entry.rank,lv=entry.lv,side=side,tag=tag}
    plates[index]=plate
    local sign=side=='left' and -1 or 1
    local function box(kind,offset,options)
        return visibility.attach(plate,index,side,sign*offset,0,kind,options)
    end
    local diameter=entry.lv>=100 and 34 or 28
    box('rect',4,{width=diameter+4,height=diameter+4,radius=diameter/2+2,color='#080D13EF'})
    box('rect',6,{width=diameter,height=diameter,radius=diameter/2,color=grade[4]})
    local number=box('text',6,{text=tostring(entry.lv),bold=true,size=15,padding=0,
        background='#00000000',color=grade[5]})
    vana.world.update(number,{x=sign*(6+(diameter-number.width)/2)})
    if tag then
        box('text',diameter+10,{text=tag,bold=true,size=13,padding=3,
            background='#080D13EF',color=white})
    end
    visibility.show(plate,true)
end

vana.events.on('present',function()
    local entries=prefs.data.visible and visibility.current()
    if not entries then removePlates() return end
    -- Only the selected target gets a badge beyond the nearest page.
    local target=vana.game.target()
    local function wanted(index,entry)
        return entry and entry.lv>0 and (not entry.extra or
            (target and target.active and target.index==index and target.id==entry.id))
    end
    for index,plate in pairs(plates) do
        if not wanted(index,entries[index]) then
            visibility.destroy(plate)
            plates[index]=nil
        end
    end
    for index,entry in pairs(entries) do
        if wanted(index,entry) then
            local mob=vana.game.entity(index)
            if not mob or mob.id~=entry.id or not mob.is_monster or mob.hpp<=0 then
                entries[index]=nil
                visibility.destroy(plates[index])
                plates[index]=nil
            elseif visibility.visible(mob,entries) and vana.world.attach and vana.world.update then
                draw(index,mob,entry,target and target.active and target.index==index and target.id==entry.id)
            elseif plates[index] then
                visibility.show(plates[index],false)
            end
        end
    end
end)

vana.events.on('command',function(e)
    local verb,op=e.command:lower():match('^/(%S+)%s*(.-)$')
    if verb~='moblevels' then return false end
    if op=='legend' then
        for i=0,9 do
            local row=ranks[i]
            vana.chat.write(row[3]..'  '..row[1]..'  '..row[2],106)
        end
        return true
    end
    if op=='labels' then
        prefs.data.labels=not prefs.data.labels
        vana.chat.write('Difficulty labels '..(prefs.data.labels and 'on.' or 'off.'),106)
    elseif op=='' or op=='on' or op=='off' then
        prefs.data.visible=op=='on' or (op=='' and not prefs.data.visible)
        reset()
        vana.chat.write('Monster levels '..(prefs.data.visible and 'on.' or 'off.'),106)
    else
        vana.chat.write('Use /moblevels on, off, labels or legend.',106)
        return true
    end
    prefs:save()
    return true
end)

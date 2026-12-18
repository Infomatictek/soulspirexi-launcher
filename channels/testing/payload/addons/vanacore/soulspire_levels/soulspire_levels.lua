addon.name = 'soulspire_levels'
addon.author = 'SoulspireXI'
addon.version = '1.1.0'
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
}
local prefs=vana.settings.register({defaults={visible=true,labels=false}})
local entries, owner, zone, level = {}, nil, nil, nil
local plates={}
local function reset()
    for index,plate in pairs(plates) do
        visibility.destroy(plate)
        plates[index]=nil
    end
    entries,owner,zone,level={},nil,nil,nil
end
vana.events.on('unload',reset)
vana.events.on('zone_out',reset)
vana.events.on('zone_change',reset)
vana.events.on('logout',reset)

local function ready()
    if not prefs.data.visible or vana.game.zoning() then reset() return false end
    local id,area,_,lv,status=vana.game.self()
    if not id or id==0 or not lv or lv==0 or status==2 or status==3 or status==4 then
        reset()
        return false
    end
    if id~=owner or area~=zone or lv~=level then
        reset()
        owner,zone,level=id,area,lv
    end
    return true
end

local function word(d,i)
    return d:byte(i)+256*d:byte(i+1)
end
local function uint(d,i)
    return word(d,i)+65536*word(d,i+2)
end

vana.events.on('packet_in',function(e)
    if e.injected or e.blocked or (e.id~=0x1FE and e.id~=0x029) then return end
    local d=e.data
    if type(d)~='string' or e.size~=#d then return end
    if e.id==0x1FE then
        if d:sub(5,8)~='SSML' then return end
        if not ready() or #d<16 or d:byte(9)~=1 or d:byte(10)~=level or uint(d,13)~=owner then return true end
        local n=d:byte(11)
        if n>30 or #d~=16+8*n then return true end
        local fresh,expires={},vana.time.clock()+5
        for i=17,#d,8 do
            local id,index,lv,rank=uint(d,i),word(d,i+4),d:byte(i+6),d:byte(i+7)
            if id~=0 and index>0 and lv>0 and ranks[rank] then
                fresh[index]={id=id,lv=lv,rank=rank,expires=expires}
            end
        end
        entries=fresh
        return true
    end
    -- Normal /check carries the same level and grade (64..71). Never
    -- issue automatic checks or infer difficulty from the level difference.
    if #d~=28 or not ready() or uint(d,5)~=owner then return end
    local msg,index,id=word(d,25)%32768,word(d,23),uint(d,9)
    if msg==249 then
        if entries[index] and entries[index].id==id then entries[index]=nil end
    elseif msg>=170 and msg<=178 and index>0 then
        local lv,rank=uint(d,13),uint(d,17)-64
        local mob=vana.game.entity(index)
        if mob and mob.id==id and mob.is_monster and lv>0 and lv<=255 and ranks[rank] then
            entries[index]={id=id,lv=lv,rank=rank,expires=vana.time.clock()+30}
        end
    end
end)

local function draw(index,mob,entry)
    local tag=prefs.data.labels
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
    local grade=ranks[entry.rank]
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
        box('text',diameter+10,{text=grade[1],bold=true,size=13,padding=3,
            background='#080D13EF',color=white})
    end
    visibility.show(plate,true)
end

vana.events.on('present',function()
    if not ready() then return end
    local now=vana.time.clock()
    for index,plate in pairs(plates) do
        if not entries[index] then
            visibility.destroy(plate)
            plates[index]=nil
        end
    end
    for index,entry in pairs(entries) do
        local mob=vana.game.entity(index)
        if now>=entry.expires or not mob or mob.id~=entry.id or not mob.is_monster or mob.hpp<=0 then
            entries[index]=nil
            visibility.destroy(plates[index])
            plates[index]=nil
        elseif visibility.visible(mob) and vana.world.attach and vana.world.update then
            draw(index,mob,entry)
        elseif plates[index] then
            visibility.show(plates[index],false)
        end
    end
end)

vana.events.on('command',function(e)
    local verb,op=e.command:lower():match('^/(%S+)%s*(.-)$')
    if verb~='moblevels' then return false end
    if op=='legend' then
        for i=0,7 do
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

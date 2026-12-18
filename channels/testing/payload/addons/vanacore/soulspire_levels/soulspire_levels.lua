addon.name = 'soulspire_levels'
addon.author = 'SoulspireXI'
addon.version = '1.0.0'
addon.desc = 'Show the server level and difficulty beside visible monster names. /moblevels'

-- ImGui packed colors are AABBGGRR. Use dark lettering on light fills.
local dark, white = 0xFF20150D, 0xFFFFFFFF
local ranks = {
    [0] = {'TW',  'Too weak to be worthwhile', 'Slate',  0xFF706359, white},
    [1] = {'IEP', 'Incredibly easy prey',      'Blue',   0xFF963D1D, white},
    [2] = {'EP',  'Easy prey',                 'Cyan',   0xFFF8DA65, dark},
    [3] = {'DC',  'Decent challenge',          'Green',  0xFF91DE66, dark},
    [4] = {'EM',  'Even match',                'Gold',   0xFF54D6FF, dark},
    [5] = {'T',   'Tough',                     'Orange', 0xFF4794FF, dark},
    [6] = {'VT',  'Very tough',                'Red',    0xFF3032C3, white},
    [7] = {'IT',  'Incredibly tough',          'Violet', 0xFFC12F79, white},
}
local prefs=vana.settings.register({defaults={visible=true,labels=false}})
local entries, owner, zone, level = {}, nil, nil, nil
local function reset()
    entries,owner,zone,level={},nil,nil,nil
end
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
        entries,owner,zone,level={},id,area,lv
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

local function draw(ui,dl,mob,entry,sw,sh)
    local top,bottom=mob.name_top,mob.name_bottom
    if not mob.name_x or not top or not bottom or bottom<=top then return end
    local name=vana.encoding.from_shift_jis(mob.name) or mob.name
    local text=tostring(entry.lv)
    local tw,th=ui.CalcTextSize(text)
    local nw,nh=ui.CalcTextSize(name)
    local r=math.ceil(math.max(tw,th)*0.5)+4
    local grade=ranks[entry.rank]
    local tag=prefs.data.labels and grade[1] or nil
    local extra=tag and ui.CalcTextSize(tag)+10 or 0
    -- name_x is the center, not the left edge. Account for game font scale.
    local gap=math.ceil(nw*math.max(1,(bottom-top)/math.max(1,nh))/2)+6+r
    local x,y=math.floor(mob.name_x-gap),math.floor((top+bottom)/2)
    local side=-1
    if x-r-extra<2 then x,side=math.ceil(mob.name_x+gap),1 end
    if y-r<2 or y+r>sh-2 or x+r+extra>sw-2 or x-r<2 then return end
    dl:AddCircleFilled({x,y},r+2,0xEF130D08,32)
    dl:AddCircleFilled({x,y},r,grade[4],32)
    dl:AddText({math.floor(x-tw/2),math.floor(y-th/2)},grade[5],text)
    if tag then
        local left=side<0 and x-r-extra-2 or x+r+2
        dl:AddRectFilled({left,y-th/2-2},{left+extra,y+th/2+2},0xEF130D08,4)
        dl:AddText({left+5,math.floor(y-th/2)},white,tag)
    end
end

vana.events.on('present',function()
    if not ready() or not next(entries) then return end
    local ui,now=vana.imgui,vana.time.clock()
    local dl=ui.GetBackgroundDrawList()
    local sw,sh=vana.ui.screen()
    for index,entry in pairs(entries) do
        local mob=vana.game.entity(index)
        if now>=entry.expires or not mob or mob.id~=entry.id or not mob.is_monster or mob.hpp<=0 then
            entries[index]=nil
        elseif mob.valid_target then
            draw(ui,dl,mob,entry,sw,sh)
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

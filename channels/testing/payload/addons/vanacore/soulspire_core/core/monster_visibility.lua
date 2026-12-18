-- Shared by independent native utilities. A cached name position and a
-- targetable flag are not evidence of an unobstructed camera ray.
local M = {}

-- Each add-on has its own copy. No dependency on the Levels switch.
local seen,owner,zone,level,expires,continuation
local readAfter,hideMonsters=0,true
function M.reset()
    seen,owner,zone,level,expires,continuation=nil,nil,nil,nil,nil,nil
    readAfter=0
end

local function viewer()
    if vana.game.zoning() then return end
    local id,area,_,lv,_,_,status=vana.game.self()
    if id and id~=0 and lv and lv>0 and status and status~=2 and status~=3 and status~=4 then
        return id,area,lv
    end
end

local function word(d,i)
    return d:byte(i)+256*d:byte(i+1)
end
local function uint(d,i)
    return word(d,i)+65536*word(d,i+2)
end

-- Core and every consumer suppress this private carrier for the game.
-- VanaCore still gives later consumers the original bytes with blocked=true.
function M.receive(e)
    local d=e.data
    if e.id~=0x1FE or type(d)~='string' or d:sub(5,8)~='SSML' then return false end
    if e.injected then return true end
    local id,area,lv=viewer()
    if not id then M.reset() return true end
    if #d<16 or e.size~=#d or d:byte(9)~=1 or d:byte(10)~=lv or uint(d,13)~=id then return true end
    local n=d:byte(11)
    if n>30 or #d~=16+8*n then return true end
    local page,now=d:byte(12),vana.time.clock()
    local extra=page>=128
    if extra then
        -- Ignore a late or orphaned continuation. Extra rows never renew
        -- the lease or resurrect entries removed by the next first page.
        if page~=continuation or owner~=id or zone~=area or level~=lv or now>=expires then return true end
    else
        seen,owner,zone,level,expires={},id,area,lv,now+5
    end
    continuation=n==30 and (128+page%128) or nil
    for i=17,#d,8 do
        local mob,index,value,rank=uint(d,i),word(d,i+4),d:byte(i+6),d:byte(i+7)
        if mob~=0 and index>0 and ((value>0 and rank<=7) or (value==0 and rank==255)) then
            seen[index]={id=mob,lv=value,rank=rank,extra=extra}
        end
    end
    return true
end

-- Query switches once per frame, not per monster. Attached widgets can keep
-- an anchor alive even while the underlying name is deliberately suppressed.
function M.current()
    if not seen or not next(seen) then return end
    local id,area,lv=viewer()
    local now=vana.time.clock()
    if id~=owner or area~=zone or lv~=level or now>=expires then
        M.reset()
        return
    end
    if not (vana.ui and vana.ui.interface_hidden and vana.gameui and vana.gameui.hidden
        and vana.config and vana.config.get) then return end
    if vana.ui.interface_hidden() or vana.gameui.hidden('nameplates') then return end
    -- config.get calls Win32's INI reader. Only this preference is cached.
    if now>=readAfter then
        hideMonsters=tonumber(vana.config.get('graphics','nameplates.hidemonsters','0'))~=0
        readAfter=now+0.2
    end
    if hideMonsters then return end
    return seen
end

function M.visible(mob,entries)
    local world=vana.world
    local entry=entries and mob and entries[mob.index]
    if not entry or entry.id~=mob.id then return false end
    if not (world and world.visible and mob and mob.is_monster and mob.valid_target
        and mob.hpp>0 and mob.name_x and mob.name_top and mob.name_bottom
        and mob.name_bottom>mob.name_top and mob.x and mob.y and mob.z) then return false end
    -- FFXI uses decreasing Z for height. Aim above the floor, low enough
    -- that a name protruding above cover cannot reveal a hidden monster.
    return world.visible(mob.x,mob.y,mob.z-0.5)==true
end

-- Never show a widget at screen coordinates, even during construction.
-- Native name attachments test each pixel against the world's depth buffer.
function M.attach(group,index,side,x,y,kind,options)
    options.visible=false
    local box=vana.ui[kind](options)
    group[#group+1]=box
    vana.world.attach(box,index,{side=side,x=x,y=y,walls=true})
    return box
end

function M.show(group,visible)
    for _,box in ipairs(group) do box.visible=visible end
end

function M.destroy(group)
    if group then
        for _,box in ipairs(group) do box:destroy() end
    end
end

return M

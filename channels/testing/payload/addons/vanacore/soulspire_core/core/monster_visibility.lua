-- Shared by independent native utilities. A cached name position and a
-- targetable flag are not evidence of an unobstructed camera ray.
local M = {}

function M.visible(mob)
    local world=vana.world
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

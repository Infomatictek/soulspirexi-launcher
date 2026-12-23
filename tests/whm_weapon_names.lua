-- Pass the matching VanaCore source or extracted runtime root as argument 1.
local core=arg[2] or 'channels/testing/payload/addons/vanacore/soulspire_core/'
package.path=assert(arg[1])..'/addons/vanacore/libs/?.lua;'..package.path
local resources=require('windower.res.weapon_skills')
local callbacks,active,labels={},1,{}
local visible=true
local job=3
local profiles={
    crimsonduelist={5,1}, commander={1,1}, berserker={1,2}, spartan={1,3},
    bishop={3,1}, zealot={3,2},
    astromancer={4,1}, channeler={4,2}, necromancer={4,3},
}
vana={
    events={on=function(key,fn) callbacks[key]=fn end},
    game={self=function() return 1 end,entity_by_id=function() return {name='Chime'} end},
    soulspire={
        enabled=function() return true end,
        identity=function() return {known=true,job=job,branch=active} end,
        lookup_action=function(k,id) assert(k==3) return labels[id] end,
        decide_visibility=function(k) assert(k==3) return visible and 'show' or 'hide' end,
    },
}
dofile(core..'core/weapon_names.lua').register()
local function check(key,msg,want)
    local e={mode=121,message_modified=msg}
    callbacks[key](e)
    assert(e.message_modified==(want or msg),msg..' => '..e.message_modified)
end
local n=0
for line in io.lines(core..'data/soul_actions.tsv') do
    local soul,id,name=line:match('^(%w+)\tweaponskill\t(%d+)\t([^\t]+)')
    if profiles[soul] then
        job,active=unpack(profiles[soul])
        id=tonumber(id)
        local native=assert(resources[id]).en
        labels={[id]={name=name}}
        local command='/ws "'..name..'" <t> <wait 1>'
        check('text_out',command,'/ws "'..native..'" <t> <wait 1>')
        check('text_out','/weaponskill "'..name:lower()..'" <stnpc>','/weaponskill "'..native..'" <stnpc>')
        check('text_in','Chime uses \030\001'..native..'.','Chime uses \030\001'..name..'.')
        check('text_in','You ready '..native..'.','You ready '..name..'.')
        check('text_in','Ally uses '..native..'.')
        visible=false
        check('text_out',command)
        visible=true
        job,active=5,2
        check('text_out',command)
        job,active=3,3
        check('text_out',command)
        n=n+1
    end
end
assert(n==160, n)
print('PASS Thornveil, WAR, BLM and WHM macros, targets, waits and local combat lines for 160 techniques')

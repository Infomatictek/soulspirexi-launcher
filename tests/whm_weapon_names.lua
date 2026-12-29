-- Pass the matching VanaCore source or extracted runtime root as argument 1.
local core=arg[2] or 'channels/testing/payload/addons/vanacore/soulspire_core/'
package.path=assert(arg[1])..'/addons/vanacore/libs/?.lua;'..package.path
local resources=require('windower.res.weapon_skills')
local callbacks,active,labels={},1,{}
local visible=true
local job=3
local registry=dofile((arg[3] or core)..'core/soul_registry_generated.lua')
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
    if soul and soul~='blackbelt' and tonumber(id)<=216 then
        local profile=assert(registry.resolve(soul), soul)
        job,active=profile.jobId,profile.branchId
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
        job,active=7,arg[3] and 0 or 2
        check('text_out',command)
        job,active=2,3
        check('text_out',command)
        n=n+1
    end
end
assert(n==(arg[3] and 230 or 222), n)
if arg[3] then
    local layout=dofile(core..'soulhud/soulhud_layout.lua')
    local ready=layout.build('defender',{zeal=5,debt_rem=8,retrib_rem=12})
    assert(ready.pips.right=='Debt Repaid 8s' and ready.pips.glow and ready.bar.max==12)
    assert(not layout.build('aegistemplar',{debt_rem=0}).pips.right)
end
print('PASS macros, targets, waits and local combat lines for '..n..' techniques')

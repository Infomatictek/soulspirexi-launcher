-- Pass the matching VanaCore source or extracted runtime root as argument 1.
local core=arg[2] or 'channels/testing/payload/addons/vanacore/soulspire_core/'
package.path=assert(arg[1])..'/addons/vanacore/libs/?.lua;'..package.path
do
    local launcher=assert((arg[3] or core):match('^(.*)channels/testing/payload/'))
    package.path=core..'?.lua;'..launcher..'addons/vanacore/soulspire_core/?.lua;'..package.path
    local service=dofile(core..'core/data_service.lua')
    local skills=service.resolve_eligible_weapon_skills('RNG','rng_tank')
    assert(skills[5] and skills[25] and skills[26] and not skills[2])
    local layout=dofile(core..'soulhud/soulhud_layout.lua')
    for i=1,4 do
        assert(layout.build('huntsman',{pet_id=i,sweep='0'}).pips.right=='FOCUS')
        assert(layout.build('huntsman',{pet_id=i,sweep='1'}).pips.right=='SWEEP')
    end
    assert(layout.build('huntsman',{pet_id=0,sweep=1}).pips.right=='CALL BEAST')
    assert(layout.build('huntsman',{pet_id=9,sweep=1}).pips.right=='CALL BEAST')
    local tips=dofile(core..'soulhud/soulhud_tips.lua')
    local lines=tips.element('huntsman','pips',{kv={pet_id=0}})
    assert(lines[2].text:find("Hunter's Whistle",1,true) and lines[4].text:find('Last Trail',1,true))
    for _,id in ipairs({0,9}) do
        local context={kv={pet_id=id}}
        local info=tips.element('huntsman','pips',context)
        assert(info[5].text:find('Call Wild',1,true))
        info=tips.element('huntsman','bar',context)
        assert(info[4].text:match('No companion out%.$') and info[5].text:find('Summon',1,true))
    end
    assert(layout.build('huntsman',{pet_id=1,quarry=8,read=3}).pips.label=='QUARRY 3/4')
    assert(layout.build('huntsman',{pet_id=3,quarry=8,read=4}).pips.label=='AXE WS READY')
    local defense=layout.build('huntsman',{pet_id=0,quarry=8,ward=1,instinct=1}).pips
    assert(defense.label=='GUARD READY' and defense.right=='INSTINCT')
    local levels={[568]=10,[569]=40,[764]=10,[765]=30,[777]=10,[784]=20,[785]=20,[790]=50,[799]=10}
    for id,names in pairs({[3]={'Polar Roar','Brain Freeze','Glacial Tomb'},[4]={'Searing Serration','Tyrannical Blow','Pyroclastic Surge'}}) do
        local live=tips.element('huntsman','pips',{kv={pet_id=id}})[4].text
        for _,name in ipairs(names) do assert(live:find(name,1,true),name) end
    end
    local visible=0
    for row in io.lines(core..'data/visibility.tsv') do
        local id,level=row:match('^rng_tank\tability\t(%d+)\t(%d+)\tunlock\r?$')
        if levels[tonumber(id)] then
            assert(levels[tonumber(id)]==tonumber(level))
            levels[tonumber(id)]=nil
            visible=visible+1
        end
    end
    assert(visible==9)
    local count=0
    for row in io.lines(core..'data/soul_actions.tsv') do
        if row:match('^rng_tank\tability\t568\t') then
            assert(row:find("Hunter's Whistle",1,true))
            count=count+1
        end
    end
    assert(count==1)
end
local resources=require('windower.res.weapon_skills')
local callbacks,active,labels={},1,{}
local unlocks,level={},75
for line in io.lines(core..'data/visibility.tsv') do
    local soul,id,min=line:match('^([%w_]+)\tweaponskill\t(%d+)\t(%d+)\tunlock\r?$')
    if soul then
        unlocks[soul]=unlocks[soul] or {}
        assert(not unlocks[soul][tonumber(id)],line)
        unlocks[soul][tonumber(id)]=tonumber(min)
    end
end
local rules
local job=3
local ownerJob,ownerBranch
local registry=dofile((arg[3] or core)..'core/soul_registry_generated.lua')
vana={
    events={on=function(key,fn) callbacks[key]=fn end},
    game={self=function() return 1 end,entity_by_id=function() return {name='Chime'} end},
    soulspire={
        enabled=function() return true end,
        identity=function() return {known=true,job=job,branch=active} end,
        lookup_action=function(k,id) assert(k==3) return ownerJob==job and ownerBranch==active and labels[id] or nil end,
        decide_visibility=function(k,id)
            assert(k==3)
            if not rules[id] then return 'unmanaged' end
            return level>=rules[id] and 'show' or 'hide'
        end,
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
    local soul,id,name=line:match('^([%w_]+)\tweaponskill\t(%d+)\t([^\t]+)')
    if soul and soul~='mnk_dps' and tonumber(id)<=216 then
        local profile=assert(registry.resolve(soul), soul)
        job,active=profile.jobId,profile.branchId
        ownerJob,ownerBranch=job,active
        id=tonumber(id)
        rules=unlocks[soul] or {}
        level=rules[id] or 75
        local native=assert(resources[id]).en
        labels={[id]={name=name}}
        local command='/ws "'..name..'" <t> <wait 1>'
        check('text_out',command,'/ws "'..native..'" <t> <wait 1>')
        check('text_out','/weaponskill "'..name:lower()..'" <stnpc>','/weaponskill "'..native..'" <stnpc>')
        check('text_in','Chime uses \030\001'..native..'.','Chime uses \030\001'..name..'.')
        check('text_in','You ready '..native..'.','You ready '..name..'.')
        check('text_in','Ally uses '..native..'.')
        level=level-1
        check('text_out',command)
        check('text_in','You ready '..native..'.')
        level=75
        active=active==1 and 2 or 1
        check('text_out',command)
        if soul=='dreadnought' then
            job,active=8,1
            check('text_out',command)
            job,active=8,3
            check('text_out',command)
        end
        job,active=7,0
        check('text_out',command)
        job,active=2,3
        check('text_out',command)
        job,active=19,2
        ownerJob,ownerBranch=job,active
        check('text_out',command)
        n=n+1
    end
end
assert(n==614, n)
do
    local spells=require('windower.res.spells')
    local function checkSpells(key, expected)
        local profile=assert(registry.resolve(key))
        rules,labels,job,active={},{},profile.jobId,profile.branchId
        for line in io.lines(core..'data/visibility.tsv') do
            local id,min=line:match('^'..key..'\tspell\t(%d+)\t(%d+)\tunlock\r?$')
            if id then rules[tonumber(id)]=tonumber(min) end
        end
        vana.soulspire.lookup_action=function(k,id) assert(k==1) return active==profile.branchId and labels[id] or nil end
        vana.soulspire.search_actions=function()
            local out={}
            for id in pairs(labels) do table.insert(out,{kind=1,id=id}) end
            return out
        end
        vana.soulspire.companions_enabled=function() return false end
        vana.soulspire.decide_visibility=function(k,id)
            assert(k==1)
            if active~=profile.branchId or not rules[id] then return 'unmanaged' end
            return level>=rules[id] and 'show' or 'hide'
        end
        dofile((arg[3] or core)..'core/spell_names.lua').register()
        local count=0
        for line in io.lines(core..'data/soul_actions.tsv') do
            local id,name=line:match('^'..key..'\tspell\t(%d+)\t([^\t]+)')
            if id then
                id=tonumber(id)
                labels[id]={name=name}
                local native=assert(spells[id]).en
                local cmd='/ma "'..name..'" <t>'
                level=assert(rules[id])
                check('text_out',cmd,'/ma "'..native..'" <t>')
                check('text_in','Chime casts '..native..'.','Chime casts '..name..'.')
                level=level-1
                check('text_out',cmd)
                check('text_in','Chime casts '..native..'.')
                level=75
                for _,branch in ipairs({1,3}) do
                    active=branch
                    check('text_out',cmd)
                    check('text_in','Chime casts '..native..'.')
                end
                active=profile.branchId
                count=count+1
            end
        end
        assert(count==expected,count)
    end
    checkSpells('drk_tank',12)
    checkSpells('pld_tank',3)
    local layout=dofile(core..'soulhud/soulhud_layout.lua')
    local veil=layout.build('dreadnought',{veil_hp=110,veil_max=210,veil_rem=6,spikes_hp=400,spite_rem=4})
    assert(veil.pips.glow and veil.bar.max==210 and veil.bar.cur==110 and veil.bar.label=='Ashen Veil 6s' and veil.pips.right=='SPITE 4s')
    local drk=layout.build('dreadnought',{tithe=3,spite_rem=9,spikes_hp=400})
    assert(drk.pips.right=='SPITE 9s' and drk.pips.glow and drk.bar.cur==400)
    assert(layout.build('dreadnought',{reap_rem=4,spite_rem=0}).pips.right=='REAP 4s')
    local fresh=layout.build('dreadnought',{spikes_hp=130,spikes_max=130})
    assert(fresh.bar.cur==fresh.bar.max and fresh.bar.max==130)
    assert(layout.build('defender',{vow_rem=12}).pips.right=='Shelter 12s')
    local ready=layout.build('defender',{zeal=5,debt_rem=8,retrib_rem=12,retrib_dur=12})
    assert(ready.pips.right=='Debt Repaid 8s' and ready.pips.glow and ready.bar.max==12)
    for _,duration in ipairs({6,8,12,15}) do
        local bar=layout.build('defender',{retrib_rem=duration-2,retrib_dur=duration}).bar
        assert(bar.cur==duration-2 and bar.max==duration,'ward timer must drain from its initial duration')
    end
    assert(not layout.build('aegistemplar',{debt_rem=0}).pips.right)
end
print('PASS macros, targets, waits and local combat lines for '..n..' techniques')

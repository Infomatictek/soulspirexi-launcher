-- Run in LuaJIT from the launcher root. No game process, disk writes or network.
local core='channels/testing/payload/addons/vanacore/soulspire_core'
package.path=core..'/?.lua;'..package.path
local time,index,queued,playing,mode=0,1,nil,nil,0
local frames,draws,audio,off,clock,available,expected=0,0,0,0,0,true
local me={x=0,y=0,z=0,id=10,index=1,race=1,heading=.35,hpp=100}
local ally={x=1,y=2,z=0,id=12,index=2,race=4,hpp=100}
local target=2
local actor={me,ally}
local list={members={{active=true,id=10,target_index=1},{active=true,id=12,target_index=2}}}
local clips=require('whm.clips')
local calls={}
local dl=setmetatable({},{__index=function(_,fn)
    assert(fn=='AddLine' or fn=='AddCircleFilled' or fn=='AddQuadFilled',fn)
    return function(_,a)
        assert(type(a)=='table' and math.abs(a[1])+math.abs(a[2])<10000)
        draws=draws+1
    end
end})
local function exists(p)
    local f=io.open(p:gsub('\\','/'),'rb')
    if f then f:close() return true end
    return false
end
vana={
    game={self=function()return me.id,19,nil,nil,nil,nil,mode end,entity=function(i)return actor[i] end,
        party=function()return list end,player=function()return {buffs={418}} end,
        target=function()return {active=true,index=target,id=actor[target].id} end},
    paths={addon=core,addons='native'},time={clock=function()return time end},
    fs={exists=exists},system={play_sound=function(p)assert(exists(p)) audio=audio+1 return true end},
    world={to_screen=function(x,y,z)return 100*x+45*y,50*y+100*z end},
    imgui={GetBackgroundDrawList=function()return dl end},
}
local control={
    ready=function()return true end,active=function()return queued~=nil end,
    clips=function()
        if not queued then return {} end
        local r={}
        for _,c in ipairs(clips) do r[#r+1]={c.stem,c.name,c.frames} end
        return r
    end,
    pick=function(entry)assert(entry[2]==expected) queued=true return true end,
    play=function(stem,loop,speed)
        assert(stem==clips[index].stem and not loop and speed==1)
        playing=stem clock=time return true
    end,
    loaded=function()return available end,
    now=function()
        if playing and time-clock<clips[index].seconds then return {stem=playing,frame=(time-clock)*30} end
    end,
    off=function()queued=nil playing=nil off=off+1 end,
}
local original=loadfile
loadfile=function(p)assert(p=='native\\vanacore\\freecam\\anim.lua')return function()return control end end
assert(original(core..'/soulspire_core.lua'))
local whm=require('core.whm_test')
local function advance(n)
    for j=1,n do time=time+1/60 whm.present() frames=frames+1 end
end
whm.command('list')
local choices = whm.menuChoices()
assert(#choices == 21 and choices[1].name == 'Stop preview')
assert(choices[18].name == 'Chime (Misery)' and choices[21].name == 'High Mass (Solace)')
for race,file in ipairs({32105,32106,32107,32108,32111,32111,32112,32113}) do
    me.race=race expected=file
    for i,c in ipairs(clips) do
        index=i
        local last=draws
        assert(choices[i+1].name == c.name)
        choices[i==1 and 18 or i+1].play()
        advance(2)
        assert(playing==c.stem)
        advance(math.ceil(c.tail*60)+3)
        assert(not playing and not queued and draws>last)
    end
end
assert(off==128 and audio==128)
mode=1 whm.command('high mass') assert(not queued)
mode=0 index=10 whm.command('high mass') advance(4)
me.x=1 advance(3) assert(not playing)
whm.command('10') choices[1].play() advance(2) assert(not queued)
available=false whm.command('10') advance(130) assert(not queued and audio==129)
assert(off==131)
print('All 128 race / skill selections and movement, busy, cancel and timeout passed',frames,draws)

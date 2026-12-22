local path='channels/testing/payload/addons/vanacore/soulspire_core/'
package.path=path..'?.lua;'..package.path
local now,me,zone,status,race,branch,main,sub=0,0x0100271A,234,1,2,3,1,2
local x,loaded,owned,stem,turn,open=0,true,false,nil,0,false
local y,z,heading,pace=0,0,0,1
local played,wavs={},{}
local lower,stops=nil,0
local observe=(...)~=false
local queue,keyframe,paused,seeks={},0,false,0
-- Match the loader's separate view of the complete queue. now() keeps
-- reporting the old stem when another upper motion is already playing.
local function mine() return me,123 end
local function tracks(part) assert(part==123) return queue end
local clips=require('spartan.clips')
local bank={
    ready=function() return true end, active=function() return owned end,
    pick=function(row) assert(row[2]==32141) owned=true return true end,
    loaded=function() return loaded end, off=function() owned=false stem=nil lower=nil end,
    stop=function() stem=nil stops=stops+1 end,
    speed=function(value) assert(stem and value>=.68 and value<=1.32) pace=value end,
    now=function() if stem then return {stem=stem,frame=keyframe} end end,
    frame=function(f) assert(f>=0 and f<(stem==clips.watch.stem and 78 or 20))
        keyframe,paused,seeks=f,true,seeks+1
    end,
    pause=function(on) assert(paused and on==false) paused=false end,
    clips=function()
        local _,part=mine()
        tracks(part)
        local t={}
        if owned then for _,c in pairs(clips) do t[#t+1]={c.stem,'',c.frames-1} end end
        return t
    end,
    play=function(k,loop,speed)
        local gait=k:match('^zs[s-v]$')~=nil
        if not gait and k~=clips.watch.stem then lower=k end
        keyframe=0
        assert(owned and loaded and loop==(gait or k==clips.watch.stem))
        assert((gait and speed>=.68 and speed<=1.32) or speed==1)
        pace=speed
        stem=k
        played[#played+1]=k
        return true
    end
}
if not observe then
    local list=bank.clips
    bank.clips=function()return list() end
end
local old=loadfile
loadfile=function(file)
    assert(file=='addons\\vanacore\\freecam\\anim.lua')
    return function() return bank end
end
vana={
 time={clock=function()return now end}, paths={addons='addons',addon='core'},
 system={play_sound=function(file)wavs[#wavs+1]=file return true end},
 camera={state=function()return {on=open}end},
 soulspire={identity=function()return {character_id=me,known=true,job=1,branch=branch}end},
 gamedata={items={[1]={skill=8},[2]={shield_size=1},[3]={skill=3},[4]={shield_size=2}}},
 game={
  self=function()return me,zone,1,75,0,0,status end,
  zoning=function()return false end,
  equipment=function()return {[0]={container=0,index=1},[1]={container=0,index=2}}end,
  container=function()return {[1]={id=main},[2]={id=sub}}end,
  party=function()return {members={{active=true,target_index=34}}}end,
  entity=function(n)assert(n==34)return {x=x,y=y,z=z,heading=heading,race=race,id=me,hpp=100,status=status}end
 }}
local m=require('core.spartan')
local function advance(dt) now=now+dt; m.present(); assert(not paused) end
local function result(actor,target,cat,arg,res)
    local b={}
    for i=1,36 do b[i]=0 end
    local function put(pos,len,n)
        for i=pos,pos+len-1 do
            local byte=1+math.floor(i/8)
            b[byte]=b[byte]+(n%2)*2^(i%8)
            n=math.floor(n/2)
        end
    end
    put(40,32,actor);put(72,6,1);put(82,4,cat);put(86,16,arg);put(150,32,target);put(182,4,1);put(186,3,res or 0)
    return {id=0x028,data=string.char(unpack(b)),size=36}
end
local function want(label) assert(stem==clips[label].stem,tostring(label)..' got '..tostring(stem)) end
local mob=0x01300002
branch=1;advance(1);assert(not owned)
branch=3;race=7;advance(1);assert(not owned)
race=2;main=3;advance(1);assert(not owned)
main=1;sub=4;advance(1);assert(not owned)
sub=2;status=0;advance(1);assert(not owned)
-- A real Javelin Throw can open combat without having drawn first.
for _,r in ipairs({result(me,mob,6,35),result(me,mob,6,1015),result(me,mob,3,503),
                  result(mob,me,6,503),result(me,me,6,503)}) do
    m.receive(r);advance(.01);assert(not owned)
end
local cast=result(me,mob,6,503)
cast.injected=true;m.receive(cast);cast.injected=false;advance(.03);assert(not owned)
branch=1;m.receive(cast);advance(.02);assert(not owned)
branch=3;m.receive(cast);advance(.62);assert(not owned)
m.receive(cast);advance(.02);advance(.02);want('throw')
advance(1.8);assert(not owned)
m.receive(cast);advance(.02);advance(.02);want('throw')
status=1;x=x+.15;advance(.25);want('throw')
x=x+.15;advance(.9);want('run');advance(.02);want('run')
advance(.12);want('watch')
m.receive(result(me,mob,6,35));advance(.02);assert(not stem)
advance(1.35);want('watch')
m.receive(cast);advance(.02);want('throw')
advance(1.8);want('watch')
status=0;x=x+.10;advance(.02);assert(not owned)
status=1;advance(1);advance(.02);want('ready');advance(1.4);want('watch')
local e=result(me,mob,3,119)
e.injected=true;m.receive(e);e.injected=false;e.blocked=true;m.receive(e)
e.blocked=false;e.size=33;m.receive(e);m.receive(result(mob,5,1,0));advance(.01);want('watch')
for _,name in ipairs({'jab','high','cut','jab','bash'}) do
    m.receive(result(me,mob,1,0));advance(.02);want(name)
    m.receive(result(mob,me,1,0,4));advance(.05);want(name)
    advance(1.7);want('watch')
end
for i,name in ipairs({'evade','block','evade','block','wound'}) do
    m.receive(result(mob,me,1,0,i%5));advance(.02);want(name);advance(1.8);want('watch')
end
assert(#wavs==0)
for i=112,119 do
    m.receive(result(me,mob,3,i));advance(.01);want(i)
    assert(wavs[i-111]=='core\\spartan\\'..stem..'.wav')
    m.receive(result(mob,me,1,0,4));advance(.1);want(i)
    advance(4);want('watch')
end
m.receive(result(me,mob,8,0));advance(.05);assert(not stem)
advance(3.1);want('watch')
z=1;advance(.1);want('watch')
for _,hz in ipairs({30,60,120}) do
    local count=#played
    local before=stops
    lower='run'
    for i=1,hz do
        x=x+3.5/hz;advance(1/hz)
        want('run')
    end
    assert(stops==before and lower=='run')
    assert(#played==count+(observe and 1 or 2) and math.abs(pace-1)<.06)
    if observe then
        -- A one-frame change in the .88 recording at 20.40s. Retain the
        -- original stride phase, even when the fading track is last.
        local c,p=#played,seeks
        keyframe=13.375
        queue={{at=3,stem='run',layer=0},{at=4,stem='run',layer=2}}
        advance(1/hz);assert(#played==c)
        table.insert(queue,{at=5,stem='btl',layer=1})
        table.insert(queue,{at=6,stem=stem,layer=1})
        advance(1/hz);want('run')
        assert(#played==c+1 and seeks==p+1 and keyframe==13.375)
        x=x+3.5/hz;advance(1/hz);assert(#played==c+1)
        queue[3].stem='run'
        x=x+3.5/hz;advance(1/hz);assert(#played==c+2)
        queue={};advance(1/hz);assert(#played==c+2)
        assert(stops==before and lower=='run')
    end
    stem=nil;advance(1/hz);want('run')
    stem='run';x=x+3.5/hz;advance(1/hz);want('run')
    local pivot=#played
    heading=math.pi;y=y+.001;x=x-3.5/hz;advance(1/hz);want('run')
    assert(#played==pivot+1,'Turn did not reclaim a fading upper layer')
    heading=-math.pi;x=x-3.5/hz;advance(1/hz);want('run')
    assert(#played==pivot+(observe and 1 or 2),'Angle wrap restarted carry')
    heading=0
    advance(.04);want('run')
    advance(.09);want('watch')
    if observe then
        local c=#played
        keyframe=65
        queue={{at=7,stem='btl',layer=1}}
        advance(1/hz);want('watch');assert(#played==c+1 and keyframe==65)
        advance(1/hz);assert(#played==c+1)
        queue={}
        assert(stops==before)
    end
end
x=x+.2;advance(.05);want('run');advance(.01);want('run')
for i=1,8 do x=x+.08;advance(.05);want('run') end
assert(pace<.8)
local count=#played
local before=stops
x=x+.1;y=y+.11;advance(.05);want('run')
assert(#played==count)
y=y+.1;advance(.05);want('left')
y=y-.1;advance(.05);want('right')
x=x-.1;advance(.05);want('back')
heading=math.pi/2;y=y-.2;advance(.05);want('run')
assert(stops==before)
stem=nil;y=y-.2;advance(.16);want('run')
-- No strike replay from a stale result, but accept a fresh stop-to-attack.
m.receive(result(me,mob,1,0));y=y-.2;advance(.42);want('run')
advance(.1);want('watch')
y=y-.2;advance(.05);want('run');advance(.01);want('run')
m.receive(result(me,mob,3,112));advance(.02);want(112)
-- Return from a full-body action even while the character is moving.
lower='run';y=y-.2;advance(.05);want('run');assert(lower=='run')
y=y-.2;advance(.02);want('run')
advance(.11);want('watch')
y=y-.2;advance(.05);want('run');advance(.01);want('run')
m.receive(result(me,mob,8,0));y=y-.2;advance(.02);assert(not stem)
y=y-.2;advance(3.1);want('run')
status=0;y=y-.2;advance(.02);assert(not owned)
status=1;advance(.1);advance(.1);want('ready')
heading=0
status=0;advance(.01);want('rest');advance(1.4);assert(not owned)
status=1;advance(.1);advance(.1);assert(owned)
branch=1;advance(.1);assert(not owned)
branch=3;advance(.1);advance(.1);assert(owned)
sub=0;advance(.3);assert(not owned)
sub=2;advance(.3);advance(.1);assert(owned)
open=true;advance(.1);assert(not owned)
open=false;advance(.1);advance(.1);assert(owned)
status=2;advance(.1);assert(not owned)
status=1;advance(.1);advance(.1);zone=235;advance(.1);assert(not owned)
advance(.1);advance(.1);assert(owned);loaded=false;advance(.1);assert(not owned)
m.reset();loadfile=old
print('Spartan Hume F live combat dispatch passed')

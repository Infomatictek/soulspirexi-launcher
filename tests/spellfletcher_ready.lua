local now,me,job,status,zone,item,camera=0,0x1067829,11,1,17,17152,false
local pc={id=me,hpp=100,race=2}
local soul={known=true,character_id=me,job=job,branch=3,effective_level=10}
local active,loaded,track,plays,yields=false,false,false,0,0
local len=73
local bank={
 ready=function()return true end,
 active=function()return active end,
 clips=function()return active and {{'zfr','',len}} or {} end,
 pick=function(a)assert(a[2]==32142) active=true return true end,
 loaded=function()return loaded end,
 now=function()return track and {stem='zfr'} or nil end,
 play=function(k,loop,speed)assert(k=='zfr' and loop and speed==1) plays=plays+1 track=true return true end,
 loop=function(loop)assert(loop==false) yields=yields+1 track=false end,
 stop=function()error('never cancel a native request') end,
 off=function()active=false track=false end
}
loadfile=function(p) assert(p:find('freecam',1,true)) return function()return bank end end
vana={paths={addons='addons'},time={clock=function()return now end},
 soulspire={identity=function()return soul end},camera={state=function()return {on=camera} end},
 game={
 self=function()return me,zone,job,0,0,0,status end,
 zoning=function()return false end,party=function()return {members={{active=true,target_index=2}}}end,
 entity=function(i)assert(i==2)return pc end,equipment=function()return {[0]={container=0,index=3}}end,
 container=function()return {[3]={id=item}}end}}
local a=assert(loadstring(...))()
local function frame(t) now=t a.present() end
local function le(n,k)if k==0 then return '' end return string.char(n%256)..le(math.floor(n/256),k-1) end
local function packet(cat,arg,id,blocked,inj)
 local d=le(0,5)..le(id or me,4)..le(1+(cat or 0)*1024+(arg or 0)*16384,6)..le(0,20)
 a.receive({id=40,data=d,size=#d,blocked=blocked,injected=inj})
end
status=0 frame(0) assert(not active)
status=1 pc.race=1 frame(.01) assert(not active)
pc.race=2 soul.effective_level=9 frame(.02) assert(not active)
soul.effective_level=10 item=17168 frame(.04) assert(not active)
item=17152 frame(.3) assert(active and not track)
packet(12) loaded=true frame(.4) assert(not track)
packet(2) frame(1.19) assert(not track)
frame(1.21) assert(track and plays==1)
packet(12,nil,999) packet(12,nil,nil,true) packet(12,nil,nil,false,true)
frame(2) assert(plays==1 and yields==0)
packet(12) frame(2.1) frame(3.1) assert(not track and yields==1)
packet(12,0x676C7073) frame(3.29) assert(not track)
frame(3.31) assert(track and plays==2)
packet(12) frame(3.4) packet(2) frame(4.19) assert(not track)
frame(4.21) assert(track and plays==3)
packet(3) frame(6.2) assert(not track)
frame(6.22) assert(track and plays==4)
packet(8) frame(7) packet(4) frame(8.24) assert(not track)
frame(8.26) assert(track and plays==5)
track=false frame(9) assert(track and plays==6)
packet(12) frame(10) frame(20.9) assert(not track)
frame(21.1) assert(track and plays==7)
item=1 frame(22) assert(not track and not active)
item=17152 frame(23) frame(23.2) assert(track)
status=0 frame(23.3) assert(not track and not active)
status=1 frame(24) frame(24.1) assert(track)
camera=true frame(24.2) assert(not active)
camera=false len=1 frame(25) frame(25.1) assert(not active)
a.reset() len=73 frame(26) frame(26.1) assert(track)
job=1 frame(27) assert(not active)

local now,me,job,status,zone,item,camera=0,0x1067829,11,1,17,17152,false
local pc={id=me,hpp=100,race=2}
local soul={known=true,character_id=me,job=job,branch=3,effective_level=10}
local active,loaded,track,plays,yields=false,false,false,0,0
local len,seen,seek,paused=73,{},nil,false
local function mine() return 1,2 end
local function tracks() return seen end
local bank={
 ready=function()return true end,
 active=function()return active end,
 clips=function()
    if not active then return tracks(mine()) end
    return {{'zfr','',len},{'zfd','',53},{'zfh','',42},{'zfs','',36}}
 end,
 pick=function(a)assert(a[2]==32142) active=true return true end,
 loaded=function()return loaded end,
 now=function()return track and {stem=track} or nil end,
 play=function(k,loop,speed)
    assert(loop==(k=='zfr' or k=='zfh') and speed==1)
    plays=plays+1 track=k seek=nil return true
 end,
 frame=function(f) seek=f paused=true end,
 pause=function(b) assert(not b) paused=b end,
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
packet(12) loaded=true frame(.4) assert(track=='zfd' and math.abs(seek-3)<.001 and not paused)
packet(12,nil,999) packet(2,nil,nil,true) packet(2,nil,nil,false,true)
a.receive({id=40,data='bad',size=3})
frame(1) assert(track=='zfd' and plays==1)
-- Native draw lands before our old clip fades. Do not restart the draw.
seen={{layer=1,at=4,stem='yu0'}} frame(1.1)
assert(track=='zfd' and plays==2 and math.abs(seek-24)<.001 and not paused)
frame(1.2) assert(plays==2)
frame(2.1) assert(track=='zfh')
frame(3.9) assert(track=='zfh' and plays==3)
packet(2) frame(3.91) assert(track=='zfs' and not seek)
track=false frame(4.4) assert(track=='zfs' and math.abs(seek-15)<.001 and not paused)
frame(5.1) assert(track=='zfr' and plays==6 and yields==0)
-- A second, faster shot may finish before the hold.
packet(12) frame(5.15) assert(track=='zfd')
frame(6.3) packet(2) frame(6.31) assert(track=='zfs')
frame(7.5) assert(track=='zfr')
packet(12) frame(7.55) packet(12,0x676C7073) frame(7.56) assert(track=='zfr')
packet(3) frame(7.6) frame(9.55) assert(not track and yields==1)
frame(9.58) assert(track=='zfr')
packet(8) frame(10) packet(4) frame(11.24) assert(not track)
frame(11.26) assert(track=='zfr')
track=false frame(12) assert(track=='zfr')
packet(12) frame(12.2) frame(23.9) assert(track=='zfh')
frame(24.1) assert(track=='zfr')
packet(12) frame(24.2) item=1 frame(25) assert(not track and not active)
item=17152 frame(26) frame(26.2) assert(track=='zfr')
status=0 frame(26.3) assert(not track and not active)
status=1 frame(27) frame(27.1) assert(track=='zfr')
camera=true frame(27.2) assert(not active)
camera=false len=1 frame(28) frame(28.1) assert(not active)
a.reset() len=73 frame(29) frame(29.1) assert(track=='zfr')
job=1 frame(30) assert(not active)

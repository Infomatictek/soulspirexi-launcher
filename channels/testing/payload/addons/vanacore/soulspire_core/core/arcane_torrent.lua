-- Soulspire Core • Arcane Torrent. SSAT is a cosmetic server snapshot.
-- No commands, packet injection, targeting or combat rules in this module.
local M = {}
local sin,cos,sqrt,abs,min,max = math.sin,math.cos,math.sqrt,math.abs,math.min,math.max
local tau = 2*math.pi
local casts, last = {}, {}
local count, nextSweep, nextSettings, gain = 0, 0, 0, 1
local ttl, capacity = 3, 64
local poseLib
local function unpose(c)
    local a = c.controller
    c.controller, c.posed, c.intro = nil, false, false
    if a then pcall(a.off) end
end
local function retire(id)
    local c = casts[id]
    if not c then return end
    casts[id] = nil
    count = count-1
    unpose(c)
end
function M.reset()
    for id in pairs(casts) do retire(id) end
    last, nextSweep, nextSettings = {}, 0, 0
end

local function integer(data,i)
    local a,b,c,d = data:byte(i,i+3)
    return a+256*b+65536*c+16777216*d
end
-- ImGui colors are packed BGR. Keep the v1 violet for a rolling upgrade.
-- Each caster has its own palette, including palms, impact and the paid pulse.
local palettes = {
    [0]={0xff0490,0xff0ba0,0xf638e9,0xff45fa,0xf626eb,0xff79ff,0xffedff},
    [1]={0x082aff,0x1043ff,0x1c74ff,0x28bdff,0x165bff,0x75dfff,0xe1f8ff}, -- Destruction
    [2]={0x56c409,0x59db10,0x80f331,0xa3ff63,0x77ef24,0xb5ff8a,0xeaffef}, -- Restoration
    [3]={0xef2078,0xff2c92,0xff5db7,0xff6ae3,0xfc41a0,0xff98e1,0xffecfc}, -- Replenishment
    [4]={0xff560b,0xff7310,0xffb031,0xffe35e,0xff9b28,0xffed8e,0xfffce9}, -- Preservation
}
-- Header, "SSAT", version, phase, paid ticks, caster, resolved mob, serial, v2 Current.

-- Keep a short history after stops to reject delayed or duplicate snapshots.
function M.receive(data,size,now)
    if type(data)~='string' or (size and size~=#data) or data:sub(5,8)~='SSAT' then return end
    local version,state,lo,hi = data:byte(9,12)
    if not ((version==1 and #data==24) or (version==2 and #data==28)) then return end
    local current = version==2 and integer(data,25) or 0
    if version==2 and (current>4 or (state==0)~=(current==0)) then return end
    local ticks,id,target,seq = lo+256*hi,integer(data,13),integer(data,17),integer(data,21)
    if state>3 or (state==3 and version~=2) or id==0 or id==target or (state==0)~=(target==0) then return end
    if now>=nextSweep then
        for key,record in pairs(last) do
            if now-record.at>=30 then last[key]=nil end
        end
        nextSweep=now+3
    end
    local prev=last[id]
    if prev and now-prev.at<30 then
        local step=(seq-prev.seq)%4294967296
        if step==0 or step>=2147483648 then return end
    end
    last[id]={seq=seq,at=now}
    local cast
    if state==3 then
        cast=math.floor(ticks/4)
        ticks=ticks%4
    end
    local c=casts[id]
    if c and (target~=c.target or now-c.seen>=ttl or (state==3)~=(c.state==3) or (state==3 and cast~=c.cast)) then retire(id); c=nil end
    if state==0 then retire(id); return end
    if not c then
        if count>=capacity then return end
        c={id=id,target=target,ticks=ticks,phase=math.floor((((id%65536)*2654435761+
            math.floor(id/65536)*31153*65536)%4294967296)/65536)/65536,
            source={},dest={},samples={},started=now,checkAt=now,opening=ticks==0}
        count=count+1
        casts[id]=c
    end
    if state==3 then
        c.cast=cast
        c.poseUntil=c.poseUntil or now+1
        c.opening=false
        if ticks>0 then c.poseUntil=now end
    end
    c.colors=palettes[current]
    if state==2 then
        unpose(c)
        c.beat,c.opening=nil,false
    elseif c.state==2 then
        c.started,c.checkAt,c.attempts,c.opening=now,now,0,false
    end
    local advance=(ticks-c.ticks)%65536
    if (state==1 or state==3) and advance>0 and advance<32768 then c.beat=now end
    c.state,c.seen,c.ticks,c.waitForUpdate=state,now,ticks,false
end

local function finite(n)
    return type(n)=='number' and n==n and abs(n)<1e6
end
local function resolve(cache,id,now)
    local e
    if cache.slot then
        e=vana.game.entity(cache.slot)
        if not e or e.id~=id then cache.slot=nil; e=nil end
    end
    if not e and now>=(cache.retry or 0) then
        cache.retry=now+.25
        e=vana.game.entity_by_id(id)
        if e and e.id==id and e.index and e.index>0 then cache.slot=e.index else return end
    end
    if not e or not e.hpp or e.hpp<=0 or e.status==2 or e.status==3 or e.status_server==2 or e.status_server==3
        or not finite(e.x) or not finite(e.y) or not finite(e.z) then return end
    if e.render_flags and bit.band(e.render_flags,0x4200)~=0x200 then return end
    return e
end

-- Entity race is a model ID (including sex). The controller plays the
-- caster's own clips. Coordinates are forward, height, right for each
-- palm in the sustained pose, never the viewer's or the opening pose.
-- Mean palm centres from the held motion on each model. Both Tarutaru
-- models share a skeleton. Elvaan M's ms2 puts a hand behind his head.
local tarutaru={'ms2', .276,.508,.081, .280,.477,-.049}
local hands={
    [1]={'ms2', .633,1.320,.073, .581,1.175,.025},   -- Hume M
    [2]={'ms2', .539,1.353,.069, .534,1.346,-.148},  -- Hume F
    [3]={'ma0', .522,1.615,-.036, .524,1.453,.033},  -- Elvaan M
    [4]={'ms2', .459,1.293,.121, .579,1.654,-.115},  -- Elvaan F
    [5]=tarutaru, [6]=tarutaru,
    [7]={'ms2', .256,1.315,.060, .253,1.329,-.099},  -- Mithra
    [8]={'ms2', 1.254,1.789,-.007, 1.052,1.820,-.066}, -- Galka
}

-- Begin the hold while the intro still owns its tracks, even when the
-- next background frame is 125ms away. Clip rates are keys per 1/30s.
local function handoff(motion,now,deadline)
    if now>=deadline then return true end
    local rate,speed=motion.rate,motion.speed
    local margin=1.6
    if finite(rate) and finite(speed) then margin=max(margin,30*rate*speed*.18) end
    return motion.frame>=motion.frames-1-margin
end

-- Never drive a replacement actor or a costume. After moving, wait for
-- the same caster to settle before resuming the hold without a new reach.
local function settle(c,me,now)
    if c.controller then unpose(c) end
    c.originX,c.originY,c.originZ=me.x,me.y,me.z
    c.opening,c.attempts,c.checkAt=false,0,now+.5
end

local function advancePose(c,me,now)
    if c.slot and (me.race~=c.race or me.index~=c.slot) then return unpose(c) end
    if not hands[me.race] or not finite(me.heading) then return unpose(c) end
    if c.originX and (me.x-c.originX)^2+(me.y-c.originY)^2+(me.z-c.originZ)^2>.01 then
        return settle(c,me,now)
    end
    if now<c.checkAt or c.waitForUpdate then return end
    if not c.controller then
        if poseLib==nil then
            local ok,value=pcall(require,'soulspire_pose')
            poseLib=ok and value or false
        end
        if not poseLib or (c.attempts or 0)>=5 then return end
        -- A model can be partially loaded, or a prior hold may still
        -- be fading. Limit retries and never stop another actor's track.
        c.attempts,c.checkAt=(c.attempts or 0)+1,now+.2
        c.race,c.slot,c.hold=me.race,me.index,hands[me.race][1]
        c.originX,c.originY,c.originZ=me.x,me.y,me.z
        local a=poseLib.new(c.id,c.slot,c.race)
        if not a or not a.ready() or a.active() then return end
        local clips={}
        for _,row in ipairs(a.clips()) do clips[row[1]]=row[3] end
        if not clips[c.hold] then return end
        c.controller=a
        c.intro=c.opening and not c.reached and not c.drawn and now-c.started<.25 and c.hold=='ms2'
            and clips.ms1 and clips.ms1>=10
        c.stem=c.intro and 'ms1' or c.hold
        local speed=c.intro and (clips.ms1<=15 and 1.05 or 2.05) or 1
        if not a.play(c.stem,not c.intro,speed) then return unpose(c) end
        -- The beam clock restarts at handoff. Retry only the hold if it fails.
        if c.intro then c.reached=true end
        c.posed,c.checkAt,c.changeAt=true,now+.05,now+.84
        return
    end
    local a=c.controller
    if not a.loaded() then return unpose(c) end
    local motion=a.now()
    if not motion or motion.stem~=c.stem then
        -- A normal attack can interrupt the loop. Require another server
        -- update before attempting to take a new track after that action.
        c.waitForUpdate=true
        return settle(c,me,now)
    end
    if c.intro and handoff(motion,now,c.changeAt) then
        c.stem,c.intro,c.checkAt,c.started=c.hold,false,now+.18,now
        if not a.play(c.stem,true,1) then unpose(c) end
    else
        c.checkAt=now+(c.intro and .025 or .12)
    end
end
local function smooth(x)
    x = min(1,max(0,x))
    return x*x*(3-2*x)
end

-- Keep the source fixed to the palms in character space, even if the
-- target moves. The bright contact sits just in front of their midpoint.
local function hand(a,p,i)
    local c,s=cos(a.heading),sin(a.heading)
    return a.x+c*p[i]-s*p[i+2],a.y-s*p[i]-c*p[i+2],a.z-p[i+1]
end
local function endpoints(c,a,b)
    local x,y=b.x-a.x,b.y-a.y
    local len=sqrt(x*x+y*y)
    if len<=0.45 or len*len+(a.z-b.z)^2>400 or abs(a.z-b.z)>18 then return end
    -- Unit direction keeps reach, contact offset and hitbox in yalms.
    x,y=x/len,y/len
    local ax,ay,az
    if c.posed then
        local p=hands[c.race]
        local rx,ry,rz=hand(a,p,2)
        local lx,ly,lz=hand(a,p,5)
        ax,ay,az=(rx+lx)/2,(ry+ly)/2,(rz+lz)/2
    else
        local ht=(a.race==5 or a.race==6) and .46 or a.race==8 and 1.08 or .79
        ax,ay,az=a.x+.12*x,a.y+.12*y,a.z-ht
    end
    -- The hitbox is a radius, so bias the strike toward the body, below
    -- the nameplate. Preserve some near-side contact on very large mobs.
    local r=min(3.5,max(.30,b.hitbox_size or 1))
    local edge=min(r*.14,len*.12)
    -- A Galka's reach can extend past the centre of a close target.
    -- Move contact inside its hitbox rather than drawing backwards.
    if c.posed then
        local reach=(ax-a.x)*x+(ay-a.y)*y
        edge=min(edge,len-reach-.15)
        if edge < -r then return end
    end
    local h=min(2.20,max(.28,.63*r))
    return ax,ay,az,b.x-x*edge,b.y-y*edge,b.z-h
end
local function tint(c,a)
    return c+16777216*math.floor(255*min(1,max(0,a))+0.5)
end
local function knot(colors,dl,pt,r,g)
    dl:AddCircleFilled(pt,r*2.1,tint(colors[1],0.12*g),16)
    dl:AddCircleFilled(pt,r*1.28,tint(colors[2],0.26*g),16)
    dl:AddCircleFilled(pt,r*0.76,tint(colors[6],0.75*g),16)
    dl:AddCircleFilled(pt,r*0.36,tint(colors[7],0.96*g),12)
end
-- Two channels of light meet at the same core.
local function palms(c,dl,a,point,k,gain,t)
    if not c.posed then return end
    local p=hands[c.race]
    for i=2,5,3 do
        local px,py=vana.world.to_screen(hand(a,p,i))
        if px and py then
            local pt={px,py}
            local r=max(1.65,min(14,k*.071))
            dl:AddLine(pt,point,tint(c.colors[3],.25*gain),r*1.75)
            dl:AddLine(pt,point,tint(c.colors[6],.82*gain),max(.85,r*.35))
            knot(c.colors,dl,pt,r,gain*(.68+.11*sin(t*5+i)))
        end
    end
end

-- A short contact ripple on arrival, then one at the head of each
-- server-confirmed pulse. Nothing is left behind on the ground.
local function impact(colors,dl,point,k,elapsed,gain,t,beat,opening)
    local age=opening and elapsed-.19 or 99
    if beat>=1/2.2 and beat<1 then age=beat-1/2.2 end
    if age<0 or age>=.38 then return end
    local u=age/.38
    local strength=(1-u)^2*gain
    local rad=max(4,min(37,k*.27))
    local size=rad*(.28+.87*(1-(1-u)^3))
    dl:AddCircle(point,size,tint(colors[6],.69*strength),24,max(.85,rad*.075))
    dl:AddCircleFilled(point,rad*.53,tint(colors[7],.49*strength),18)
    for i=0,5 do
        local phi=i*tau/6+t*.42
        local dist=size*(1.10+.18*cos(i*4.7))
        local dx,dy=cos(phi)*dist,sin(phi)*dist
        local pt={point[1]+dx,point[2]+dy-rad*.32*u}
        dl:AddLine({pt[1]-.26*dx,pt[2]-.26*dy},pt,tint(colors[6],.75*strength),max(1,rad*.065))
        dl:AddCircleFilled(pt,max(.78,rad*.069),tint(colors[7],.95*strength),7)
    end
end

-- Project a travelling wave and a double helix. Check zone collision along
-- the beam since a projected ImGui effect has no per-pixel depth buffer.
local function ribbon(c,a,b,elapsed,beat,detail,alpha)
    local ax,ay,az,bx,by,bz=endpoints(c,a,b)
    if not ax then return end
    local sw,sh=vana.ui.screen()
    local project=vana.world.to_screen
    local x,y=project(ax,ay,az)
    local x2,y2=project(bx,by,bz)
    if not x or not x2 or min(x,y,x2,y2)<0 or max(x,x2)>sw or max(y,y2)>sh then return end
    local vx,vy=x2-x,y2-y
    local length=sqrt(vx*vx+vy*vy)
    if length<sh*0.025 then return end
    for i=0,4 do
        local k=i/4
        if not vana.world.visible(ax+(bx-ax)*k,ay+(by-ay)*k,az+(bz-az)*k) then return end
    end
    local function scale(wx,wy,wz,px,py)
        local sx,sy=project(wx,wy,wz+0.5)
        if not sx then return sh*0.07 end
        return max(0.5,2*sqrt((sx-px)^2+(sy-py)^2))
    end
    local ka,kb=scale(ax,ay,az,x,y),scale(bx,by,bz,x2,y2)
    local nx,ny=vy/length,-vx/length
    local gain=smooth(elapsed/0.06)*alpha
    local reach=smooth(elapsed/0.19)
    local t=elapsed+2*c.phase
    local dl=vana.imgui.GetBackgroundDrawList()
    local n=math.floor(min(detail,max(16,length*reach/13)))
    local prev,first,last
    -- Each sample has paired edges for the halo, core and two secondary strands.
    local function span(row,x0,y0,index,dy,w)
        local lo,hi=dy-w,dy+w
        local a,b=row[index],row[index+1]
        a[1],a[2]=x0+nx*lo,y0+ny*lo
        b[1],b[2]=x0+nx*hi,y0+ny*hi
    end
    local samples=c.samples
    for i=0,n do
        local u=i*reach/n
        local along=u*ka/((1-u)*kb+u*ka)
        local px,py=x+vx*along,y+vy*along
        local k=min(sh*0.30,ka+(kb-ka)*along)
        local envelope=4*u*(1-u)
        local amp=envelope*min(1,length*0.43/k)
        local phi=tau*(1.85*u-0.70*t)
        local bend=k*amp*(0.184*sin(phi+0.51*sin(7*u-1.88495559*t))+0.056*sin(21*u-8.1681409*t+c.phase))
        local helix=k*amp*(0.137*sin(phi*1.5+1.3)+0.054*cos(34*u-11.30973355*t))
        local knots=max(0,cos(18.8495559*u-7.53982237*t))^2
        local surge=beat<0.60 and 2^(-42*(beat*2.2-u)^2)*(1-smooth((beat-0.43)/0.17)) or 0
        local w=max(1.24,k*(0.042+amp*(0.017+knots*0.067)+0.049*surge))
        local row=samples[i+1]
        if not row then
            row={pt={}}
            for j=1,14 do row[j]={} end
            samples[i+1]=row
        end
        row.g,row.k=gain*(0.77+0.13*knots+0.45*surge),k
        row.pt[1],row.pt[2]=px+nx*bend,py+ny*bend
        span(row,px,py,1,bend,4.0*w)
        span(row,px,py,3,bend,2.15*w)
        span(row,px,py,5,bend+helix,0.61*w)
        span(row,px,py,7,bend-helix,0.47*w)
        span(row,px,py,9,bend,1.06*w)
        span(row,px,py,11,bend,max(0.7,0.43*w))
        span(row,px,py,13,bend,max(0.48,0.18*w))
    end
    local function layer(index,color,alpha)
        prev=samples[1]
        for i=2,n+1 do
            local row=samples[i]
            dl:AddQuadFilled(prev[index+1],row[index+1],row[index],prev[index],tint(color,alpha*row.g))
            prev=row
        end
    end
    layer(1,c.colors[1],0.095)
    layer(3,c.colors[2],0.23)
    layer(5,c.colors[3],0.72)
    layer(7,c.colors[4],0.61)
    layer(9,c.colors[5],0.62)
    layer(11,c.colors[6],0.91)
    layer(13,c.colors[7],0.90)
    for i=0,14,(detail<24 and 3 or 1) do
        local u=((i+0.5+t*7.5)%15)/15
        if u<=reach then
            local row=samples[1+math.floor(n*u/max(reach,0.0001))]
            local d=row.k*4*u*(1-u)*0.22*sin(26*u-t*tau)
            local point={row.pt[1]+nx*d,row.pt[2]+ny*d}
            dl:AddCircleFilled(point,max(0.85,row.k*0.016),tint(c.colors[6],0.85*gain),8)
        end
    end
    first,last=samples[1],samples[n+1]
    palms(c,dl,a,first.pt,first.k,gain,t)
    knot(c.colors,dl,first.pt,max(2,first.k*0.095),gain*(0.91+0.12*sin(t*tau)))
    knot(c.colors,dl,last.pt,max(2,last.k*0.105),gain*reach)
    impact(c.colors,dl,last.pt,last.k,elapsed,gain,t,beat,c.opening)
    return true
end

local function settings(now)
    if now<nextSettings then return end
    nextSettings=now+.5
    -- The ribbon is an ImGui draw, independent of scene post-processing.
    local g=vana.graphics and vana.graphics.info and vana.graphics.info()
    gain=0
    if not g or not g.active or (g.running~='d3d11' and g.running~='d3d12') then return end
    local cfg=vana.config
    local opacity=cfg and cfg.get and cfg.get('graphics','soulspire.torrent','1')
    gain=max(0,min(1,tonumber(opacity) or 1))
end

local function render(c,now,viewer,cameraBusy)
    if gain<=0 then
        unpose(c)
        c.attempts=0
        return
    end
    local a,b=resolve(c.source,c.id,now),resolve(c.dest,c.target,now)
    if not a or not b or not a.is_pc or not b.is_monster then
        if c.controller then unpose(c) end
        return
    end
    if (c.poseUntil and now>=c.poseUntil) or cameraBusy or (a.status~=0 and a.status~=1) or (a.costume_id or 0)~=0 then
        settle(c,a,now)
    elseif not pcall(advancePose,c,a,now) then
        unpose(c)
    end
    if c.intro or now<=c.started then return end
    local detail=(viewer==c.id or count<=4) and 54 or count<=12 and 22 or 12
    if ribbon(c,a,b,now-c.started,c.beat and now-c.beat or 99,detail,gain) then c.drawn=true end
end

function M.present(now)
    if count==0 then return end
    local viewer,zone=vana.game.self()
    if not viewer or viewer==0 or not zone then return M.reset() end
    settings(now)
    local busy=vana.camera and vana.camera.state and (vana.camera.state() or {}).on
    for id,c in pairs(casts) do
        if now-c.seen>=ttl or now<c.seen then
            retire(id)
        elseif (c.state==1 or c.state==3) and not pcall(render,c,now,viewer,busy) then
            retire(id)
        end
    end
end

return M

-- Testing only. Audition on the local character while idle. No gameplay actions.
local M = {}
local game = vana.game
local clips = require('whm.clips')
local slots = {32105,32106,32107,32108,32111,32112,32113}
local controller, active, draining
local function say(msg) print('[WHM Test] '..msg) end
local function freecam()
    return vana.camera and vana.camera.state and (vana.camera.state() or {}).on
end
local function living(e)
    return e and e.x and e.y and e.z and e.id and e.id>0 and (e.hpp or 0)>0
        and e.status~=2 and e.status~=3 and e.status_server~=2 and e.status_server~=3
end
local function actor()
    local id,zone,_,_,_,_,status=game.self()
    if not id or id==0 or not zone or status~=0 or freecam() then return end
    local party=game.party()
    local pc=party and party.members and party.members[1]
    local e=pc and pc.active and pc.target_index and game.entity(pc.target_index)
    if living(e) and e.id==id and e.race and e.race>=1 and e.race<=8 then return e,zone,party.members end
end
local function recipient(me,party)
    local target=game.target()
    local e=target and target.active and target.index and game.entity(target.index)
    if living(e) and (not target.id or target.id==e.id) then
        if e.is_monster then e=e.target_index and game.entity(e.target_index) end
        if living(e) then
            for i=1,6 do
                local m=party[i]
                if m and m.active and m.id==e.id and m.target_index==e.index then return e end
            end
        end
    end
    return me
end
local function release(s)
    if not s.owned then return end
    s.owned=false
    if pcall(controller.off) then draining=90 end
end
function M.reset()
    if active then release(active) end
    active=nil
end
local function select_clip(n,mode)
    if active or draining then return say('Wait for the previous motion to finish.') end
    local me,zone,party=actor()
    if not me then return say('Stand still, disengage and close Freecam first.') end
    local c=clips[n]
    local rig=me.race>=6 and me.race-1 or me.race
    local poses=require('whm.pose'..rig)[n]
    local sound=vana.paths.addon..'\\whm\\'..c.stem..'.wav'
    if not (poses and #poses==c.frames and vana.fs.exists(sound)) then return say('Close the game and sync Testing.') end
    if not controller then
        local chunk=loadfile(vana.paths.addons..'\\vanacore\\freecam\\anim.lua')
        if not chunk then return say('Freecam animation controller unavailable.') end
        controller=chunk()
    end
    if not controller.ready() or controller.active() then return say('Motion controller unavailable or busy.') end
    for _,existing in ipairs(controller.clips()) do
        if existing[1]==c.stem then return say('Conflicting motion. Change zones before trying again.') end
    end
    local target=recipient(me,party)
    local misery=mode=='misery'
    if mode=='' then
        for _,buff in ipairs((game.player() or {}).buffs or {}) do
            if buff==418 then misery=true end
        end
    end
    active={clip=c,n=n,pose=poses,wav=sound,zone=zone,id=me.id,race=me.race,
        x=me.x,y=me.y,z=me.z,recipient=target.index,expected=target.id,
        mirror=misery and me.id~=target.id,owned=true,requested=vana.time.clock()}
    if not controller.pick({c.name,slots[rig],0,0}) then M.reset() say('Motion bank unavailable.') end
end
-- Keep the preview picker and legacy aliases on the same guarded local path.
function M.menuChoices()
    local choices = {{ name = 'Stop preview', play = M.reset }}
    local function add(n, mode, suffix)
        choices[#choices+1] = { name = clips[n].name .. suffix, play = function() select_clip(n, mode) end }
    end
    for n in ipairs(clips) do add(n, '', '') end
    for _, n in ipairs({1, 10}) do
        add(n, 'misery', ' (Misery)')
        add(n, 'solace', ' (Solace)')
    end
    return choices
end

function M.command(args)
    args=args:lower():match('^%s*(.-)%s*$')
    if args=='stop' then return M.reset() end
    if args=='' or args=='list' then
        say('Open Soulspire > Utilities > Motion previews while idle. Choose Stop preview to end a motion.')
        for start=1,16,4 do
            local names={}
            for j=start,start+3 do names[#names+1]=j..' '..clips[j].name end
            say(table.concat(names,'   |   '))
        end
        return say('Chime uses your party target or yourself. Choose Chime (Misery) for both wards.')
    end
    local mode=args:match('%s+(misery)$') or args:match('%s+(solace)$') or ''
    if mode~='' then args=args:sub(1,-#mode-2) end
    for n,c in ipairs(clips) do
        if args==tostring(n) or args==c.name:lower() then return select_clip(n,mode) end
    end
    say('Choose a motion in Utilities > Motion previews.')
end

local sin,cos,abs,min,max = math.sin,math.cos,math.abs,math.min,math.max
local height = {1.534,1.418,1.895,1.723,.574,.574,1.212,2.000}
local ice,edge,gold,white = 0xffce70,0xfff7c7,0x4ec0ff,0xffffff
local function clamp(x) return max(0,min(1,x)) end
local function pulse(t,a,b,up,down)
    return clamp((t-a)/up)*clamp((b-t)/down)
end
local function tint(color,w)
    return color+16777216*math.floor(255*clamp(w)+.5)
end
local function project(x,y,z)
    local px,py=vana.world.to_screen(x,y,z)
    if px and py then return {px,py} end
end
local function locate(actor,up,h)
    local x,y,z = actor.x,actor.y,actor.z-up
    if vana.world.visible and vana.world.visible(x,y,z)==false then return end
    local p,foot=project(x,y,z),project(x,y,actor.z)
    if not p or not foot then return end
    local unit=math.sqrt((foot[1]-p[1])^2+(foot[2]-p[2])^2)/up
    if unit<5 or unit>1600 then return end
    return p,min(3.6,unit*max(2.5,2.48*h/1.5)/450),unit
end

-- ImGui uses alpha blending. Stack soft colour falloffs and a white core
-- to approximate the Studio canvas's additive radial gradients.
local function bloom(dl,p,r,color,w)
    if w<=0 or r<1 then return end
    for j=12,1,-1 do
        local u=j/12
        dl:AddCircleFilled(p,r*u,tint(j<=3 and white or color,w*(.045+.31*(1-u)^2)),24)
    end
    dl:AddCircleFilled(p,r*.14,tint(white,.43*w),16)
    dl:AddCircleFilled(p,r*.075,tint(white,.68*w),12)
end
local function ring(dl,p,r,ratio,angle,color,w,k)
    if w<=0 then return end
    local c,s=cos(angle),sin(angle)
    local a={p[1]+r*c,p[2]+r*s}
    local glow,core=tint(color,w*.20),tint(color,w)
    for i=1,36 do
        local theta=i*math.pi/18
        local x,y=r*cos(theta),r*ratio*sin(theta)
        local b={p[1]+c*x-s*y,p[2]+s*x+c*y}
        dl:AddLine(a,b,glow,max(1,4*k))
        dl:AddLine(a,b,core,max(1,1.55*k))
        a=b
    end
end

local function barrier(dl,actor,time,mirror)
    local w=pulse(time,.90,1.40,.13,.14)
    if w<=0 then return end
    local h=height[actor.race] or 1.5
    local p,k=locate(actor,h*(mirror and .59 or .53),h)
    if not p then return end
    local r=74*k*clamp(h/1.45+.17)*(mirror and .81 or 1)
    ring(dl,p,r*1.02,.23,0,ice,w*.65,k)
    ring(dl,{p[1],p[2]+.68*r},r*1.05,.22,0,ice,w*.69,k)
    for i=0,5 do
        local a=i*math.pi/3+time*1.9
        local x,y=p[1]+r*cos(a),p[2]+r*.22*sin(a)
        local dx,dy=r*.37*(.7+.3*abs(sin(a))),r*.85
        local q={{x,y-dy},{x+dx,y-.65*dy},{x+.83*dx,y+.65*dy},
                 {x,y+dy},{x-.83*dx,y+.65*dy},{x-dx,y-.65*dy}}
        dl:AddQuadFilled(q[1],q[2],q[3],q[4],tint(ice,.19*w))
        dl:AddQuadFilled(q[4],q[5],q[6],q[1],tint(ice,.25*w))
        for j=1,6 do
            local b=q[j%6+1]
            dl:AddLine(q[j],b,tint(ice,.14*w),max(1,k*3.6))
            dl:AddLine(q[j],b,tint(edge,.88*w),max(1,k*1.5))
        end
        dl:AddLine({x,y-.58*dy},{x,y+.58*dy},tint(edge,.78*w),max(1,k))
        bloom(dl,{x,y},18*k,ice,.88*w)
    end
end

-- The emote controller leaves the main hand sheathed. Draw an original
-- faceted club on the projected grip-to-tip axis, leaving room for the fist.
local function club(dl,grip,endpoint,size,w,frame)
    if w<=0 then return end
    -- The cap extends 6.5% past the shaft's nominal unit length.
    local dx,dy=(endpoint[1]-grip[1])/1.065,(endpoint[2]-grip[2])/1.065
    local length=math.sqrt(dx*dx+dy*dy)
    if length<.5 then dx,dy,length=0,-.5,.5 end
    local nx,ny=-dy/length,dx/length
    local function at(u,v)
        return {grip[1]+u*dx+v*size*nx,grip[2]+u*dy+v*size*ny}
    end
    local function band(a,b,ra,rb,color)
        dl:AddQuadFilled(at(a,-ra),at(b,-rb),at(b,rb),at(a,ra),tint(color,w))
    end
    local function stripe(a,b,v,color,width)
        dl:AddLine(at(a,v),at(b,v),tint(color,w),max(.8,size*width))
    end
    local dark,bronze,gilt,silver=0x282132,0x39587d,0x7cc5ef,0xdedaca
    if length>size*.29 then
        -- Grip and capped pommel below the knuckles.
        band(-.32,-.14,.047,.039,dark)
        band(-.33,-.27,.066,.066,bronze)
        band(-.31,-.285,.067,.067,gilt)
        -- Seat the upright shaft against the glove. Keep the cap, palm
        -- and pommel fixed while the hand turns into the strike.
        local overlap=.07*clamp((14-frame)/3)
        band(.14-overlap,.78,.046,.041,dark)
        band(.15-overlap,.36,.034,.035,0x344766)
        stripe(.16-overlap*.75,.71,-.016,silver,.014)
        for _,u in ipairs({.22,.34,.66,.72}) do
            band(u,u+.035,.054,.054,bronze)
            stripe(u+.01,u+.016,0,gilt,.033)
        end
        band(.36,.395,.055,.055,gilt)
        band(.69,.78,.043,.095,silver)
    end
    -- Shorten the shaft in perspective while preserving the end cap.
    local head=max(length,size*.45)
    local function cap(u,v)
        return {endpoint[1]+(u-.065)*head*ny+v*size*nx,endpoint[2]-(u-.065)*head*nx+v*size*ny}
    end
    local function facet(a,b,ra,rb,lo,hi,color)
        dl:AddQuadFilled(cap(a,ra*lo),cap(b,rb*lo),cap(b,rb*hi),cap(a,ra*hi),tint(color,w))
    end
    facet(-.25,-.14,.073,.142,-1,1,dark)
    facet(-.14,.01,.142,.127,-1,1,dark)
    facet(.01,.065,.127,.069,-1,1,bronze)
    for i,col in ipairs({0x867064,0xfff7ed,0xc2aea0,0x705f52}) do
        local lo,hi=-.94+(i-1)*.47,-.47+(i-1)*.47
        facet(-.231,-.137,.067,.131,lo,hi,col)
        facet(-.137,.005,.131,.116,lo,hi,col)
    end
    facet(-.245,-.21,.075,.091,-1,1,gilt)
    facet(-.051,-.009,.132,.13,-1,1,bronze)
    facet(-.047,-.024,.133,.131,-1,.46,gilt)
    facet(.013,.041,.119,.09,-1,.55,gilt)
    dl:AddCircleFilled(cap(-.113,0),max(1,size*.046),tint(0x785633,w),10)
    dl:AddCircleFilled(cap(-.12,-.005),max(.7,size*.03),tint(edge,w),10)
end

-- A projected circle in the moving forearm plane. The highlight travels
-- along the edge and the impact wave spreads across the same surface.
local function surface(dl,p,u,v,r,color,w,k,sweep)
    if w<=0 then return end
    local a={p[1]+r*u[1],p[2]+r*u[2]}
    for j=1,36 do
        local theta=j*math.pi/18
        local x,y=r*cos(theta),r*sin(theta)
        local b={p[1]+x*u[1]+y*v[1],p[2]+x*u[2]+y*v[2]}
        local power=w
        if sweep then power=w*(.28+.72*max(0,cos(theta-sweep))^3) end
        dl:AddLine(a,b,tint(gold,.26*power),max(1,4*k))
        dl:AddLine(a,b,tint(color,power),max(1,1.35*k))
        a=b
    end
end

local function contactLight(dl,p,u,v,k,t)
    local hit=pulse(t,.521,.714,.026,.146)
    if hit>0 then
        bloom(dl,p,35*k,0xd0ffff,hit)
        bloom(dl,p,16*k,white,hit)
    end
    local age=(t-.55)/.225
    if age<0 or age>=1 then return end
    local spark=(1-age)^2
    -- Short flecks fan out from the struck face and fall as they cool.
    for j=0,6 do
        local angle=j*2.4-.78
        local reach=(18+j%3*6)*k
        local function point(s)
            return {p[1]+cos(angle)*reach*s,p[2]+sin(angle)*reach*s+11*k*s*s}
        end
        local a=point(max(0,age*1.65-.18))
        local b=point(age*1.65+.09)
        dl:AddLine(a,b,tint(gold,.48*spark),max(1,3*k))
        dl:AddLine(a,b,tint(0xb5efff,spark),max(1,1.2*k))
    end
    if u then
        surface(dl,p,u,v,.12+1.14*math.sqrt(age),0x9ae4ff,.92*spark,k)
    end
end

local function draw(s,me,frame,t)
    local dl=vana.imgui.GetBackgroundDrawList()
    local h=height[s.race]
    local p,k,unit=locate(me,h*.67,h)
    if not dl or not p or not me.heading then return end
    local c,n=s.clip,s.n
    local f=min(c.frames-1,max(0,frame))
    local i=min(c.frames-2,math.floor(f))
    local row,a,b={},s.pose[i+1],s.pose[i+2]
    for j=1,#a do row[j]=.0001*(a[j]+(b[j]-a[j])*(f-i)) end
    local co,si=cos(me.heading),sin(me.heading)
    local function point(forward,down,left)
        return project(me.x+co*forward+si*left,me.y-si*forward+co*left,me.z+down)
    end
    local function anchor(j) return point(row[j],row[j+1],row[j+2]) end
    local grip,tip=anchor(1),anchor(4)
    local w=pulse(t,.09,c.seconds,.08,.11)
    local target=point(2.85,-1,0)
    local color=(n==5 or n==14) and ice or gold
    local charge=pulse(t,.04,c.cast+.06,.14,.12)
    local hit=pulse(t,c.hit-.02,c.tail,.055,max(.1,c.tail-c.hit-.04))
    local function ray(from,to,alpha,width,col)
        if alpha<=0 or not from or not to then return end
        dl:AddLine(from,to,tint(col,.25*alpha),max(1,width*k*2.7))
        dl:AddLine(from,to,tint(white,.94*alpha),max(1,width*k))
    end
    if grip and tip and w>0 then
        if c.club then
            local size=unit*math.sqrt((row[4]-row[1])^2+(row[5]-row[2])^2+(row[6]-row[3])^2)
            club(dl,grip,tip,min(180,size/1.065),w,f)
        else
            dl:AddLine(grip,tip,tint(0x231b24,w),max(1,9*k))
            dl:AddLine(grip,tip,tint(0x477ab3,w),max(1,5*k))
            ray(grip,tip,w,1.15,ice)
            ring(dl,tip,12*k,.84,t*3,gold,w,k)
            bloom(dl,tip,17*k,edge,w)
        end
        bloom(dl,tip,29*k,color,charge)
    end
    if n==1 then
        local contact,rim,u,v=anchor(7),anchor(10),anchor(13),anchor(16)
        if contact and rim and u and v and w>0 then
            u={u[1]-rim[1],u[2]-rim[2]}
            v={v[1]-rim[1],v[2]-rim[2]}
            surface(dl,rim,u,v,1,edge,w,k,10*(t-.55)-.88)
            contactLight(dl,contact,u,v,k,t)
        end
    elseif c.club then
        local shield=anchor(7)
        if shield and w>0 then
            ring(dl,shield,34*k,.72,.1,color,w,k)
            bloom(dl,shield,24*k,color,charge*.52)
            if n==2 or n==10 then contactLight(dl,shield,nil,nil,k,t-c.hit+.55) end
            if n==7 then
                for j=0,3 do ring(dl,shield,(25+j*6)*k,.68,t+j*.25,ice,charge,k) end
            end
        end
        if n==9 or n==10 then
            local r=(n==10 and 69 or 44)*k
            local center={p[1],p[2]-.65*r}
            for j=0,7 do
                local angle=t+j*math.pi/4
                ring(dl,{center[1]+cos(angle)*r*.5,center[2]+sin(angle)*r*.5},r*.46,.44,angle,gold,w*.8,k)
            end
            ring(dl,center,r,1,t,ice,w,k)
            ring(dl,{p[1],p[2]+80*k},1.45*r,.22,0,gold,w,k)
        end
        if n==8 then
            for j=0,14 do
                local a1=(j*.618+2*t)%1
                bloom(dl,{p[1]+42*k*sin(j*17)*(1-a1),p[2]+(19-75*a1)*k},k*(18-14*a1),edge,w*.65)
            end
        end
        if n==6 or n==9 or n==10 then ray(shield,target,pulse(t,c.cast,c.hit+.26,.05,.14),3,color) end
    elseif target and tip then
        local count=(n==13 or n==14) and 3 or 1
        for j=1,count do
            local u=clamp((t-c.cast-(j-1)*.09)/max(.08,c.hit-c.cast))
            local q={tip[1]+u*(target[1]-tip[1]),tip[2]+u*(target[2]-tip[2])+sin(u*math.pi)*(j-2)*k*(count==1 and 0 or 31)}
            if u>0 and u<1 then
                ray(tip,q,1-u*.47,n==4 and 8 or 3,color)
                bloom(dl,q,21*k,color,1)
            end
        end
        if n==3 or n==15 then
            for j=1,5 do ring(dl,tip,(16+j*6)*k,.52,t*2+j*.63,gold,charge*clamp(t*9-j),k) end
        elseif n==12 then ray(target,tip,hit*.47,1.8,ice)
        elseif n==16 then ring(dl,tip,(42-27*charge)*k,1,0,gold,charge,k) end
    end
    if target and n~=1 and hit>0 then
        local power=n==4 and 1.65 or 1
        bloom(dl,target,50*k*power,color,hit)
        ring(dl,target,(17+56*(1-hit))*power*k,.61,.16,color,hit,k)
        if n==4 or n==16 then ray(target,{target[1],target[2]-280*k},hit,17*power,gold) end
    end
    if n==1 or n==5 or n==7 or n==8 or n==9 or n==10 then
        local recipient=game.entity(s.recipient)
        local when=n==1 and t or .9+.5*(t-c.hit)/max(.1,c.tail-c.hit)
        if living(recipient) and recipient.id==s.expected then barrier(dl,recipient,when,false) end
        if s.mirror and (n==1 or n==10) then barrier(dl,me,when,true) end
    end
end
function M.present()
    if draining then
        if draining<=0 or not controller.active() then draining=nil
        else draining=draining-1 controller.loaded() end
    end
    local s=active
    if not s then return end
    local me,zone=actor()
    local now=vana.time.clock()
    if not me or me.id~=s.id or me.race~=s.race or zone~=s.zone
        or (me.x-s.x)^2+(me.y-s.y)^2+(me.z-s.z)^2>=.01 then return M.reset() end
    local c=s.clip
    if not s.started then
        if now-s.requested>2 then M.reset() return say('Motion missing. Close the game and sync Testing.') end
        if not controller.loaded() then return end
        for _,clip in ipairs(controller.clips()) do
            if clip[1]==c.stem and (clip[3]==c.frames or clip[3]==c.frames-1) then
                if not controller.play(c.stem,false,1) then return M.reset() end
                s.started=now
                say(c.name..'  /  local preview')
                if not vana.system.play_sound(s.wav) then say('Audio unavailable.') end
                return
            end
        end
        return
    end
    local t=now-s.started
    if t<0 or t>=c.tail then return M.reset() end
    local frame=t*30
    if s.owned then
        local track=controller.loaded() and controller.now()
        if track and track.stem==c.stem and not track.loop then
            frame=track.frame or frame
            s.seen=true
        elseif s.seen and t>=c.seconds-.16 then release(s)
        elseif s.seen or t>.25 then M.reset() return say('Motion interrupted.') end
    end
    draw(s,me,frame,t)
end
return M

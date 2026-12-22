-- Hume female, Spartan. Consume combat results after the game chooses the action.
-- Only the local render pose is affected. Never replace a shared polearm resource.
local M = {}
local clips = require('spartan.clips')
local game = vana.game
local bank, state, pending, draining
local readUpper
local retry, quiet, nextCheck = 0, 0, 0
local lastMain, lastSub, qualified
local attacks = {'jab','high','cut','jab','bash'}
-- Javelin Throw is JA 503 on the wire. The menu uses 1015 (+512).
local JAVELIN=503
-- Distance per arm cycle. The carry clips only have an upper layer.
-- The game's own movement controls the legs, root, waist and foot timing.
local strides={run=2.31,back=1.29,left=.824,right=.824}
local defense = {[0]='wound',[1]='evade',[2]='block',[3]='evade',[4]='block'}

local function bits(data, pos, width)
    local base = math.floor(pos/8)
    local v = 0
    for i=math.ceil((pos+width)/8),base+1,-1 do v = 256*v + data:byte(i) end
    return math.floor(v / 2^(pos%8)) % 2^width
end

local function item(slot)
    if not slot or not slot.index or slot.index < 1 then return end
    local bag = game.container(slot.container)
    return bag and bag[slot.index] and bag[slot.index].id
end

local function equipment(now)
    -- Container reads materialize entire bags. Avoid doing that every frame.
    if now >= nextCheck then
        local equip = game.equipment()
        local main, sub = item(equip and equip[0]), item(equip and equip[1])
        local items = vana.gamedata and vana.gamedata.items
        local weapon, shield = items and main and items[main], items and sub and items[sub]
        if main ~= lastMain or sub ~= lastSub then
            lastMain,lastSub = main,sub
            if state then M.reset() end
        end
        qualified = weapon and shield and (weapon.skill == 8 or weapon.skill_name == 'Polearm')
                    and shield.shield_size == 1
        nextCheck = now + .2
    end
    return qualified
end

local function context(now)
    local id,zone,job,_,_,_,status = game.self()
    if not id or id==0 or not zone or job~=1 or (status~=1 and not (status==0 and (state or pending)))
        or game.zoning() or (vana.camera and vana.camera.state and (vana.camera.state() or {}).on) then return end
    local soul = vana.soulspire.identity()
    if not soul or not soul.known or soul.character_id~=id or soul.job~=1 or soul.branch~=3 then return end
    local party = game.party()
    local pc = party and party.members and party.members[1]
    local e = pc and pc.active and pc.target_index and game.entity(pc.target_index)
    if not e or e.id~=id or (e.hpp or 0)<=0 or e.race~=2 or not e.x or not e.y or not e.z
        or e.status==2 or e.status==3 or not equipment(now) then return end
    return e,zone,status
end

function M.reset()
    if state and bank then
        draining = pcall(bank.off) and 90 or nil
    end
    state,pending,qualified = nil,nil,nil
    nextCheck,quiet = 0,0
end

-- 0x028 result header, then the first target/result. Stay out of any
-- unrelated action, including casts, ranged attacks and job abilities.
function M.receive(e)
    if e.injected or e.blocked or e.id~=0x028 then return end
    local d=e.data
    if type(d)~='string' or #d<35 or e.size~=#d or bits(d,72,6)==0 or bits(d,182,4)==0 then return end
    local source,target = bits(d,40,32),bits(d,150,32)
    local kind,ws = bits(d,82,4),bits(d,86,16)
    local cast=kind==6 and bits(d,86,32)==JAVELIN and source~=target and target~=0
    if not state and not cast and not pending then return end
    local now=vana.time.clock()
    -- A pull can precede engagement. Only queue an actual local result and
    -- defer all race, soul, equipment and renderer checks to present().
    if cast then
        local id,zone=game.self()
        if source~=0 and source==id and (not state or state.id==id) then
            pending={key='throw',priority=3,deadline=now+.6,id=id,zone=zone}
        end
        return
    end
    if not state then
        if pending and source==pending.id then pending=nil end
        return
    end
    local key,priority
    if source==state.id then
        if kind==3 and clips[ws] then
            key,priority=ws,3
        elseif kind==1 then
            key,priority=attacks[state.swing],2
            state.swing=state.swing % #attacks + 1
        else
            pending=nil
            quiet=now+((kind==8 or kind==12) and 3 or 1.25)
            state.yield=true
            return
        end
    elseif target==state.id and kind==1 then
        key,priority=defense[bits(d,186,3)],1
    end
    if not key or source==0 or target==0 then return end
    if not pending or priority>=pending.priority or now>pending.deadline then
        pending={key=key,priority=priority,deadline=now+.38}
    end
end

-- The .50 loader exposes now() for our clip, including when it is fading.
-- Its clips() closes over two read-only helpers that also see OTHER clips.
-- Bind them once by name on this instance. Never modify the shared loader,
-- game code, or another track. Stripped builds use the timed fallback.
local function queueReader(loader)
    if not debug or type(debug.getupvalue)~='function' then return end
    local mine,tracks
    for i=1,32 do
        local name,value=debug.getupvalue(loader.clips,i)
        if not name then break end
        if name=='mine' then mine=value end
        if name=='tracks' then tracks=value end
    end
    if type(mine)~='function' or type(tracks)~='function' then return end
    return function()
        local actor,part=mine()
        if not actor or not part then return end
        local upper={}
        for _,t in ipairs(tracks(part)) do
            if t.layer==1 and not t.stem:match('^zs[a-w]$') then
                upper[t.at]=t.stem
            end
        end
        return upper
    end
end

local function newUpper(s)
    if not readUpper then return false end
    local ok,upper=pcall(readUpper)
    if not ok then readUpper=nil end
    if not ok or not upper then s.upper=nil return false end
    local previous=s.upper or {}
    s.upper=upper
    -- Track order can change while clips crossfade. Reclaim once per
    -- arrival, never repeatedly for a native clip which is fading out.
    for id,stem in pairs(upper) do
        if previous[id]~=stem then return true end
    end
    return false
end

local function begin(e,zone,now)
    if not bank then
        -- Use the native client's motion loader. Do not turn on the camera.
        local chunk=loadfile(vana.paths.addons..'\\vanacore\\freecam\\anim.lua')
        if not chunk then error('Missing native motion loader') end
        bank=chunk()
        local ok,reader=pcall(queueReader,bank)
        if ok then readUpper=reader end
    end
    if not bank.ready() or bank.active() then retry=now+1 return end
    for _,clip in ipairs(bank.clips()) do
        if clip[1]:match('^zs[a-w]$') then retry=now+10 return end
    end
    state={id=e.id,zone=zone,x=e.x,y=e.y,z=e.z,at=now,sample=now,swing=1,untilTime=0,priority=0}
    if not bank.pick({'Spartan',32141,0,0}) then M.reset() retry=now+3 end
end

local function play(s,key,now,priority,speed)
    local c=clips[key]
    if not bank.play(c.stem,key=='watch' or strides[key]~=nil,speed or 1) then M.reset() retry=now+2 return end
    s.key,s.priority=key,priority
    if not strides[key] and key~='watch' then
        s.carryHeading,s.refresh,s.phase,s.upper=nil,nil,nil,nil
    end
    s.untilTime=(strides[key] or key=='watch') and 0 or now+(c.frames-1)/30
    if type(key)=='number' and vana.system and vana.system.play_sound then
        pcall(vana.system.play_sound,vana.paths.addon..'\\spartan\\'..c.stem..'.wav')
    end
end

local function carry(s,key,heading,pace,now)
    local arriving=newUpper(s)
    local same=s.key==key
    local turn=s.carryHeading and math.cos(heading-s.carryHeading)<.5
    local pivot=turn and now>=(s.nextTurn or 0)
    local track=bank.now()
    local live=track and s.key and track.stem==clips[s.key].stem
    local continuous=same or (strides[s.key] and strides[key])
    -- Preserve cycle position through a correction or a direction change.
    -- Even when the original track has vanished, advance from its last key.
    if not continuous then s.phase=nil
    elseif live and track.frame then s.phase=track.frame
    elseif s.phase then s.phase=s.phase+30*(s.pace or 1)*(now-s.phaseTime) end
    s.phaseTime=now
    local follow=s.refresh
    s.refresh=nil
    if same and live and not (arriving or pivot or follow) then
        if math.abs(pace-s.pace)>.04 then bank.speed(pace) s.pace=pace end
        return
    end
    -- Guard and travel only have layer 1. Stop would request the game's
    -- default polearm again on the next frame. Hand off directly instead.
    if not s.upper and (not same or pivot) then s.refresh=true end
    if pivot then s.nextTurn=now+.12 end
    s.carryHeading,s.pace=heading,pace
    play(s,key,now,0,pace)
    if state==s and s.phase then
        s.phase=s.phase%(clips[key].frames-1)
        bank.frame(s.phase)
        bank.pause(false)
    end
end

-- Movement stays authoritative in the game. Sample the floor plane only,
-- rotating the measured travel into the facing of a target-locked player.
local function stride(s,e,dx,dy,dt,now)
    local h=e.heading or 0
    local cos,sin=math.cos(h),math.sin(h)
    local ahead,side=dx*cos-dy*sin,dx*sin+dy*cos
    local longitudinal=ahead>=0 and 'run' or 'back'
    local lateral=side>=0 and 'left' or 'right'
    local key=math.abs(ahead)>=math.abs(side) and longitudinal or lateral
    -- A small deadband at diagonals prevents restarting on every frame.
    if s.key==longitudinal and math.abs(side)<1.25*math.abs(ahead) then key=longitudinal
    elseif s.key==lateral and math.abs(ahead)<1.25*math.abs(side) then key=lateral end
    local elapsed=strides[s.key] and now-s.moved or dt
    s.moved,s.entered=now,true
    local speed=math.sqrt(dx*dx+dy*dy)/math.max(dt,math.min(elapsed,.1),.001)
    if elapsed>.16 or not strides[s.key] then s.velocity=speed
    else s.velocity=s.velocity+(speed-s.velocity)*math.min(1,elapsed*9) end
    local pace=math.max(.68,math.min(1.32,s.velocity*(clips[key].frames-1)/(30*strides[key])))
    carry(s,key,h,pace,now)
end

local function yield_pose(s)
    if s.key and bank.now() then bank.stop() end
    s.key,s.priority,s.untilTime=nil,0,0
    s.phase,s.upper,s.refresh,s.carryHeading=nil,nil,nil,nil
end

function M.present()
    if draining then
        if not bank.active() then draining=nil
        elseif draining<=0 then error('Motion release incomplete')
        else draining=draining-1 bank.loaded() return end
    end
    local now=vana.time.clock()
    if now<retry then return end
    if pending and now>pending.deadline then pending=nil end
    local e,zone,status=context(now)
    if pending and pending.id and (not e or e.id~=pending.id or zone~=pending.zone) then pending=nil end
    if not e or (state and (state.id~=e.id or state.zone~=zone)) then
        if state then M.reset() end
        return
    end
    if not state then
        if status==1 or pending then begin(e,zone,now) end
        return
    end
    local s=state
    if not bank.loaded() then
        if s.loaded or now-s.at>2 then M.reset() retry=now+2 end
        return
    end
    if not s.loaded then
        local found={}
        for _,c in ipairs(bank.clips()) do found[c[1]]=c[3] end
        for _,c in pairs(clips) do
            local n=found[c.stem]
            if n~=c.frames and n~=c.frames-1 then M.reset() retry=now+10 return end
        end
        s.loaded=true
    end
    local dx,dy,dt=e.x-s.x,e.y-s.y,now-s.sample
    local moving=dx*dx+dy*dy>.000001
    s.x,s.y,s.z,s.sample=e.x,e.y,e.z,now
    if pending and pending.key=='throw' then
        pending,quiet,s.yield,s.entered=nil,0,nil,true
        return play(s,'throw',now,3)
    end
    if s.key=='throw' and not s.yield then
        -- Finish the release during a pull, then allow an immediate run.
        if now<s.untilTime and (not moving or now<s.untilTime-.58)
            and (not pending or pending.priority<3) then return end
        if status==0 then M.reset() return end
    end
    if status~=1 then
        pending=nil
        if moving or strides[s.key] or not s.key or s.yield or (s.key=='rest' and now>=s.untilTime) then M.reset()
        elseif s.key~='rest' then play(s,'rest',now,0) end
        return
    end
    if s.yield then
        s.yield=nil
        yield_pose(s)
    end
    if moving then
        if now<quiet then return end
        return stride(s,e,dx,dy,dt,now)
    end
    -- Bridge the space between position updates without swallowing a
    -- combat result arriving on the last step.
    if strides[s.key] and now-s.moved<.09 and not pending then
        return carry(s,s.key,e.heading or 0,s.pace,now)
    end
    local event=pending
    pending=nil
    if event and now<=event.deadline and (event.priority>=2 or now>=quiet) and
        (now>=s.untilTime or event.priority>s.priority or event.priority==3) then
        quiet=0
        return play(s,event.key,now,event.priority)
    end
    if now<quiet or (now<s.untilTime and s.key~='rest') then return end
    local draw=not s.entered and not s.moved and not s.key
    s.entered=true
    if draw then return play(s,'ready',now,0) end
    carry(s,'watch',e.heading or 0,1,now)
end
return M

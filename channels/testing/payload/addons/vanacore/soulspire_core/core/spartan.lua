-- Hume female, Spartan. Consume combat results after the game chooses the action.
-- Only the local render pose is affected. Never replace a shared polearm resource.
local M = {}
local clips = require('spartan.clips')
local game = vana.game
local bank, state, pending, draining
local retry, quiet, nextCheck = 0, 0, 0
local lastMain, lastSub, qualified
local attacks = {'jab','high','cut','jab','bash'}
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
    if not id or id==0 or not zone or job~=1 or (status~=1 and not (status==0 and state))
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
    if not state or e.injected or e.blocked or e.id~=0x028 then return end
    local d=e.data
    if type(d)~='string' or #d<35 or e.size~=#d or bits(d,72,6)==0 or bits(d,182,4)==0 then return end
    local source,target = bits(d,40,32),bits(d,150,32)
    local kind,ws = bits(d,82,4),bits(d,86,16)
    local now=vana.time.clock()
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

local function begin(e,zone,now)
    if not bank then
        -- Use the native client's motion loader. Do not turn on the camera.
        local chunk=loadfile(vana.paths.addons..'\\vanacore\\freecam\\anim.lua')
        if not chunk then error('Missing native motion loader') end
        bank=chunk()
    end
    if not bank.ready() or bank.active() then retry=now+1 return end
    for _,clip in ipairs(bank.clips()) do
        if clip[1]:match('^zs[a-r]$') then retry=now+10 return end
    end
    state={id=e.id,zone=zone,x=e.x,y=e.y,z=e.z,at=now,swing=1,untilTime=0,priority=0}
    if not bank.pick({'Spartan',32141,0,0}) then M.reset() retry=now+3 end
end

local function play(s,key,now,priority)
    local c=clips[key]
    if not bank.play(c.stem,key=='watch',1) then M.reset() retry=now+2 return end
    s.key,s.priority=key,priority
    s.untilTime=now+(c.frames-1)/30
    if type(key)=='number' and vana.system and vana.system.play_sound then
        pcall(vana.system.play_sound,vana.paths.addon..'\\spartan\\'..c.stem..'.wav')
    end
end

local function yield_pose(s)
    if s.key and bank.now() then bank.stop() end
    s.key,s.priority,s.untilTime=nil,0,0
end

function M.present()
    if draining then
        if not bank.active() then draining=nil
        elseif draining<=0 then error('Motion release incomplete')
        else draining=draining-1 bank.loaded() return end
    end
    local now=vana.time.clock()
    if now<retry then return end
    local e,zone,status=context(now)
    if not e or (state and (state.id~=e.id or state.zone~=zone)) then
        if state then M.reset() end
        return
    end
    if not state then
        if status==1 then begin(e,zone,now) end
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
    local moving=(s.x-e.x)^2+(s.y-e.y)^2+(s.z-e.z)^2>.000001
    s.x,s.y,s.z=e.x,e.y,e.z
    if moving then s.moved=now end
    if status~=1 then
        pending=nil
        if moving or not s.key or s.yield or (s.key=='rest' and now>=s.untilTime) then M.reset()
        elseif s.key~='rest' then play(s,'rest',now,0) end
        return
    end
    if moving or s.yield then
        s.yield=nil
        yield_pose(s)
        if moving then pending=nil return end
    end
    if s.moved and now-s.moved<.12 then return end
    local event=pending
    pending=nil
    if event and now<=event.deadline and (event.priority>=2 or now>=quiet) and
        (now>=s.untilTime or event.priority>s.priority or event.priority==3) then
        quiet=0
        return play(s,event.key,now,event.priority)
    end
    if now<quiet or (now<s.untilTime and s.key~='rest') then return end
    if s.key=='watch' then
        local playing=bank.now()
        if playing and playing.stem==clips.watch.stem then return end
    end
    local draw=not s.entered and not s.moved and not s.key
    s.entered=true
    play(s,draw and 'ready' or 'watch',now,0)
end
return M

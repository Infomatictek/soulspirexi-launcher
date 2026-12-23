-- Local Hume female Spellfletcher. The server controls shot timing and the
-- client still owns legs, projectiles, effects and sound. All four upper
-- clips animate the grip, limbs and string, even during native visibility changes.
local M, game = {}, vana.game
local bank, state, drain, action, readUpper
local lengths={zfr=73,zfd=53,zfh=43,zfs=36}
local drawTime=(lengths.zfd-1)/30
local returnTime=(lengths.zfs-1)/30
local retry = 0
-- Match VanaCore's is_rng_bow, including eligibility gaps and high level bows.
local bows = {}
for _,id in ipairs({
    17152, 17153, 17154, 17155, 17156, 17157, 17158, 17159, 17160, 17161, 17162, 17163,
    17164, 17165, 17166, 17167, 17170, 17172, 17173, 17174, 17175, 17176, 17177, 17178,
    17179, 17180, 17181, 17182, 17183, 17184, 17185, 17186, 17187, 17188, 17189, 17190,
    17191, 17192, 17193, 17194, 17195, 17196, 17197, 17198, 17199, 17200, 17201, 17202,
    17203, 17204, 17205, 17206, 17207, 17208, 17209, 17212, 17240, 17241, 18142, 18143,
    18144, 18145, 18344, 18345, 18346, 18347, 18348, 18349, 18650, 18664, 18678, 18682,
    18683, 18685, 18688, 18695, 18701, 18714, 18717, 18728, 18736, 18933, 18934, 18935,
    18936, 19187, 19188, 19215, 19216, 19222, 19263, 19264, 19387, 19388, 19389, 19390,
    19391, 19409, 19468, 19526, 19527, 19528, 19529, 19546, 19604, 19605, 19606, 19607,
    19644, 19702, 19703, 19704, 19705, 19730, 19733, 19734, 19737, 19738, 19759, 19784,
    19785, 19786, 19787, 19817, 19852, 19865, 19940, 19941, 19942, 19943, 21210, 21211,
    21212, 21213, 21214, 21215, 21216, 21217, 21218, 21219, 21220, 21221, 21222, 21223,
    21224, 21226, 21227, 21228, 21229, 21230, 21231, 21232, 21233, 21234, 21235, 21236,
    21237, 21238, 21239, 21240, 21241, 21242, 21243, 21244, 22107, 22108, 22109, 22110,
    22111, 22112, 22113, 22114, 22115, 22116, 22117, 22118, 22122, 22123, 22124, 22125,
    22126, 22127, 22128, 22129, 22130, 22131, 22132, 22133, 22145, 22146, 22151, 22155,
    22156, 22157, 22158, 22163, 22166, 22169, 22174, 22175, 22176,
}) do bows[id]=true end

local function archer()
    local id,zone,job,_,_,_,status=game.self()
    if not id or id==0 or not zone or job~=11 or status~=1 or game.zoning()
        or (vana.camera and vana.camera.state and (vana.camera.state() or {}).on) then return end
    local soul=vana.soulspire.identity()
    if not soul or not soul.known or soul.character_id~=id or soul.job~=11
        or soul.branch~=3 or (soul.effective_level or 0)<10 then return end
    local party=game.party()
    local me=party and party.members and party.members[1]
    local pc=me and me.active and me.target_index and game.entity(me.target_index)
    if pc and pc.id==id and pc.race==2 and (pc.hpp or 0)>0 and pc.status~=2 and pc.status~=3 then
        return id,zone
    end
end

local function equipped()
    local slots=game.equipment()
    local slot=slots and slots[0]
    local bag=slot and (slot.index or 0)>0 and game.container(slot.container)
    local main=bag and bag[slot.index]
    return main and bows[main.id]
end

local function release()
    if state then
        -- Forget a clip the game has already replaced before retiring the bank.
        if state.loaded then bank.now() end
        drain=pcall(bank.off) and 90 or nil
        state=nil
    end
end

function M.reset()
    release()
    action,retry=nil,0
end

local function bits(data,pos,width)
    local v=0
    for i=math.ceil((pos+width)/8),math.floor(pos/8)+1,-1 do v=256*v+data:byte(i) end
    return math.floor(v / 2^(pos%8)) % 2^width
end

-- Record events only. Queue motion on present, after the game processes
-- the action. A delayed result can hold aim, never trigger another shot.
function M.receive(e)
    local d=e.data
    if e.id~=0x028 or e.injected or e.blocked or type(d)~='string' or #d<15 or e.size~=#d then return end
    local id,zone,job=game.self()
    if not id or id==0 or job~=11 or bits(d,40,32)~=id then return end
    local kind,arg=bits(d,82,4),bits(d,86,32)
    local phase,wait='yield',nil
    if kind==12 then
        if arg==0x676C7073 then action=nil return end
        phase,wait='draw',12
    elseif kind==2 then phase,wait='release',returnTime
    elseif kind==3 then wait=2
    elseif kind==8 then wait=arg==0x676C7073 and .2 or 12
    elseif kind~=1 then wait=1.25 end
    if wait then
        local now=vana.time.clock()
        action={id=id,zone=zone,phase=phase,start=now,untilTime=now+wait}
    end
end

-- Like Spartan, observe upper track arrivals while now() still reports
-- our fading clip. A stripped loader falls back to now() alone.
local function queueReader(loader)
    if not debug or not debug.getupvalue then return end
    local mine,tracks
    for i=1,32 do
        local name,value=debug.getupvalue(loader.clips,i)
        if not name then break end
        if name=='mine' then mine=value end
        if name=='tracks' then tracks=value end
    end
    if type(mine)~='function' or type(tracks)~='function' then return end
    return function(s)
        local actor,part=mine()
        if not actor or not part then return false end
        local upper,arriving={},false
        for _,track in ipairs(tracks(part)) do
            if track.layer==1 and not lengths[track.stem] then
                upper[track.at]=track.stem
                if s.upper[track.at]~=track.stem then arriving=true end
            end
        end
        s.upper=upper
        return arriving
    end
end

local function begin(id,zone,now)
    if not bank then
        local chunk=assert(loadfile(vana.paths.addons..'\\vanacore\\freecam\\anim.lua'))
        bank=chunk()
        local ok,reader=pcall(queueReader,bank)
        if ok then readUpper=reader end
    end
    if not bank.ready() or bank.active() then retry=now+1 return end
    for _,clip in ipairs(bank.clips()) do
        if lengths[clip[1]] then retry=now+10 return end
    end
    state={id=id,zone=zone,start=now,check=now+.2,upper={}}
    if not bank.pick({'Spellfletcher',32142,0,0}) then release() retry=now+3 end
end

local function pose(s,now)
    if action and action.phase=='yield' then
        -- Never stop() a newly queued spell, ability or weapon skill.
        if s.key and bank.now() then bank.loop(false) end
        s.key,s.event,s.upper=nil,nil,{}
        return
    end
    local key,elapsed='zfr',0
    if action then
        elapsed=now-action.start
        if action.phase=='release' then key='zfs'
        elseif elapsed>=drawTime then key,elapsed='zfh',elapsed-drawTime
        else key='zfd' end
    end
    local same=s.key==key and s.event==action
    local arriving=false
    if readUpper then
        local ok,arrived=pcall(readUpper,s)
        if ok then arriving=arrived else readUpper=nil end
    end
    local track=bank.now()
    if same and not arriving and (track or now<s.nextPlay) then return end
    local loop=key=='zfr' or key=='zfh'
    if same and loop then elapsed=now-s.since end
    if not bank.play(key,loop,1) then release() retry=now+2 return end
    s.key,s.event,s.since,s.nextPlay=key,action,now-elapsed,now+.06
    -- Reclaim the current phase, never replay the nock or release from
    -- frame zero when movement or the native shot replaces an upper track.
    local at=elapsed*30
    if loop then at=at%(lengths[key]-1) end
    if at>=1 then bank.frame(at) bank.pause(false) end
end

function M.present()
    if drain then
        if not bank.active() then drain=nil
        elseif drain<=0 then error('Bow motion release incomplete')
        else drain=drain-1 bank.loaded() return end
    end
    local now=vana.time.clock()
    if now<retry then return end
    local id,zone=archer()
    if not id or (state and (id~=state.id or zone~=state.zone)) then M.reset() return end
    if action and (action.id~=id or action.zone~=zone or now>=action.untilTime) then action=nil end
    if not state or now>=state.check then
        if not equipped() then M.reset() retry=now+.2 return end
        if not state then begin(id,zone,now) return end
        state.check=now+.2
    end
    if not bank.loaded() then
        if state.loaded or now-state.start>2 then release() retry=now+2 end
        return
    end
    if not state.loaded then
        local found={}
        for _,c in ipairs(bank.clips()) do
            local len=lengths[c[1]]
            if len and (c[3]==len or c[3]==len-1) then found[c[1]]=true end
        end
        for k in pairs(lengths) do
            if not found[k] then release() retry=now+10 return end
        end
        state.loaded=true
    end
    pose(state,now)
end

return M

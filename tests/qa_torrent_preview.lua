-- Manual Windows QA fixture. Run only from an isolated Testing copy of
-- soulspire_core, after its normal registrations, with dofile(path_to_this).
-- /qatorrent previews one local channel for six seconds on an idle PC.
-- The real controller, skeleton, camera and renderer run. The dummy target
-- and snapshots exist only inside this separate Lua module instance.
local pose = require('soulspire_pose')
local target, started, caster, area, serial, lastTick, controller, lastMotion
local game = setmetatable({}, {__index=vana.game})
function game.entity(index)
    if target and index==target.index then return target end
    return vana.game.entity(index)
end
function game.entity_by_id(id)
    if target and id==target.id then return target end
    return vana.game.entity_by_id(id)
end
local preview = assert(loadfile(addon.path .. '/core/arcane_torrent.lua'))
setfenv(preview, setmetatable({
    vana=setmetatable({game=game}, {__index=vana}),
    require=function(name)
        assert(name=='soulspire_pose')
        return {new=function(id,slot,race)
            assert(id==caster)
            controller=pose.new(id,slot,race)
            return controller
        end}
    end,
}, {__index=_G}))
local fx=preview()
local function stop()
    fx.reset()
    started,target,controller,lastMotion=nil,nil,nil,nil
end
local function le(n)
    return string.char(n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)
end
vana.events.on('command',function(e)
    if not e.command:lower():match('^%s*/qatorrent%s*$') then return end
    stop()
    caster,area=vana.game.self()
    local me=caster and vana.game.entity_by_id(caster)
    if me and me.status==0 and me.hpp>0 then
        target={id=0x7ffffffe,index=65534,is_monster=true,hpp=100,hitbox_size=1.3,
                x=me.x+5*math.cos(me.heading),y=me.y-5*math.sin(me.heading),z=me.z}
        serial,lastTick,started=0,-1,vana.time.clock()
        vana.log('QA Torrent preview model '..me.race)
    end
    return true
end)
vana.events.on('present',function()
    if not started then return end
    local id,zone,_,_,_,_,status=vana.game.self()
    local now=vana.time.clock()
    local elapsed=now-started
    if id~=caster or area~=zone or status~=0 or elapsed>=6 then return stop() end
    local tick=math.floor(elapsed/2)
    if tick~=lastTick then
        serial,lastTick=serial+1,tick
        fx.receive(le(0x0DFC)..'SSAT'..string.char(1,1,tick,0)..le(caster)..le(target.id)..le(serial),24,now)
    end
    fx.present(now)
    if tick~=lastMotion and elapsed>=2*tick+1.2 then
        lastMotion=tick
        local motion=controller and controller.now()
        vana.log('QA Torrent preview tick '..tick..' motion '..(motion and motion.stem or 'none'))
    end
end)
vana.events.on('unload',stop)
vana.events.on('logout',stop)
vana.events.on('zone_change',stop)

"""Exercise the shipped Testing Arcane Torrent Lua with simulated game and pose APIs."""
from pathlib import Path
import struct
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None


ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / "channels/testing/payload/addons/vanacore/soulspire_core/core/arcane_torrent.lua"
ME, ALLY, MOB, OTHER = 15565638, 15565640, 0x01003001, 0x01003002


# The packet includes the FFXI type and word count. Use Python's struct rather
# than reimplementing the decoder's byte arithmetic in the same language.
def snapshot(seq, phase=1, caster=ME, target=MOB, ticks=0, magic=b"SSAT", version=1):
    return struct.pack("<HH4sBBHIII", 0x0DFC, 27, magic, version, phase, ticks,
                       caster, target, seq)


MOCKS = r"""
now,zone,plays,offs,render = 0,88,0,0,'d3d12'
poses,by_slot,by_id = {},{},{}
function spawn(id,index,pc,race,x,y)
    local e = {id=id,index=index,is_pc=pc,is_monster=not pc,race=race,
               render_flags=0x200,x=x,y=y,z=0,heading=0,hpp=100,status=0,
               status_server=0,hitbox_size=1.1,distance=x*x+y*y}
    by_slot[index]=e
    by_id[id]=e
    return e
end
me=spawn(ME,1028,true,2,0,0)
ally=spawn(ALLY,1030,true,1,1,2)
mob=spawn(MOB,42,false,0,9,1)
other=spawn(OTHER,44,false,0,13,2)
dl={}
function dl:AddQuadFilled(a,b,c,d,col)
    for _,pt in ipairs({a,b,c,d}) do
        assert(math.abs(pt[1])<4000 and math.abs(pt[2])<4000)
    end
    quads=quads+1
    tip=(b[1]+c[1])*.5
end
function dl:AddLine(a,b,col,w) assert(w>0) end
function dl:AddCircleFilled(p,r,col,n) assert(r>0) end
function dl:AddCircle(p,r,col,n,w) assert(r>0); rings=rings+1 end
local function controller(id,slot,race)
    assert(by_slot[slot].id==id and by_slot[slot].race==race)
    local closed=false
    local c={}
    function c.ready() return not closed and not busy end
    function c.loaded() return c.ready() end
    function c.clips()
        local clips={{'ms2',12,40},{'ma0',15,40}}
        if intro then table.insert(clips,{'ms1',11,14}) end
        return noclips and {} or clips
    end
    function c.active() return not closed and poses[id]~=nil end
    function c.play(stem,loop,speed)
        assert(not closed and (stem=='ms1' or stem=='ms2' or stem=='ma0'))
        if refuse then return false end
        plays=plays+1
        poses[id]={stem=stem,loop=loop,frame=0,frames=stem=='ms1' and 14 or 40}
        return true
    end
    function c.now() return poses[id] end
    function c.off()
        if c.active() then offs=offs+1; poses[id]=nil end
        closed=true
    end
    return c
end
package.preload.soulspire_pose=function() return {new=controller} end
vana={
    game={
        self=function() return ME,zone,4,10,0,0,me.status end,
        entity_by_id=function(id) return by_id[id] end,
        entity=function(index) return by_slot[index] end,
        party=function() return {members={{active=true,target_index=me.index}}} end,
        target=function() return {active=true,id=other.id,index=other.index} end
    },
    camera={state=function() return {on=free} end},
    config={get=function() return opacity or '1' end},
    graphics={info=function() return {active=true,effects=true,running=render} end},
    ui={screen=function() return 1920,1080 end},
    time={clock=function() return now end},
    imgui={GetBackgroundDrawList=function() return dl end},
    world={
        to_screen=function(x,y,z)
            if no_camera then return nil end
            return 250+x*80,720+(z-y)*80,10
        end,
        visible=function() return not wall end
    }
}
"""


@unittest.skipUnless(LuaRuntime, "LuaJIT 2.1 via lupa required for binary SSAT fixtures")
class ArcaneTorrentTests(unittest.TestCase):
    def setUp(self):
        self.lua = LuaRuntime()
        self.g = self.lua.globals()
        self.g.ME, self.g.ALLY, self.g.MOB, self.g.OTHER = ME, ALLY, MOB, OTHER
        self.lua.execute(MOCKS)
        self.fx = self.lua.execute(MODULE.read_bytes())
        self.addCleanup(self.fx.reset)

    def receive(self, when, packet, size=None):
        self.g.now = when
        self.fx.receive(packet, len(packet) if size is None else size, when)

    def show(self, when):
        self.g.now = when
        self.g.quads = self.g.rings = 0
        self.fx.present(when)
        return self.g.quads > 0

    def test_invalid_frames_never_start_a_pose_or_stream(self):
        data = snapshot(1)
        bad = [data[:n] for n in range(len(data))]
        bad += [data+b"x", snapshot(1, magic=b"SSSI"), snapshot(1, version=2),
                snapshot(1, phase=3), snapshot(1, caster=0), snapshot(1, target=0),
                snapshot(1, target=ME), snapshot(1, caster=MOB, target=OTHER),
                snapshot(1, target=ALLY), snapshot(1, caster=98765)]
        for packet, size in [(data, 20)] + [(p, len(p)) for p in bad]:
            with self.subTest(packet=packet, size=size):
                self.fx.reset()
                self.receive(0, packet, size)
                self.assertFalse(self.show(0.5))
                self.assertEqual(self.g.plays, 0)

    def test_reach_then_loop_and_yield_to_movement(self):
        self.g.intro = True
        self.receive(0, snapshot(1))
        self.assertFalse(self.show(0.05))
        self.assertEqual(self.g.poses[ME].stem, "ms1")
        self.assertFalse(self.g.poses[ME].loop)
        self.show(0.95)
        self.assertTrue(self.show(1.3))
        self.assertEqual(self.g.poses[ME].stem, "ms2")
        self.assertTrue(self.g.poses[ME].loop)
        self.g.me.x += 1
        self.assertTrue(self.show(1.4))
        self.assertIsNone(self.g.poses[ME])
        self.receive(1.5, snapshot(2, ticks=1))
        self.assertTrue(self.show(1.8))
        self.assertEqual(self.g.plays, 2)

    def test_contact_ripples_are_paid_tick_driven(self):
        self.receive(0, snapshot(1, ticks=65535))
        self.assertTrue(self.show(0.5))
        self.assertEqual(self.g.rings, 0)
        self.receive(1, snapshot(2, ticks=0))
        self.assertTrue(self.show(1.5))
        self.assertGreater(self.g.rings, 0)
        self.receive(2, snapshot(3, ticks=0))
        self.assertTrue(self.show(2.5))
        self.assertEqual(self.g.rings, 0)
        self.assertEqual(self.g.plays, 1)

    def test_renderer_and_opacity_switches(self):
        self.receive(0, snapshot(1))
        self.g.render = 'none'
        self.assertFalse(self.show(0.2))
        self.assertIsNone(self.g.poses[ME])
        self.g.render = 'd3d11'
        self.assertTrue(self.show(0.8))
        self.assertIsNotNone(self.g.poses[ME])
        self.g.opacity = '0'
        self.assertFalse(self.show(1.4))
        self.assertIsNone(self.g.poses[ME])

    def test_server_target_overrides_cursor_and_follows_motion(self):
        self.receive(0, snapshot(5))
        self.assertTrue(self.show(0.5))
        self.assertLess(self.g.tip, 1000)
        first_tip = self.g.tip
        self.g.mob.x += 1
        self.assertTrue(self.show(0.6))
        self.assertGreater(self.g.tip, first_tip)
        self.receive(0.7, snapshot(6, target=OTHER))
        self.assertTrue(self.show(1.0))
        self.assertGreater(self.g.tip, 1200)

    def test_sequence_wrap_pause_stop_and_tombstone(self):
        self.receive(0, snapshot(0xFFFFFFFE, ticks=65535))
        self.assertTrue(self.show(0.4))
        self.receive(0.5, snapshot(0xFFFFFFFF, phase=2, ticks=65535))
        self.assertFalse(self.show(0.6))
        self.receive(0.7, snapshot(0, ticks=0))
        self.assertTrue(self.show(1.1))
        self.receive(1.2, snapshot(0, phase=0, target=0))
        self.assertTrue(self.show(1.3))
        self.receive(1.4, snapshot(1, phase=0, target=0))
        self.receive(1.5, snapshot(0xFFFFFFFF))
        self.assertFalse(self.show(1.6))
        self.assertIsNone(self.g.poses[ME])
        self.receive(32, snapshot(0))
        self.assertTrue(self.show(32.4))

    def test_duplicate_does_not_renew_lease_and_reset_clears_history(self):
        self.receive(0, snapshot(10))
        self.assertTrue(self.show(0.4))
        self.receive(2.5, snapshot(10))
        self.assertTrue(self.show(2.99))
        self.assertFalse(self.show(3.0))
        self.assertIsNone(self.g.poses[ME])
        self.fx.reset()
        self.receive(3.1, snapshot(1))
        self.assertTrue(self.show(3.5))
        self.fx.reset()
        self.assertFalse(self.show(3.6))
        self.assertIsNone(self.g.poses[ME])

    def test_observer_never_poses_viewer_and_stops_independently(self):
        self.receive(0, snapshot(1, caster=ALLY))
        self.assertTrue(self.show(0.4))
        self.assertIsNone(self.g.poses[ME])
        self.assertIsNotNone(self.g.poses[ALLY])
        self.receive(0.5, snapshot(2))
        self.assertTrue(self.show(0.9))
        self.assertIsNotNone(self.g.poses[ME])
        self.receive(1, snapshot(3, caster=ALLY, phase=0, target=0))
        self.assertTrue(self.show(1.2))
        self.assertIsNone(self.g.poses[ALLY])
        self.assertIsNotNone(self.g.poses[ME])

    def test_pose_is_optional(self):
        for flag in ("busy", "refuse", "noclips"):
            with self.subTest(flag=flag):
                self.fx.reset()
                self.g[flag] = True
                self.receive(0, snapshot(1))
                self.assertTrue(self.show(0.5))
                self.assertIsNone(self.g.poses[ME])
                self.g[flag] = False

    def test_occlusion_slot_reuse_and_death(self):
        self.receive(0, snapshot(1))
        self.assertTrue(self.show(0.4))
        self.g.wall = True
        self.assertFalse(self.show(0.5))
        self.g.wall = False
        self.g.no_camera = True
        self.assertFalse(self.show(0.6))
        self.g.no_camera = False
        self.assertTrue(self.show(0.7))
        self.g.mob.id = OTHER
        self.assertFalse(self.show(0.8))
        self.fx.reset()
        self.g.mob.id = MOB
        self.receive(1, snapshot(2))
        self.assertTrue(self.show(1.4))
        self.g.me.status = 2
        self.assertFalse(self.show(1.5))
        self.assertIsNone(self.g.poses[ME])


if __name__ == "__main__":
    unittest.main()

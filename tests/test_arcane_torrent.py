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


def current_snapshot(seq, current, phase=1):
    return struct.pack("<HH4sBBHIIII", 0x0FFC, 27, b"SSAT", 2, phase, 0,
                       ME, MOB if phase else 0, seq, current)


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
    if colors then colors[col % 16777216] = true end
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
        if intro then table.insert(clips,{'ms1',11,race==2 and 13 or 31}) end
        return noclips and {} or clips
    end
    function c.active() return not closed and poses[id]~=nil end
    function c.play(stem,loop,speed)
        assert(not closed and (stem=='ms1' or stem=='ms2' or stem=='ma0'))
        if refuse then return false end
        plays=plays+1
        poses[id]={stem=stem,loop=loop,frame=0,speed=speed,rate=race==2 and .4 or .5,
                   frames=stem=='ms1' and (race==2 and 13 or 31) or 40}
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
    graphics={info=function() return {active=true,effects=not low_load,running=render} end},
    ui={screen=function() return 1920,1080 end},
    time={clock=function() return now end},
    imgui={GetBackgroundDrawList=function() return dl end},
    world={
        to_screen=function(x,y,z)
            if projections then table.insert(projections,{x,y,z}) end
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

    def test_beam_current_changes_during_rollout_and_rejects_invalid_colors(self):
        self.receive(0, snapshot(1))
        self.assertTrue(self.show(.6))
        plays = self.g.plays
        for current, color in enumerate((0x082aff, 0x56c409, 0xef2078, 0xff560b), 1):
            seq = current + 1
            self.receive(current, current_snapshot(seq, 0))
            self.receive(current, current_snapshot(seq, 5))
            self.receive(current, current_snapshot(seq, current))
            self.g.colors = self.lua.table()
            self.assertTrue(self.show(current + .4))
            self.assertTrue(self.g.colors[color])
            self.assertEqual(self.g.plays, plays)
        self.receive(5, current_snapshot(6, 4, phase=2))
        self.assertFalse(self.show(5.1))
        self.receive(6, current_snapshot(7, 4))
        self.assertTrue(self.show(6.5))
        self.receive(7, current_snapshot(8, 4, phase=0))
        self.assertTrue(self.show(7.1))
        self.receive(7.2, current_snapshot(8, 0, phase=0))
        self.assertFalse(self.show(7.3))
        self.receive(8, snapshot(9))
        self.assertTrue(self.show(8.5))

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
        self.g.me.x += .5
        self.show(1.9)
        self.show(2.2)
        self.assertIsNone(self.g.poses[ME])
        self.show(2.5)
        self.assertEqual(self.g.poses[ME].stem, "ms2")
        self.assertTrue(self.g.poses[ME].loop)

    def test_action_yields_until_next_snapshot_and_costumes_never_pose(self):
        self.g.me.race, self.g.me.status = 8, 1
        self.receive(0, snapshot(1))
        self.show(.1)
        self.g.poses[ME] = None
        self.show(.4)
        self.show(1.1)
        self.assertIsNone(self.g.poses[ME])
        self.receive(1.2, snapshot(2, ticks=1))
        self.show(1.3)
        self.assertEqual(self.g.poses[ME].stem, 'ms2')
        self.g.me.costume_id = 123
        self.show(1.4)
        self.show(2.7)
        self.assertIsNone(self.g.poses[ME])

    def test_fading_track_or_missing_clips_on_resume(self):
        for race, hold in ((3,'ma0'), (8,'ms2')):
            for flag in ('refuse','noclips'):
                self.fx.reset()
                self.g.me.race = race
                self.receive(0, snapshot(1))
                self.show(.1)
                self.receive(.5, snapshot(2, phase=2))
                self.assertIsNone(self.g.poses[ME])
                self.g[flag] = True
                self.receive(.6, snapshot(3))
                self.show(.7)
                self.assertIsNone(self.g.poses[ME])
                self.g[flag] = False
                self.show(1)
                self.assertEqual(self.g.poses[ME].stem, hold)

    def test_failed_handoff_retries_hold_without_replaying_reach(self):
        self.g.me.race, self.g.intro = 8, True
        self.receive(0, snapshot(1))
        self.show(.01)
        self.assertEqual(self.g.poses[ME].stem, 'ms1')
        self.g.refuse = True
        self.show(.86)
        self.assertIsNone(self.g.poses[ME])
        self.g.refuse = False
        self.assertTrue(self.show(1.05))
        self.assertEqual(self.g.poses[ME].stem, 'ms2')

    def test_late_model_never_rewinds_to_reach(self):
        self.g.me.race, self.g.intro = 0, True
        self.receive(0, snapshot(1))
        self.assertTrue(self.show(.05))
        self.g.me.race = 8
        self.assertTrue(self.show(.15))
        self.assertEqual(self.g.poses[ME].stem, 'ms2')
    def test_galka_close_contact_stays_ahead_of_palms_and_inside_hitbox(self):
        self.g.me.race = 8
        self.g.mob.y, self.g.mob.hitbox_size = 0, 1
        self.receive(0, snapshot(1))
        for distance in (.5, .6, .7, .8, 1.1, 1.3, 1.6, 9):
            with self.subTest(distance=distance):
                self.g.mob.x = distance
                self.g.projections = self.lua.table()
                self.assertTrue(self.show(.35))
                origin, contact = self.g.projections[1][1], self.g.projections[2][1]
                self.assertGreaterEqual(contact - origin, .15 - 1e-6)
                self.assertLessEqual(abs(contact - distance), self.g.mob.hitbox_size)
                if distance >= 1.6:
                    self.assertAlmostEqual(contact, distance - .14)
        # The target is now too small to contain a forward strike.
        self.g.mob.x, self.g.mob.hitbox_size = .6, .3
        self.g.projections = self.lua.table()
        self.assertFalse(self.show(.45))
        self.assertEqual(len(self.g.projections), 0)

    def test_model_pose_and_palm_origin_for_caster_and_observer(self):
        self.g.render, self.g.low_load = "d3d11", True
        # Expected midpoint between the model's right and left palms, in
        # forward/height/right. Tarutaru male and female share motion data.
        expected = {
            1: ("ms2", .607, 1.2475, .049),
            2: ("ms2", .5365, 1.3495, -.0395),
            3: ("ma0", .523, 1.534, -.0015),
            4: ("ms2", .519, 1.4735, .003),
            5: ("ms2", .278, .4925, .016),
            6: ("ms2", .278, .4925, .016),
            7: ("ms2", .2545, 1.322, -.0195),
            8: ("ms2", 1.153, 1.8045, -.0365),
        }
        for actor, entity in ((ME, self.g.me), (ALLY, self.g.ally)):
            for model, (hold, forward, height, right) in expected.items():
                with self.subTest(model=model, actor=actor):
                    self.fx.reset()
                    entity.race, entity.heading = model, 0
                    self.g.intro = True
                    self.receive(0, snapshot(1, caster=actor))
                    self.show(.01)
                    if hold == 'ms2':
                        self.assertEqual(self.g.poses[actor].stem, 'ms1')
                        self.show(.90)
                    self.assertEqual(self.g.poses[actor].stem, hold)
                    self.assertTrue(self.g.poses[actor].loop)
                    self.g.projections = self.lua.table()
                    self.assertTrue(self.show(1.2))
                    origin = self.g.projections[1]
                    self.assertAlmostEqual(origin[1], entity.x + forward)
                    self.assertAlmostEqual(origin[2], entity.y - right)
                    self.assertAlmostEqual(origin[3], entity.z - height)
                    self.assertIsNone(self.g.poses[ALLY if actor == ME else ME])
                    self.receive(1.3, snapshot(2, caster=actor, phase=0, target=0))
                    self.assertIsNone(self.g.poses[actor])

    def test_reach_hands_off_before_expiry_on_slow_background_frame(self):
        for model in (1, 2):
            self.fx.reset()
            self.g.me.race, self.g.intro = model, True
            self.receive(0, snapshot(1))
            self.show(.01)
            pose = self.g.poses[ME]
            pose.frame = pose.frames - 1 - .12 * 30 * pose.rate * pose.speed
            self.show(.83)  # the next 8 FPS frame would miss the one-shot
            self.assertEqual(self.g.poses[ME].stem, 'ms2')

    def test_delayed_actor_model_and_non_pc_model(self):
        self.g.me.race = 0
        self.receive(0, snapshot(7))
        self.show(.01)
        self.assertEqual(self.g.plays, 0)
        self.g.me.race, self.g.busy = 8, True
        self.show(.2)
        self.assertEqual(self.g.plays, 0)
        self.g.busy = False
        self.show(.4)
        self.assertIsNotNone(self.g.poses[ME])
        self.g.me.race = 2
        self.show(.5)
        self.assertIsNone(self.g.poses[ME])
        self.assertEqual(self.g.plays, 1)

    def test_manual_preview_has_an_isolated_target_and_releases_the_actor(self):
        self.g.addon = self.lua.table(path=str(MODULE.parent.parent))
        self.lua.execute("""
            handlers, messages = {}, {}
            vana.events={on=function(name,f) handlers[name]=f end}
            vana.log=function(s) table.insert(messages,s) end
        """)
        self.lua.execute((ROOT / 'tests/qa_torrent_preview.lua').read_bytes())
        self.assertTrue(self.g.handlers.command(self.lua.table(command='/qatorrent')))
        self.g.quads = self.g.rings = 0
        for t in (.01, 1.5, 2, 3.5, 4, 5.5):
            self.g.now = t
            self.g.handlers.present()
        self.assertGreater(self.g.quads, 0)
        self.assertIn('motion ms2', self.g.messages[4])
        self.assertIsNone(self.g.vana.game.entity(65534))
        for _ in range(2):
            self.assertTrue(self.g.handlers.command(self.lua.table(command=' /QATORRENT ')))
            self.g.handlers.present()
            self.g.now += 1.4
            self.g.handlers.present()
            self.assertIn('tick 0 motion ms2', self.g.messages[len(self.g.messages)])
        self.g.now += 6.1
        self.g.handlers.present()
        self.assertIsNone(self.g.poses[ME])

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

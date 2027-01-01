"""Replay named peer announcements through the packaged VanaCore entry point."""
from pathlib import Path
import struct
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None

ROOT = Path(__file__).resolve().parents[1]
PAYLOAD = ROOT / "channels/testing/payload"
CORE = PAYLOAD / "addons/vanacore/soulspire_core"
BASE = ROOT / "addons/vanacore/soulspire_core"


def announcement(actor=22, name="Rin", job=1, branch=2, key="war_dps", magic=b"OXSI"):
    frame = struct.pack("<4x4sBBIIBBBB", magic, 1, int(bool(branch)), actor, actor,
                        job, branch, len(name), len(key)) + (name + key).encode()
    return frame + bytes(-len(frame) % 4)


@unittest.skipUnless(LuaRuntime, "LuaJIT via lupa required")
class PeerActionNames(unittest.TestCase):
    def setUp(self):
        self.lua = LuaRuntime(encoding="latin1")
        self.g = self.lua.globals()
        self.g.core, self.g.base = CORE.as_posix(), BASE.as_posix()
        self.lua.execute("""
            package.path = core .. '/?.lua;' .. base .. '/?.lua;' .. base .. '/crystalsocket/?.lua;' .. package.path
            package.loaded['windower.res.weapon_skills'] = {
                [80]={en='Shield Break'}, [112]={en='Double Thrust'}, [128]={en='Blade: Rin'},
            }
            package.loaded['windower.res.job_abilities'] = {
                [36]={en='Focus'}, [201]={en='Quickstep'}, [66]={en='Jump'}, [67]={en='High Jump'},
                [61]={en='Call Wyvern'}, [59]={en='Sharpshot'}, [76]={en='Trick Attack'},
                [233]={en='Sublimation'}, [39]={en='Boost'},
            }
            addon = {path=core}
            now, enabled, handlers = 10, true, {}
            entities = {[1]={id=1,name='Viewer'}, [22]={id=22,name='Rin',is_pc=true}, [23]={id=23,name='Lin',is_pc=true}}
            vana = {
                time = {clock=function() return now end},
                events = {on=function(key, fn)
                    handlers[key] = handlers[key] or {}
                    table.insert(handlers[key], fn)
                end},
                imgui = {GetIO=function() return {} end},
                game = {
                    world=function() return {} end,
                    self=function() return 1 end,
                    entity_by_id=function(id) return entities[id] end,
                },
                soulspire = {
                    enabled=function() return enabled end,
                    identity=function() return {known=false} end,
                    lookup_action=function() error('used viewer menu') end,
                    decide_visibility=function() error('used viewer unlocks') end,
                }
            }
            function emit(key, event)
                for _,fn in ipairs(assert(handlers[key])) do assert(not fn(event)) end
                return event.message_modified
            end
            dofile(core .. '/soulspire_core.lua')
            emit('load', {})
        """)

    def packet(self, data, packet_id=0x1FC, **flags):
        event = self.lua.table(id=packet_id, data=data, size=len(data), **flags)
        self.g.emit('packet_in', event)

    def check_line(self, text, expected=None, mode=121, **flags):
        event = self.lua.table(message_modified=text, mode=mode, **flags)
        self.assertEqual(self.g.emit("text_in", event), expected or text)

    def test_shared_ws_and_ja_carriers_and_formatting(self):
        self.packet(announcement())
        self.packet(announcement(23, "Lin", 1, 1, "war_support", b"SSSI"))
        self.packet(struct.pack("<4x4sBBBBI", b"SSSI", 1, 1, 2, 75, 22))
        self.check_line("Rin readies Shield Break.", "Rin readies Hew and Haul.")
        self.check_line("Lin uses Shield Break.", "Lin uses Bellwether.")
        self.packet(announcement(job=3, branch=3, key="whm_support"))
        self.packet(announcement(23, "Lin", 2, 1, "mnk_tank"))
        self.check_line("Rin uses Shield Break.")
        prefix, tail = "\x7f\xfcRin\x7f\xfb uses \x1e\x03", "\x1e\x01 on Lin.\nNo effect on Focus."
        self.check_line(prefix + "Focus" + tail, prefix + "Absolve" + tail, 0x365)
        self.check_line("Lin uses Focus.", "Lin uses Read the Wind.")
        self.packet(announcement(job=19, branch=3, key="dnc_tank"))
        self.check_line("Rin uses Quickstep.", "Rin uses Silken Sway.")

    def test_testing_dat_name_and_ambiguous_peers(self):
        self.packet(announcement(job=19, branch=2, key="dnc_dps"))
        self.check_line("Rin uses Terpsichore's Halo.", "Rin uses Terpsichore Halo.")
        self.packet(announcement())
        self.packet(announcement(23, "Rin", 1, 1, "war_support"))
        self.check_line("Rin uses Shield Break.")
        self.packet(announcement(23, "Rin", 1, 0, ""))
        self.check_line("Rin uses Shield Break.", "Rin uses Hew and Haul.")

    def test_expiry_revocation_zone_and_entity_checks(self):
        msg = 'Rin uses Shield Break.'
        self.check_line(msg)
        self.packet(announcement())
        self.g.now = 131
        self.check_line(msg)
        self.packet(announcement())
        self.g.entities[22].is_npc = True
        self.check_line(msg)
        self.g.entities[22].is_npc = False
        self.g.entities[22].name = 'Other'
        self.check_line(msg)
        self.g.entities[22].name = 'Rin'
        self.check_line(msg, 'Rin uses Hew and Haul.')
        self.packet(announcement(branch=0, key=""))
        self.check_line(msg)
        for zone in (0x00A, 0x00B):
            self.packet(announcement())
            self.check_line(msg, 'Rin uses Hew and Haul.')
            self.packet(bytes(8), zone)
            self.check_line(msg)

    def test_reject_bad_frames_and_non_action_lines(self):
        msg = 'Rin uses Shield Break.'
        frame = announcement()
        for bad in (frame[:-1], frame[:-1]+b'x', frame[:14]+bytes(4)+frame[18:],
                    frame[:8]+b'\x02'+frame[9:], announcement(key="war_support"),
                    announcement(magic=b'XXXX')):
            self.packet(bad)
            self.check_line(msg)
        for flag in ('injected', 'blocked'):
            self.packet(frame, **{flag: True})
            self.check_line(msg)
        self.packet(frame)
        for flags in ({'injected': True}, {'blocked': True}, {'mode': 13}, {'mode': 214}):
            self.check_line(msg, **flags)
        for line in ('OtherRin uses Shield Break.', 'Rabbit uses Shield Break on Rin.',
                     'Rin says Rin uses Shield Break.', 'Rin uses Shield Break II.',
                     'You use Shield Break.', 'Rin casts Shield Break.'):
            self.check_line(line)
        self.g.enabled = False
        self.check_line(msg)

    def test_drachenward_form_comes_from_peer(self):
        self.packet(announcement(job=14, branch=2, key="drg_tank"))
        self.g.entities[22].models = self.lua.table_from([0])
        self.check_line('Rin uses Double Thrust.')
        self.check_line('Rin uses High Jump.')
        self.g.entities[22].models[1] = 257
        self.check_line('Rin uses Double Thrust.', 'Rin uses Sky Challenge.')
        self.check_line('Rin uses High Jump.\nCrab takes 12 points of damage.',
                        'Rin uses Skybreaker.\nCrab takes 12 points of damage.')
        self.check_line('Rin uses Call Wyvern.')
        self.g.entities[22].models[1] = 2383
        self.check_line('Rin uses Double Thrust.', 'Rin uses Dominion Roar.')
        self.check_line('Rin uses Jump.', 'Rin uses Horrid Roar.')
        self.check_line('Rin uses Call Wyvern.')
        # 0183 sends a literal pre-swap announcement alongside the new look.
        swap = struct.pack('<4xB3x15s', 6, b'Rin') + b'Rin uses High Jump.'
        swap += bytes(-len(swap) % 4)
        self.packet(swap, 0x017)
        self.packet(announcement(job=14, branch=2, key="drg_tank"))
        self.check_line('Rin uses High Jump.')
        self.check_line('Rin uses High Jump.', 'Rin uses Rending Maw.')
        self.check_line('Rin uses Skycall.')
        self.packet(swap, 0x017, injected=True)
        self.check_line('Rin uses High Jump.', 'Rin uses Rending Maw.')
        self.packet(swap, 0x017)
        self.g.now += 3
        self.check_line('Rin uses High Jump.', 'Rin uses Rending Maw.')

    def test_party_level_checks_for_shared_actions(self):
        self.lua.execute("""
            member = {active=true, id=22}
            vana.game.party = function() return {members={member}} end
        """)
        for job, branch, key, level, retail, label in (
            (11, 1, "rng_dps", 50, "Sharpshot", "Deep Sight"),
            (6, 2, "thf_dps", 40, "Trick Attack", "Play Dirty"),
            (20, 3, "sch_support", 50, "Sublimation", "Index Pages"),
            (3, 3, "whm_support", 30, "Boost", "Mass Absolution"),
        ):
            self.packet(announcement(job=job, branch=branch, key=key))
            self.g.member.main_job = job
            self.g.member.main_job_level = level - 1
            self.check_line(f'Rin uses {retail}.')
            self.g.member.main_job_level = level
            self.check_line(f'Rin uses {retail}.', f'Rin uses {label}.')

    def test_zone_coalescing_and_logout(self):
        msg, custom = 'Rin uses Shield Break.', 'Rin uses Hew and Haul.'
        self.g.now += 3
        self.packet(bytes(8), 0x00A)
        self.packet(announcement())
        self.packet(bytes(8), 0x00A)
        self.packet(bytes(8), 0x00B, injected=True)
        self.packet(bytes(8), 0x00B, blocked=True)
        self.check_line(msg, custom)
        self.packet(bytes(8), 0x00B)
        self.packet(announcement())
        self.packet(bytes(8), 0x00A)
        self.check_line(msg)
        self.packet(announcement())
        self.check_line(msg, custom)
        self.g.emit('logout', self.lua.table())
        self.check_line(msg)
        self.packet(bytes(8), 0x00A)
        self.packet(announcement())
        self.check_line(msg, custom)
        self.g.emit('unload', self.lua.table())
        self.check_line(msg)

    def test_cache_capacity_malformed_refresh_and_revocation(self):
        for i in range(129):
            self.g.now += 1 / 10
            self.g.entities[i+200] = self.lua.table(id=i+200, name=f'Peer{i}', is_pc=True)
            self.packet(announcement(i+200, f'Peer{i}'))
        self.check_line('Peer0 uses Shield Break.')
        raw = announcement(328, 'Peer128')
        for invalid in (raw[:9]+bytes(1)+raw[10:], raw+b'x', raw[:4]+b'XXXX'+raw[8:]):
            self.packet(invalid)
            self.check_line('Peer128 uses Shield Break.', 'Peer128 uses Hew and Haul.')
        self.packet(announcement(328, 'Peer128', key='war_support'))
        self.check_line('Peer128 uses Shield Break.')

    def test_legacy_key_line_break_and_viewer_coexistence(self):
        self.lua.execute("""
            local api = vana.soulspire
            api.identity = function() return {known=true, job=1, branch=1} end
            api.lookup_action = function(kind,id)
                if kind==3 and id==80 then return {name='Bellwether'} end
            end
            api.decide_visibility = function() return 'show' end
        """)
        self.packet(announcement(job=13, branch=1, key='shinobi'))
        self.check_line('Rin uses Blade: Rin.')
        self.packet(announcement(job=13, branch=1, key='nin_dps'))
        self.check_line('Rin uses Blade: Rin\x07Crab takes damage.',
                        'Rin uses Mirror Fang\x07Crab takes damage.')
        self.packet(announcement())
        self.check_line('Rin uses Shield Break.', 'Rin uses Hew and Haul.')
        self.check_line('Viewer uses Shield Break.', 'Viewer uses Bellwether.')
        macro = self.lua.table(message_modified='/ws "Bellwether" <t>')
        self.assertEqual(self.g.emit('text_out', macro), '/ws "Shield Break" <t>')

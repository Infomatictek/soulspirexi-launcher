import hashlib
import json
import math
from pathlib import Path
import struct
import unittest

REPO = Path(__file__).resolve().parents[1]
PAYLOAD = REPO / "channels/testing/payload"
CORE = "addons/vanacore/soulspire_core/core/spellfletcher.lua"
BANK = "dat-overlay/ROM/68/114.DAT"


class SpellfletcherReady(unittest.TestCase):
    def test_only_upper_body_loops(self):
        data = (PAYLOAD / BANK).read_bytes()
        self.assertEqual(data[:4], b"zf2_")
        name, header = struct.unpack_from("<4sI", data, 32)
        self.assertEqual((name, header & 127), (b"zfr1", 43))
        end = 32 + ((header >> 7) & 0x7ffff) * 16
        self.assertEqual(data[end:], struct.pack("<4sI8x", b"end", 128))
        rows, frames, rate = struct.unpack_from("<HHf", data, 50)
        self.assertEqual((rows, frames, rate), (71, 73, 1))
        moving = set()
        for i in range(rows):
            pos = 58 + 84 * i
            joint, = struct.unpack_from("<i", data, pos)
            self.assertEqual(joint, i + 26)
            pos += 4
            for width in (4, 3, 3):
                for off in struct.unpack_from(f"<{width}i", data, pos):
                    if not off:
                        continue
                    self.assertGreaterEqual(off * 4, 84 * rows)
                    self.assertLessEqual(58 + (off + frames) * 4, end)
                    values = struct.unpack_from(f"<{frames}f", data, 58 + 4 * off)
                    self.assertTrue(all(map(math.isfinite, values)))
                    self.assertAlmostEqual(values[0], values[-1], places=5)
                    if max(values) - min(values) > .0001:
                        moving.add(joint)
                pos += 8 * width
        self.assertTrue({28, 45, 47, 60, 62} <= moving)
        policy = json.loads((REPO / "channels/payload-policy.json").read_bytes())["testingOverrides"]
        for path in (BANK, CORE):
            self.assertEqual(policy[path]["kind"], "testing_only")
            self.assertFalse(policy[path]["promoteToBaseOnStableRelease"])

    def test_ready_transitions(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("Needs LuaJIT via lupa")
        LuaRuntime().execute((REPO / "tests/spellfletcher_ready.lua").read_bytes(),
                             (PAYLOAD / CORE).read_bytes())

    def test_scroll_guide_matches_action_catalog_and_cache(self):
        root = (PAYLOAD / CORE).parents[1]
        manifest = json.loads((root / "cache/manifest.json").read_bytes())
        packages = manifest["packages"]
        for key in ("abilities", "souls"):
            data = (root / "cache" / packages[key]["file"]).read_bytes()
            self.assertEqual(json.loads(data)["registryHash"], manifest["registryHash"])
            self.assertEqual(hashlib.sha256(data).hexdigest(), packages[key]["sha256"])
            self.assertEqual(len(data), packages[key]["size"])
        rows = [line.split("\t") for line in (root / "data/soul_actions.tsv").read_text(
            encoding="utf-8").splitlines() if line.startswith("rng_support\tability\t")]
        actions = {int(row[2]): tuple(row[3:5]) for row in rows}
        self.assertEqual(set(actions), {569, 570, 571})
        abilities = json.loads((root / "cache/abilities.json").read_bytes())["entries"]
        guide = next(row for row in json.loads((root / "cache/souls.json").read_bytes())["souls"]
                     if row["id"] == "rng_support")
        self.assertIn("Equipment", " ".join(guide["highlights"]))
        self.assertNotIn("!fletch", " ".join(guide["highlights"]))
        self.assertEqual(set(guide["abilityIds"]), {f"rng_support_ability_{key}" for key in actions})
        matched = [a for a in abilities if a["id"] in guide["abilityIds"]]
        self.assertEqual(len(matched), 3)
        for row in matched:
            self.assertEqual(row["unlockLevel"], 10)
            self.assertEqual(row["recast"], "16s" if row["actionId"] == 569 else "1s")
            self.assertEqual((row["name"], row["description"]), actions[row["actionId"]])
            self.assertIn("scroll", row["description"].lower())
        reader = (root / "data/soul_guides.lua").read_text(encoding="utf-8")
        section = reader.split('key = "rng_support"', 1)[1].split('} },', 1)[0]
        self.assertNotIn("!fletch", section)
        self.assertIn("180 seconds", section)
        for page in ("Cure", "Regen", "Refresh", "Erase", "Protect", "Shell", "Stoneskin", "Haste"):
            self.assertIn(page + " / ", section)

    def test_scroll_hud_tracks_mark_separately_from_equipment(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("Needs LuaJIT via lupa")
        root = (PAYLOAD / CORE).parents[1]
        lua = LuaRuntime()
        lua.globals().root = root.as_posix()
        lua.execute("""
            package.path = root .. '/?.lua;' .. package.path
            local bridge = dofile(root .. '/core/soulhud_bridge.lua').new()
            local build = dofile(root .. '/soulhud/soulhud_layout.lua').build
            local key = 'rng_support'
            local function update(kv)
                local packet = string.rep(' ', 4) .. 'OXHD' .. string.char(1, 1, 11, #key, #kv, 0, 0, 0) .. key .. kv
                assert(bridge:handle_packet_in(0x1FC, packet))
                return build(bridge.state.soul_key, bridge.state.kv)
            end

            local live = 'element=6;arrow_cd=12;mark_element=6;mark_rem=8;echo=Party heal;'
            local hud = update(live .. 'page=Cure;focus=Seal;seal=0')
            assert(hud.pips.right == 'WATER  ARROW 12s' and hud.pips.glow)
            assert(hud.bar.label == 'Water / Party heal' and hud.bar.cur == 8 and hud.bar.max == 14)
            assert(#hud.sight == 1 and hud.sight[1].text == 'Cure scroll  /  Seal empty')
            hud = update(live .. 'page=Cure;focus=Seal;seal=1')
            assert(hud.sight[1].text == 'Cure scroll  /  Seal ready' and hud.sight[1].tone == 'active')
            assert(hud.sight[1].detail:find('physical Archery'))
            hud = update(live .. 'page=Cure;focus=;seal=0;proc=Lune +18')
            assert(hud.sight[1].text == 'Cure  /  Lune +18' and hud.sight[1].detail:find('focus in Sub'))
            hud = update(live .. 'page=Cure;focus=;seal=0')
            assert(hud.sight[1].text == 'Cure scroll')

            hud = update('element=2;arrow_cd=8;mark_element=6;mark_rem=4;echo=Party heal;page=Blizzard;focus=Lens;seal=0')
            assert(hud.pips.right == 'ICE  ARROW 8s' and hud.bar.label == 'Water / Party heal')
            assert(hud.sight[1].text == 'Blizzard scroll  /  Lens')
            hud = update('element=5;mark_element=5;mark_rem=9;echo=MP burst;page=Shell;focus=Fork')
            assert(hud.bar.label == 'Lightning / MP burst')
            hud = update('element=2;arrow_cd=7;mark_element=2;mark_rem=3;echo=;page=Blizzard;focus=Lens;seal=0')
            assert(hud.bar.label == 'Ice Mark' and hud.pips.glow)
            hud = update('element=1;arrow_cd=4;mark_rem=0;echo=Party heal;page=Fire;focus=Fork;seal=0')
            assert(hud.bar.label == 'Attunement Arrow' and hud.bar.cur == 4 and hud.bar.max == 16)
            assert(hud.sight[1].text == 'Fire scroll  /  Fork')

            hud = update('element=5;mark_rem=0;page=;focus=;seal=0;echo=')
            assert(not hud.sight and hud.pips.right == 'LIGHTNING  ARROW READY' and hud.bar.idle == 'Ready')
            hud = update('element=3;mark_element=4;mark_rem=9;arrow_cd=10')
            assert(not hud.sight and hud.pips.right == 'WIND  ARROW 10s' and hud.bar.label == 'Earth Mark')
        """)

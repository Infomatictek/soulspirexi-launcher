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

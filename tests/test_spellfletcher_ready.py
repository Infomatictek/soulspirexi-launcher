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
    def clip(self, data, start, stem, count):
        name, header = struct.unpack_from("<4sI", data, start)
        self.assertEqual((name.decode(), header & 127), (stem, 43))
        end = start + ((header >> 7) & 0x7ffff) * 16
        rows, frames, rate = struct.unpack_from("<HHf", data, start + 18)
        self.assertEqual((rows, frames, rate), (71, count, 1))
        base, tracks = start + 26, {}
        for i in range(rows):
            pos = base + 84 * i
            joint, = struct.unpack_from("<i", data, pos)
            self.assertEqual(joint, i + 26)
            pos += 4
            tracks[joint] = []
            for width in (4, 3, 3):
                offsets = struct.unpack_from(f"<{width}i", data, pos)
                constants = struct.unpack_from(f"<{width}f", data, pos + 4 * width)
                for off, const in zip(offsets, constants):
                    if off:
                        self.assertGreaterEqual(off * 4, 84 * rows)
                        self.assertLessEqual(base + (off + frames) * 4, end)
                        values = struct.unpack_from(f"<{frames}f", data, base + 4 * off)
                    else:
                        values = (const,) * frames
                    self.assertTrue(all(map(math.isfinite, values)))
                    if stem in ("zfr1", "zfh1"):
                        self.assertAlmostEqual(values[0], values[-1], places=5)
                    tracks[joint].append(values)
                pos += 8 * width
        # A bind-pose grip is near the feet. No scale-to-zero at either end.
        self.assertLess(max(tracks[78][5]), -.65)
        for axis in tracks[78][7:]:
            for value in axis:
                self.assertAlmostEqual(value, .9, places=5)
        self.assertTrue(any(max(a) - min(a) > .0001 for a in tracks[78][4:7]))
        return end, tracks

    def test_continuous_upper_body(self):
        data = (PAYLOAD / BANK).read_bytes()
        self.assertEqual(data[:4], b"zf2_")
        start, clips = 32, {}
        for stem, count in (("zfr1", 73), ("zfd1", 53), ("zfh1", 43), ("zfs1", 36)):
            start, clips[stem] = self.clip(data, start, stem, count)
        self.assertEqual(data[start:], struct.pack("<4sI8x", b"end", 128))
        for before, after in (("zfr1", "zfd1"), ("zfd1", "zfh1"),
                              ("zfh1", "zfs1"), ("zfs1", "zfr1")):
            for j in range(26, 97):
                for a, b in zip(clips[before][j], clips[after][j]):
                    self.assertAlmostEqual(a[-1], b[0], places=5, msg=(before, after, j))
        self.assertGreater(abs(clips["zfd1"][80][5][-1] - clips["zfd1"][80][5][0]), .35)
        self.assertGreater(max(abs(v) for v in clips["zfd1"][81][0]), .1)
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

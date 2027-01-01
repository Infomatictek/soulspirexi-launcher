import json
import os
from pathlib import Path
import re
import struct
import unittest
import wave

REPO = Path(__file__).resolve().parents[1]
PAYLOAD = REPO / "channels/testing/payload"
CORE = PAYLOAD / "addons/vanacore/soulspire_core"
BANK = "dat-overlay/ROM/68/113.DAT"


class Combat(unittest.TestCase):
    def assert_drawn_spear(self, data, start, frames, throw):
        # The Bronze Spear's info record binds reference 118 (joint 76)
        # directly to the right palm when drawn. Decode its child in that
        # space, independent of Studio's unconstrained skeleton evaluation.
        rows = struct.unpack_from("<H", data, start + 2)[0]
        for row in range(rows):
            pos = start + 10 + row * 84
            if struct.unpack_from("<i", data, pos)[0] != 77:
                continue
            pos += 4
            channels = []
            for width in (4, 3, 3):
                indices = struct.unpack_from(f"<{width}i", data, pos)
                constants = struct.unpack_from(f"<{width}f", data, pos + width * 4)
                for off, value in zip(indices, constants):
                    self.assertGreaterEqual(off, 0)
                    channels.append(struct.unpack_from(f"<{frames}f", data, start + 10 + off * 4)
                                    if off else (value,) * frames)
                pos += width * 8
            for frame, (x, y, z, w, tx, ty, tz, sx, sy, sz) in enumerate(zip(*channels)):
                # Grip at 27% from the butt on the right-hand spear shaft.
                rear = (1.13749 - .27 * (1.13749 + 1.05956)) * sz
                axis = (2*(x*z + w*y), 2*(y*z - w*x), 1 - 2*(x*x + y*y))
                if throw and 22 < frame < 39:
                    # Exactly one throw. No visible reverse flight on reset.
                    self.assertAlmostEqual(sx, sy, places=5)
                    self.assertAlmostEqual(sy, sz, places=5)
                    self.assertGreater(sz, 0)
                    self.assertLessEqual(sz, .90001)
                    if 31 <= frame <= 36:
                        self.assertLess(sz, .001)
                    if frame == 28:
                        self.assertGreater(tx*tx+ty*ty+tz*tz, 6)
                    if frame < 32:
                        continue
                    for t, v in zip((tx, ty, tz), axis):
                        self.assertLess(abs(t + rear * v), 1e-5)
                    continue
                for t, v in zip((tx, ty, tz), axis):
                    self.assertLess(abs(t + rear * v), 1e-5, "Spear misses the drawn hand")
                for scale in (sx, sy, sz):
                    self.assertAlmostEqual(scale, .9, places=5)
            return 1
        return 0

    def test_spartan_hume_f(self):
        clips = re.findall(r"stem='(zs[a-w])',frames=(\d+)", (CORE / "spartan/clips.lua").read_text())
        self.assertEqual([stem for stem, _ in clips], ['zs'+chr(97+i) for i in range(23)])
        self.assertEqual([int(n) for _, n in clips[-5:]], [21]*4+[52])
        data = (PAYLOAD / BANK).read_bytes()
        self.assertEqual(data[:4], b"zs2_")
        pos = 32
        for i, (stem, frames) in enumerate(clips):
            mounts = 0
            carry = stem in {"zsj", "zss", "zst", "zsu", "zsv"}
            for layer in ([1] if carry else range(3)):
                name, n = struct.unpack_from("<4sI", data, pos)
                self.assertEqual((name, n & 127), ((stem + str(layer)).encode(), 43))
                self.assertEqual(struct.unpack_from("<H", data, pos + 20)[0], int(frames))
                if carry:
                    # Native Hume female layers 0 and 2 own the root, waist
                    # and legs. Even constant keys there override the gait.
                    rows = struct.unpack_from("<H", data, pos + 18)[0]
                    self.assertEqual(rows, 71)
                    self.assertEqual([struct.unpack_from("<i", data, pos + 26 + row * 84)[0]
                                      for row in range(rows)], list(range(26, 97)))
                    # Measure the actual lumbar and chest rotation keys.
                    for joint in (27, 28):
                        base = pos + 26 + (joint-26)*84 + 4
                        offsets = struct.unpack_from("<4i", data, base)
                        const = struct.unpack_from("<4f", data, base+16)
                        keys = list(zip(*(struct.unpack_from(f"<{frames}f", data, pos+26+4*off)
                                          if off else (v,)*int(frames) for off,v in zip(offsets,const))))
                        def distance(a,b):
                            return sum((x-y)**2 for x,y in zip(a,b))**.5
                        self.assertLess(distance(keys[0],keys[-1]),1e-5)
                        self.assertGreater(max(distance(keys[0],k) for k in keys),.015)
                        self.assertLess(max(distance(a,b) for a,b in zip(keys,keys[1:])),.05)
                mounts += self.assert_drawn_spear(data, pos + 16, int(frames), stem == 'zsw')
                pos += (n >> 7) * 16
            self.assertEqual(mounts, 1)
            if i < 8:
                with wave.open(str(CORE / "spartan" / (stem + ".wav"))) as src:
                    self.assertEqual(src.getparams()[:3], (1, 2, 48000))
                    self.assertGreater(src.getnframes(), (int(frames)-1) * 1600)
        self.assertEqual(data[pos:], struct.pack("<4sI8x", b"end", 128))
        policy = json.loads((REPO/"channels/payload-policy.json").read_bytes())["testingOverrides"]
        paths = {k for k, v in policy.items() if v["category"] == "spartan_combat"}
        self.assertIn(BANK, paths)
        self.assertEqual(len(paths), 12)
        self.assertIn("addons/vanacore/soulspire_core/spartan/brace.wav", paths)
        self.assertTrue(all(not policy[k]["promoteToBaseOnStableRelease"] for k in paths))
        self.assertFalse(paths.intersection(r["sourcePath"] for r in json.loads((REPO/"manifest.json").read_bytes())["files"]))

    def test_spartan_dispatch(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("Needs LuaJIT via lupa")
        prev = os.getcwd()
        try:
            os.chdir(REPO)
            for observe in (True, False):
                with self.subTest(queue_reader=observe):
                    LuaRuntime().execute((REPO/"tests/spartan_combat.lua").read_text(), observe)
        finally:
            os.chdir(prev)

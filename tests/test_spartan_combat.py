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
    def test_spartan_hume_f(self):
        clips = re.findall(r"stem='(zs[a-r])',frames=(\d+)", (CORE / "spartan/clips.lua").read_text())
        self.assertEqual(len(set(x[0] for x in clips)), 18)
        data = (PAYLOAD / BANK).read_bytes()
        self.assertEqual(data[:4], b"zs2_")
        pos = 32
        for i, (stem, frames) in enumerate(clips):
            for layer in range(3):
                name, n = struct.unpack_from("<4sI", data, pos)
                self.assertEqual((name, n & 127), ((stem + str(layer)).encode(), 43))
                self.assertEqual(struct.unpack_from("<H", data, pos + 20)[0], int(frames))
                pos += (n >> 7) * 16
            if i < 8:
                with wave.open(str(CORE / "spartan" / (stem + ".wav"))) as src:
                    self.assertEqual(src.getparams()[:3], (1, 2, 48000))
                    self.assertGreater(src.getnframes(), (int(frames)-1) * 1600)
        self.assertEqual(data[pos:], struct.pack("<4sI8x", b"end", 128))
        policy = json.loads((REPO/"channels/payload-policy.json").read_bytes())["testingOverrides"]
        paths = {k for k, v in policy.items() if v["category"] == "spartan_combat"}
        self.assertIn(BANK, paths)
        self.assertEqual(len(paths), 11)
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
            LuaRuntime().execute((REPO/"tests/spartan_combat.lua").read_text())
        finally:
            os.chdir(prev)

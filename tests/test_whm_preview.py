"""Testing channel WHM motion, native selection and audio integrity."""
import json
import re
import struct
import unittest
import wave
from pathlib import Path
import os

ROOT = Path(__file__).resolve().parents[1]
CHANNEL = ROOT / 'channels/testing'
PAYLOAD = CHANNEL / 'payload'
CORE = PAYLOAD / 'addons/vanacore/soulspire_core'
BANKS = (77, 78, 79, 80, 83, 84, 85)


class Preview(unittest.TestCase):
    def test_no_stable_overlap(self):
        stable = json.loads((ROOT / 'manifest.json').read_bytes())
        policy = json.loads((ROOT / 'channels/payload-policy.json').read_bytes())['testingOverrides']
        paths = {k for k, p in policy.items() if p['category'] == 'whm_motion_preview'}
        self.assertEqual(len(paths), 32)
        self.assertTrue(all(policy[k]['kind'] == 'testing_only' and
                            not policy[k]['promoteToBaseOnStableRelease'] for k in paths))
        self.assertFalse(paths.intersection(f['sourcePath'] for f in stable['files']))
        self.assertEqual({k for k in paths if k.endswith('.DAT')},
                         {f'dat-overlay/ROM/68/{n}.DAT' for n in BANKS})

    def test_bank_frames_layers_and_sound(self):
        clips = re.findall(r"stem='(qx[a-p])',frames=(\d+)",(CORE / 'whm/clips.lua').read_text())
        self.assertEqual(len(set(k for k, _ in clips)), 16)
        for rig, n in enumerate(BANKS, 1):
            data = (PAYLOAD / f'dat-overlay/ROM/68/{n}.DAT').read_bytes()
            self.assertEqual(data[:4], f'qw{rig}_'.encode())
            offset = 32
            for stem, frames in clips:
                for layer in range(3):
                    tag, size = struct.unpack_from('<4sI', data, offset)
                    self.assertEqual(tag, (stem + str(layer)).encode())
                    self.assertEqual(size & 127, 43)
                    self.assertEqual(struct.unpack_from('<H', data, offset + 20)[0], int(frames))
                    offset += (size >> 7) * 16
            self.assertEqual(data[offset:], struct.pack('<4sI8x', b'end', 128))
        for stem, _ in clips:
            with wave.open(str(CORE / 'whm' / (stem + '.wav')), 'rb') as f:
                self.assertEqual((f.getnchannels(), f.getsampwidth(), f.getframerate()), (1, 2, 48000))
                samples = [abs(x) for x, in struct.iter_unpack('<h', f.readframes(f.getnframes()))]
                self.assertTrue(1000 < max(samples) < 19000)

    def test_auditions(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest('LuaJIT via lupa required')
        previous = os.getcwd()
        try:
            os.chdir(ROOT)
            runtime = LuaRuntime()
            runtime.execute((ROOT/'tests/whm_preview.lua').read_text())
        finally:
            os.chdir(previous)

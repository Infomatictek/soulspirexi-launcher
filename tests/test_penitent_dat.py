"""Testing may append staff bonuses and replace the three Spellfletcher grip descriptions."""
import hashlib
import json
import struct
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DAT = 'dat-overlay/ROM/118/108.DAT'
DECODE = bytes(((n >> 5) | (n << 3)) & 255 for n in range(256))


class PenitentDatTest(unittest.TestCase):
    def test_only_staff_and_focus_descriptions_change(self):
        base = (ROOT / DAT).read_bytes()
        release = ROOT / 'channels/testing'
        manifest = json.loads((release / 'manifest.json').read_bytes())
        entry, = [f for f in manifest['files'] if f['targetPath'] == 'ROM/118/108.DAT']
        self.assertEqual(entry['sourcePath'], 'channels/testing/payload/' + DAT)
        updated = (ROOT / entry['sourcePath']).read_bytes()
        self.assertEqual(hashlib.sha256(updated).hexdigest(), entry['sha256'])
        self.assertEqual(len(updated), len(base))
        changes = {}
        focus = {}
        roles = {18798: ('Tuning Fork', '3%', 'full mark'), 18799: ('Lens', '10%', 'Halves'),
                 18800: ('Seal', '15%', 'physical')}
        for i in range(0, len(base), 0x1400):
            old = base[i:i + 0x1400]
            new = updated[i:i + 0x1400]
            if old == new:
                continue
            item = 16384 + i // 0x1400
            left, right = old.translate(DECODE), new.translate(DECODE)
            self.assertEqual(struct.unpack_from('<I', left)[0], item)
            desc = 0x3C + struct.unpack_from('<I', left, 0x60)[0] + 0x1C
            start = left.index(0, desc, 0x280)
            end = right.index(0, desc, 0x280)
            if item in roles:
                self.assertEqual(left[:desc], right[:desc])
                self.assertEqual(left[0x280:], right[0x280:])
                self.assertFalse(any(right[end:0x280]))
                text = right[desc:end].decode('ascii')
                self.assertTrue(text.startswith('Spellfletcher - '))
                self.assertIn('scroll in Ranged', text)
                self.assertNotRegex(text, r'Accuracy|Haste|Damage taken|damage limit')
                for word in roles[item]:
                    self.assertIn(word, text)
                self.assertTrue(all(len(line) <= 34 for line in text.splitlines()))
                focus[item] = text
                continue
            self.assertEqual(left[:start], right[:start])
            self.assertEqual(left[end:], right[end:])
            self.assertFalse(any(left[start:end]))
            self.assertLessEqual(right[desc:end].count(b'\n') + 1, 20)
            changes[item] = right[start:end].decode('ascii')
            self.assertRegex(changes[item], r'^\n\[Penitent Lv\.\d+\]\nPower \d+  Delay \d+  Range 13y\n')
            self.assertEqual(changes[item].count('[Penitent'), 1)
        # The signed staff-only payload remains valid until the paired release.
        if focus:
            self.assertEqual(set(focus), set(roles))
        self.assertEqual(len(changes), 129)
        self.assertIn('[Penitent Lv.10]\nPower 14  Delay 390  Range 13y\nWith Heavy Artillery', changes[17594])
        self.assertIn('Empower damage +2%', changes[17594])
        self.assertIn('With Rapid Fire', changes[17130])
        self.assertIn('Store TP +3', changes[17130])
        self.assertIn('With Magical Penetration', changes[17128])
        self.assertIn('Divine Magic skill +3', changes[17128])
        self.assertIn('Replaces native multi-hit', changes[17586])

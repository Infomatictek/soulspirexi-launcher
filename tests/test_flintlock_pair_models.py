import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from flintlock_pair import Gun, chunks, compose, table

ROM = ROOT / "dat-overlays" / "flintlock-akimbo-compact" / "ROM"


class FlintlockPairModels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.silver = Gun((ROM / "365/61.DAT").read_bytes())
        cls.death = Gun((ROM / "203/92.DAT").read_bytes())

    def test_both_orders_preserve_each_guns_shape_skin_and_muzzle(self):
        for main, sub in ((self.silver, self.death), (self.death, self.silver)):
            pair = Gun(compose(main, sub))
            hand = pair.parts[42, b"wep2"][16:]
            rigid, blended = struct.unpack("<HH", table(hand, 18))
            primary = main.parts[42, b"wep2"][16:]
            secondary = sub.parts[42, b"wep2"][16:]
            self.assertEqual(table(hand, 30)[:24*rigid], table(primary, 30)[:24*rigid])
            self.assertEqual(table(hand, 30)[24*rigid:], table(secondary, 30)[-56*blended:])
            self.assertEqual(pair.parts[42, b"wep8"], main.parts[42, b"wep8"])
            self.assertEqual(table(pair.parts[42, b"wep7"][16:], 30), table(sub.parts[42, b"wep7"][16:], 30))
            for name, gun in ((b"q3g1", main), (b"q3g2", sub)):
                self.assertEqual(pair.parts[5, name], gun.parts[5, name])
            textures = {raw[17:33]: raw[33:] for k, _, raw in pair.rows if k == 32}
            for gun in (main, sub):
                raw = next(raw for k, _, raw in gun.rows if k == 32)
                self.assertTrue(any(b"\x00\x80"+key in table(hand, 6) and data == raw[33:]
                                    for key, data in textures.items()))

    def test_empty_hand_has_no_gun_or_muzzle_flash(self):
        for main, sub, empty, holster, flash in ((self.silver, None, 1, b"wep7", b"q3f2"),
                                                 (None, self.death, 0, b"wep8", b"q3f1")):
            parts = {(k,n):r for k,n,r in chunks(compose(main, sub))}
            self.assertEqual(struct.unpack("<HH", table(parts[42,b"wep2"][16:],18))[empty], 0)
            self.assertNotIn((42, holster), parts)
            self.assertNotIn(b"q3g", parts[7, flash])

    def test_identical_models_and_incompatible_rigs(self):
        self.assertEqual(compose(self.silver, self.silver), (ROM / "365/61.DAT").read_bytes())
        with self.assertRaisesRegex(ValueError, "different race"):
            compose(self.silver, Gun((ROM / "137/36.DAT").read_bytes()))

"""Verify the name sent by the English Magic menu, independently of its displayed label."""
import json
from pathlib import Path
import struct
import unittest

ROOT = Path(__file__).resolve().parents[1]
TESTING = ROOT / "channels/testing"
BOOKS = TESTING / "payload/addons/vanacore/soulspire_core/data/soul-dynamic-spellbooks.json"


class ThornveilSpellTextTests(unittest.TestCase):
    def test_cast_names_and_help_in_the_packaged_tables(self):
        books = json.loads(BOOKS.read_text(encoding="utf-8"))["spellbooks"]
        book = next(b for b in books if b["canonicalKey"] == "crimsonduelist")
        spells = {s["spellId"]: s for s in book["spells"]}
        self.assertEqual(spells[625]["name"], "Briar Mantle")
        manifest = json.loads((TESTING / "manifest.json").read_text(encoding="utf-8"))
        files = {e["targetPath"]: e["sourcePath"] for e in manifest["files"]}
        # These are the only Thornveil slots with unused English resources.
        # Existing Blue Magic and elemental spell names are shared by other jobs.
        slots = {625, 627, 630, 635, 639, 649, 676, 691, 754, 755}
        for table, field, placeholder in [(73, "name", b"."), (75, "description", b"a line help text")]:
            target = f"ROM/181/{table}.DAT"
            base = (ROOT / "dat-overlay" / target).read_bytes()
            actual = (ROOT / files[target]).read_bytes()
            header, _, stride, _, count = struct.unpack_from("<5I", base, 24)
            expected = bytearray(base)
            self.assertEqual(count, 1024)
            for sid in sorted(slots):
                start = header + sid * stride
                end = start + stride
                text = start + struct.unpack_from("<I", base, start + 4)[0] + 28
                value = spells[sid][field].encode("ascii")
                self.assertEqual(base[text:end].split(b"\0", 1)[0], placeholder, sid)
                self.assertLess(len(value), end - text)
                self.assertEqual(actual[text:end].split(b"\0", 1)[0], value, sid)
                expected[text:end] = value.ljust(end - text, b"\0")
            self.assertTrue(actual == expected, f"Unexpected changes outside reserved fields in {target}")

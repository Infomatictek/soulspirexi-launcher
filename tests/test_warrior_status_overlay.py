"""Verify the installed Testing payload, including native hover text and addon lookups."""
import hashlib
import json
import struct
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAYLOAD = ROOT / "channels/testing/payload"
BASE = ROOT / "dat-overlay/ROM"
RECORD = 6144


def name_records(path):
    raw = path.read_bytes()
    toc_size = struct.unpack_from("<I", raw, 28)[0]
    count = struct.unpack_from("<I", raw, 40)[0]
    body = raw[64:]
    if struct.unpack_from("<H", raw, 10)[0]:
        body = bytes(b ^ 255 for b in body)
    records = []
    for index in range(count):
        offset, length = struct.unpack_from("<II", body, index * 8)
        records.append(body[toc_size + offset:toc_size + offset + length])
    return records


def decode(raw):
    return bytes((b << 1 & 255) | (b >> 7) for b in raw)


class WarriorStatuses(unittest.TestCase):
    def test_native_and_addon_resources(self):
        entries = json.loads((ROOT / "tools/custom_status_manifest.json").read_text("utf-8"))["effects"]
        warrior = [e for e in entries if 885 <= e["effectId"] <= 905]
        sins = [e for e in entries if 919 <= e["effectId"] <= 925]
        covenants = [e for e in entries if 926 <= e["effectId"] <= 929]
        extended = [e for e in entries if e["iconId"] >= 640]
        self.assertEqual({e["effectId"] for e in warrior}, set(range(885, 906)))
        self.assertEqual({e["effectId"] for e in sins}, set(range(919, 926)))
        self.assertEqual({e["effectId"] for e in covenants}, set(range(926, 930)))
        slots = {e["iconId"] for e in extended}
        self.assertEqual(len(slots), len(extended))
        names = name_records(PAYLOAD / "dat-overlay/ROM/180/102.DAT")
        original_names = name_records(BASE / "180/102.DAT")
        original_icons = (BASE / "119/57.DAT").read_bytes()
        icons = (PAYLOAD / "dat-overlay/ROM/119/57.DAT").read_bytes()
        self.assertEqual(icons[:len(original_icons)], original_icons)
        self.assertEqual(len(names), len(original_names))
        self.assertEqual({i for i, row in enumerate(names) if row != original_names[i]}, slots)
        manifest = json.loads((ROOT / "channels/testing/manifest.json").read_text("utf-8"))
        registry = json.loads((ROOT / "channels/testing/registry_sync.json").read_text("utf-8"))
        identity = json.loads((PAYLOAD / "addons/vanacore/soulspire_core/data/soul-identities.json").read_text("utf-8"))
        self.assertEqual(registry["registryHash"], manifest["registry"]["hash"])
        self.assertEqual(identity["registryHash"], registry["registryHash"])
        routes = {(r["category"], r["targetPath"]): r for r in manifest["files"]}

        def installed(category, target):
            row = routes[(category, target)]
            data = (ROOT / row["sourcePath"]).read_bytes()
            self.assertEqual(hashlib.sha256(data).hexdigest(), row["sha256"])
            self.assertEqual(len(data), row["size"])
            return data

        self.assertEqual(installed("dat", "ROM/119/57.DAT"), icons)
        self.assertEqual(installed("dat", "ROM/180/102.DAT"), (PAYLOAD / "dat-overlay/ROM/180/102.DAT").read_bytes())
        for entry in extended:
            slot = entry["iconId"]
            with self.subTest(effect=entry["displayName"], slot=slot):
                self.assertTrue(640 <= slot < 767)
                self.assertEqual((slot & 255) + 512, slot)
                data = icons[slot * RECORD:(slot + 1) * RECORD]
                self.assertEqual(len(data), RECORD)
                self.assertEqual(int.from_bytes(decode(data[:2]), "little"), slot)
                tooltip = decode(data[44:640]).split(b"\0", 1)[0].decode("cp932")
                self.assertEqual(tooltip, entry["tooltip"])
                for offset_at in (4, 12):
                    pos = struct.unpack_from("<I", names[slot], offset_at)[0] + 28
                    self.assertEqual(names[slot][pos:].split(b"\0", 1)[0].decode("cp932"), entry["displayName"])
                for addon, catalog_path in (("kazenoeye", "status_catalog.lua"),
                                            ("soulspire_soulhud", "status_catalog.lua"),
                                            ("vanacore/soulspire_core", "soulhud/status_catalog.lua")):
                    catalog = installed("addon", addon + "/" + catalog_path).decode("utf-8")
                    self.assertIn(f"effectId = {entry['effectId']}, iconId = {slot},", catalog)
                    self.assertTrue(installed("addon", f"{addon}/assets/status_icons/{slot}.png").startswith(b"\x89PNG"))

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class RuntimeInventoryTests(unittest.TestCase):
    def test_inventory_tracks_testing_package(self):
        inventory = json.loads((ROOT / "Launcher3/worker/runtime.json").read_text())
        testing = json.loads((ROOT / "channels/testing/modern-client.json").read_text())
        self.assertEqual(testing["native"]["packageSha256"].upper(), inventory["package"])
        manifest = json.loads((ROOT / "channels/testing/manifest.json").read_text())
        self.assertEqual(manifest["modernClient"]["native"], testing["native"])
        self.assertEqual(manifest["notes"], testing["native"]["notes"])
        self.assertEqual(manifest["version"], manifest["manifestVersion"])
        self.assertEqual(manifest["manifestVersion"], testing["manifestVersion"])
        for profile in ("baseline", "compat"):
            for key in ("tag", "version", "commitSha", "upstreamCommit", "packageUrl", "packageSize", "packageSha256"):
                self.assertEqual(testing[profile][key], testing["native"][key])
        for path, digest in inventory["files"].items():
            self.assertRegex(digest, r"^[0-9A-F]{64}$")
            self.assertNotIn("..", path.split("/"))
            self.assertRegex(path, r"^(addons/vanacore/(vana|libs)/|fonts/|licenses/|dlss/|[^/]+[.](exe|dll|txt|md)$)")
        for file in ("VanaCore.exe", "VanaCore.Core.dll", "LuaCore.dll", "dlss/VanaCore.Dlss.exe", "SHA256SUMS.txt", "addons/vanacore/libs/soulspire_pose.lua"):
            self.assertRegex(inventory["files"][file], r"^[0-9A-F]{64}$")

    def test_commander_one_handed_rules_reach_both_testing_paths(self):
        manifest = json.loads((ROOT / "channels/testing/manifest.json").read_bytes())
        configs = {entry["targetPath"]: (ROOT / entry["sourcePath"]).read_bytes()
                   for entry in manifest["files"] if entry["targetPath"].endswith("/soul-weapon-config.json")}
        native = configs["vanacore/soulspire_core/data/soul-weapon-config.json"]
        self.assertEqual(native, configs["data/soul-weapon-config.json"])
        config = json.loads(native)
        self.assertEqual(config["registryHash"], manifest["registry"]["hash"])
        self.assertFalse(any(row[:2] == [1, 1] for row in config["slotEligibility"]))
        rules = [rule for rule in config["rules"] if rule["soulKey"] == "commander"]
        self.assertEqual(len(rules), 1)
        rule = rules[0]
        self.assertEqual((rule["jobId"], rule["branch"], rule["minEffectiveLevel"], rule["mode"]), (1, 1, 10, "dual_1h"))
        # Dagger, Sword, Axe, Katana and Club. Item eligibility still belongs to the server.
        mask = sum(1 << skill for skill in (2, 3, 5, 9, 11))
        self.assertEqual((rule["mainSkillMask"], rule["subSkillMask"]), (mask, mask))

    def test_current_testing_retail_profiles(self):
        feed = json.loads((ROOT / "channels/testing/manifest.json").read_bytes())
        catalogs = json.loads((ROOT / "Launcher3/worker/RetailPins.json").read_bytes())
        rows = feed["retailCompatibility"]
        self.assertEqual(feed["channel"], "testing")
        self.assertCountEqual([row["region"] for row in rows], ["US", "EU", "JP"])
        identity = next(e for e in feed["files"] if e["targetPath"] == "vanacore/soulspire_core/data/soul-identities.json")
        data = json.loads((ROOT / identity["sourcePath"]).read_bytes())
        self.assertEqual(len(data["souls"]), 66)
        self.assertEqual(data["registryHash"], feed["registry"]["hash"])
        for row in rows:
            market = "JP" if row["region"] == "JP" else "US"
            self.assertEqual(row["schema"], 1)
            self.assertRegex(row["version"], r"^3[0-9]{7}_[0-9]{1,10}$")
            self.assertEqual(row["pins"], catalogs[market + "-game-" + row["version"]])
            self.assertEqual(row["sha256"], row["pins"]["Files"]["FFXiMain.dll"])
            self.assertEqual(row["identityHash"], data["registryHash"])
            self.assertEqual(row["registryHash"], data["registryHash"])
            self.assertEqual(row["packageSha256"], feed["modernClient"]["native"]["packageSha256"])
            self.assertTrue(row["adapter"].strip())
            for field in ("size", "timestamp", "imageSize"):
                self.assertGreater(row[field], 0)
            for name in ("FTABLE.DAT", "VTABLE.DAT", "ROM/118/111.DAT"):
                self.assertRegex(row["resources"][name], r"^[0-9A-F]{64}$")

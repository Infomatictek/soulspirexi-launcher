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

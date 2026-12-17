import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class RuntimeInventoryTests(unittest.TestCase):
    def test_inventory_tracks_testing_package(self):
        inventory = json.loads((ROOT / "Launcher3/worker/runtime.json").read_text())
        testing = json.loads((ROOT / "channels/testing/modern-client.json").read_text())
        self.assertEqual(testing["native"]["packageSha256"].upper(), inventory["package"])
        for file in ("VanaCore.exe", "VanaCore.Core.dll", "LuaCore.dll", "addons/vanacore/libs/soulspire_pose.lua"):
            self.assertRegex(inventory["files"][file], r"^[0-9A-F]{64}$")

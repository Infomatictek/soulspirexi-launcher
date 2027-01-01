"""Verify Testing Soul Mastery trait rows, cache/guide parity, and SSMA swallowing."""
from __future__ import annotations

import json
import shutil
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "channels/testing/payload/addons/vanacore/soulspire_core"
BASE_CORE = ROOT / "addons/vanacore/soulspire_core"

EXPECTED_SOULS = {
    "berserker": ("war_dps", "WAR", ("Great Axe", "wild PvE", "Soul page")),
    "blackbelt": ("mnk_dps", "MNK", ("fists", "Sub empty", "Soul page")),
    "bandit": ("thf_dps", "THF", ("two daggers", "Soul page")),
    "scarletweaver": ("rdm_dps", "RDM", ("main sword", "stitch spells", "Soul page", "spell help")),
    "astromancer": ("blm_dps", "BLM", ("Spell power", "elemental sequence", "finishers", "spell help")),
}


class SoulMasteryTestingTests(unittest.TestCase):
    def test_soul_mastery_rows_cache_and_guides(self) -> None:
        actions: dict[tuple[str, str, int], list[str]] = {}
        for line in (CORE / "data/soul_actions.tsv").read_text(encoding="utf-8").splitlines():
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.split("\t")
            key = (parts[0], parts[1], int(parts[2]))
            self.assertNotIn(key, actions)
            actions[key] = parts[3:]

        visibility: dict[tuple[str, str, int], list[str]] = {}
        for line in (CORE / "data/visibility.tsv").read_text(encoding="utf-8").splitlines():
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.split("\t")
            key = (parts[0], parts[1], int(parts[2]))
            self.assertNotIn(key, visibility)
            visibility[key] = parts[3:]

        souls = {s["id"]: s for s in json.loads((CORE / "cache/souls.json").read_bytes())["souls"]}
        entries = {e["id"]: e for e in json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]}
        guides = (CORE / "data/soul_guides.lua").read_text(encoding="utf-8")

        for soul_key, (sid, job_key, phrases) in EXPECTED_SOULS.items():
            with self.subTest(soul=soul_key):
                row_key = (sid, "ability", 1786)
                self.assertIn(row_key, actions)
                title, desc = actions[row_key][:2]
                self.assertEqual(title, "Soul Mastery")
                self.assertTrue(desc.isascii() and 0 < len(desc.encode("ascii")) <= 120)
                for phrase in phrases:
                    self.assertIn(phrase, desc)

                self.assertEqual(visibility[row_key], ["10", "unlock"])

                entry_id = f"{sid}_trait_1786"
                self.assertIn(entry_id, souls[sid]["traitIds"])
                entry = entries[entry_id]
                self.assertEqual(entry["soulId"], sid)
                self.assertEqual(entry["jobKey"], job_key)
                self.assertEqual(entry["kind"], "trait")
                self.assertEqual(entry["actionId"], 1786)
                self.assertEqual(entry["name"], "Soul Mastery")
                self.assertEqual(entry["description"], desc)
                self.assertEqual(entry["unlockLevel"], 10)
                self.assertEqual(entry["recast"], "")

                marker = f'key = "{sid}", id = "{sid}"'
                start = guides.index(marker)
                end = guides.index("} },", start)
                self.assertIn("Soul Mastery", guides[start:end])

    def test_ssma_0x1fc_packet_swallowed_by_vanacore_addon(self) -> None:
        lua_code = r"""
local core, base = arg[1], arg[2]
package.path = core .. '/?.lua;' .. base .. '/?.lua;' .. package.path
local handlers = {}
local set_identity_calls = 0
addon = { path = core }
vana = {
    time = { clock = function() return 10 end },
    events = { on = function(name, fn) handlers[name] = fn end },
    imgui = { GetIO = function() return {} end },
    game = { world = function() return {} end },
    soulspire = {
        enabled = function() return true end,
        identity = function() return { job = 1, branch = 2, known = true } end,
        set_row_limit = function() end,
        set_identity = function() set_identity_calls = set_identity_calls + 1 end,
    },
}
dofile(core .. '/soulspire_core.lua')
assert(type(handlers.load) == 'function' and type(handlers.packet_in) == 'function')
handlers.load()

local ssma = string.rep('\0', 4) .. 'SSMA' .. string.char(1, 0, 0, 0) .. string.rep('\0', 8)
assert(handlers.packet_in({ id = 0x1FC, data = ssma, size = #ssma }) == true, 'SSMA 0x1FC must be swallowed')
assert(set_identity_calls == 0, 'SSMA must not alter Soul identity')

local short_ssma = '\0\0\0\0SSMA'
assert(handlers.packet_in({ id = 0x1FC, data = short_ssma, size = #short_ssma }) == true, 'Minimal SSMA 0x1FC must be swallowed')

assert(handlers.packet_in({ id = 0x1FE, data = ssma, size = #ssma }) ~= true, 'SSMA on wrong packet ID must not be swallowed')

local other_1fc = string.rep('\0', 4) .. 'XXXX' .. string.rep('\0', 12)
assert(handlers.packet_in({ id = 0x1FC, data = other_1fc, size = #other_1fc }) ~= true, 'Unknown 0x1FC tag must not be swallowed')
"""
        runtime = shutil.which("luajit") or shutil.which("lua")
        if runtime:
            subprocess.run([runtime, "-", str(CORE), str(BASE_CORE)], input=lua_code, text=True, check=True)
            return
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("LuaJIT runtime unavailable")
        lua = LuaRuntime()
        lua.globals().arg = {1: str(CORE), 2: str(BASE_CORE)}
        lua.execute(lua_code)


if __name__ == "__main__":
    unittest.main()

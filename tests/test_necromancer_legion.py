"""Check the expanded VanaCore book and run the actual Testing layout."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
CORE = Path("addons/vanacore/soulspire_core")
PAYLOAD = ROOT / "channels/testing/payload" / CORE


class LegionTests(unittest.TestCase):
    def test_testing_book_and_stable_isolation(self):
        data = "data/soul-dynamic-spellbooks.json"
        for channel, folder in [("manifest.json", ROOT), ("channels/testing/manifest.json", PAYLOAD.parents[2])]:
            entries = json.loads((ROOT / channel).read_text(encoding="utf-8"))["files"]
            entry, = [row for row in entries if row["targetPath"] == "vanacore/soulspire_core/" + data]
            self.assertEqual(ROOT / entry["sourcePath"], folder / CORE / data)
        books = json.loads((PAYLOAD / data).read_text(encoding="utf-8"))["spellbooks"]
        book, = [b for b in books if b["canonicalKey"] == "necromancer"]
        spells = {s["slug"]: s for s in book["spells"]}
        self.assertEqual(len(spells), 66)
        self.assertEqual(len({s["spellId"] for s in book["spells"]}), 66)
        for family, level in [("lich", 20), ("gravehound", 20), ("draugar", 40), ("corse", 75)]:
            spell = spells["bind_" + family]
            self.assertEqual(spell["unlockLevel"], level)
            self.assertEqual(spell["validTargets"], "self")
            self.assertTrue(spell["description"])
        self.assertEqual(spells["legion_assault"]["validTargets"], "enemy")

    def test_legion_hud(self):
        program = """
local hud = dofile('soulhud/soulhud_layout.lua')
assert(loadfile('soulhud/soulhud_tips.lua'))
local function build(kv) return hud.build('necromancer', kv) end
for id, name in ipairs({'WIGHT','LICH','CORSE','DULLAHAN','GRAVEHOUND','BHOOT','DRAUGAR','VAMPIRE'}) do
    local row = build({thrall_id=id, thrall_hpp=61, orders='manual'})
    assert(row.pips.label == name and row.pips.right == 'MANUAL' and row.bar.cur == 61)
end
local row = build({thrall_id=2, orders='assist', thrall_hpp=19, thrall_mpp=62, sq='5:91,7:83'})
assert(row.pips.label == 'LICH ASSIST' and row.pips.right == 'HND 91%  DRA 83%')
assert(row.bar.warn and row.bar.label == 'HP / MP 62%')
assert(build({thrall_mode='corse',orders='muster'}).pips.right == 'MUSTER')
assert(build({thrall_mode='mage'}).pips.label == 'CORSE')
assert(build({reanimate_ready=1,reanimate_rem=60}).bar.cur == 50)
assert(build({}).pips.label == 'NO UNDEAD')
"""
        binary = shutil.which("luajit") or shutil.which("lua")
        if binary:
            subprocess.run([binary, "-e", program], check=True, cwd=PAYLOAD)
            return
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("Lua runtime absent")
        LuaRuntime().execute(program.replace("'soulhud/", "'" + PAYLOAD.as_posix() + "/soulhud/"))

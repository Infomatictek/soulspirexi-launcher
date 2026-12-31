"""Exercise the Testing HUD and the help shown by the Reference browser."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "channels/testing/payload/addons/vanacore/soulspire_core"
CACHE = CORE / "cache"


class SoulHelpTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("luajit") or shutil.which("lua"), "Lua runtime required")
    def test_live_tooltips(self):
        runtime = shutil.which("luajit") or shutil.which("lua")
        subprocess.run([runtime, "-", str(CORE)], text=True, check=True, input=r"""
local core = arg[1]
package.path = core .. '/soulhud/?.lua;' .. package.path
local roster, tips = require('soulhud_roster'), require('soulhud_tips')
local layout, cat = require('soulhud_layout'), require('status_catalog')
local function help(key, part, kv)
    local lines = assert(tips.element(key, part, { kv=kv, lvl=75 }), key)
    local text = {}
    for _, line in ipairs(lines) do
        if line.text then table.insert(text, line.text) end
    end
    assert(#text >= 2, key)
    return table.concat(text, ' ')
end
local found = {}
local guides = dofile(core .. '/data/soul_guides.lua')
assert(#guides == 66)
for _, guide in ipairs(guides) do
    local k = guide.key
    assert(not found[k] and #guide.lines > 0, k)
    found[k] = true
    local header = tips.soul(assert(roster.get(k)), { kv={}, lvl=10 })
    assert(header.weapon and header.lines[2].text, k)
    assert(layout.build(k, {}), k)
    local counter, timer = help(k, 'pips', {}), help(k, 'bar', {})
    assert(k == 'bishop' or counter ~= timer, k)
    assert(not table.concat(guide.lines, ' '):find('Earlier build',1,true), k)
end
local idle = help('bishop','bar',{})
assert(idle:find('Banish') and idle:find('Sanctuary Pulse') and idle:find('shield'))
assert(help('bishop','pips',{grace=2}):find('Gain 1 more'))
local full = help('bishop','pips',{grace=3,grace_rem=25})
assert(full:find('Cast Curaga') and full:find('Esuna') and full:find('Auspice') and full:find('Regen'))
assert(help('bishop','bar',{veil_rem=8}):find('Erase or Esuna'))
assert(layout.build('bishop',{veil_rem=8}).bar.max == 10)
assert(layout.build('bishop',{veil_rem=8,veil_dur=15}).bar.max == 15)
assert(layout.build('bishop',{ward_rem=10}).bar.key == 'ward')
assert(layout.build('adventurer',{encore_rem=8,encore_dur=20}).bar.max == 20)
assert(layout.build('animist',{aegis_rem=14}).bar.max == 15)
assert(layout.build('wyvernheart',{sanct_rem=14}).bar.max == 15)
assert(layout.build('gambler',{adv_rem=18}).bar.label == 'House Advantage')
assert(help('gambler','bar',{adv_rem=18}):find('House Advantage'))
assert(help('arcanearcher','pips',{element=1,page=''}):find('Equip a scroll'))
assert(help('arcanearcher','pips',{element=1,page='Blaze'}):find('Attunement Arrow'))
local gun = tips.soul(roster.get('flintlock'), {kv={}})
assert(gun.lines[1].text:find('Apply Powder Mark with Quick Draw') and gun.lines[2].text:find('spend bullets'))
assert(help('animist','bar',{}):find('20 yalms') and help('animist','bar',{}):find('Dark'))
assert(help('channeler','pips',{torrent='cascade'}):find('sustaining'))
assert(help('miragesentinel','pips',{prepared=454}):find('Deflecting Flourish'))
assert(help('miragesentinel','pips',{prepared=208}):find('Whirling Flourish'))
assert(help('miragesentinel','pips',{}):find('Dagger'))
local resources = {}
dofile(core .. '/soulhud/souls/dnc_mirage_sentinel.lua')({
    registerSoul = function(def)
        for _, r in ipairs(def.resources) do resources[r.id] = r end
    end,
})
local fan = resources.fan_dance_dt
assert(fan.max == 25 and fan.serverKey == 'fan_dt' and fan.activeKey == 'fan_act')
assert(fan.format({current=25, active=true}) == '-25% DT')
local prep = resources.prepared_flourish
assert(prep.serverKey == 'prepared' and prep.format({current=454}) == 'Deflecting')
assert(prep.format({current=208}) == 'Whirling' and prep.format({current=0}) == 'Pair Steps')
local ward = resources.flourish_shield
assert(ward.serverKey == 'aegis_hp' and ward.timerKey == 'aegis_rem')
assert(ward.format({current=156, remaining=6}) == '156 HP (6s)')
assert(ward.format({current=156, remaining=0}) == 'No shield')
local grace = assert(cat.byEffectId[861])
local name, lines = tips.buff({entry=grace, expiresAt=40}, 10, tostring)
assert(name == 'Sacred Grace' and grace.soulKey == 'bishop')
assert(lines[2].text:find('Curaga') and not lines[2].text:find('potency'))
""")

    def test_dervish_build_matches_the_equipped_weapons(self):
        rows = [line.split("\t") for line in (CORE / "data/soul_actions.tsv").read_text().splitlines()
                if line.startswith("miragesentinel\t")]
        menu = {(x[1], int(x[2])): x[4] for x in rows}
        traits = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        trait = next(t for t in traits if t["name"] == "Mirage Rhythm")
        echoes = json.loads((CORE / "data/soul-companions.json").read_bytes())["companions"]
        echo = next(x["description"] for x in echoes if x["soulId"] == "dnc_tank")
        sword = ("weaponskill", 32) in menu
        self.assertNotEqual(sword, ("weaponskill", 16) in menu)
        if sword:
            self.assertIn("Heel Stamp", menu["weaponskill", 33])
            self.assertEqual(menu["ability", 1704], trait["description"])
            self.assertIn("curved swords", echo)
            self.assertNotRegex(str(rows), "(?i)dagger|iron fan")
        else:
            for text in (echo, menu["ability", 1704], trait["description"]):
                self.assertIn("dagger", text.lower())

    def test_canonical_owners_and_status_help(self):
        souls = {r["canonicalKey"]: r["id"] for r in json.loads((CACHE / "souls.json").read_bytes())["souls"]}
        source = json.loads((ROOT / "tools/custom_status_manifest.json").read_bytes())
        generated = json.loads((ROOT / "tools/custom_status_manifest_generated.json").read_bytes())
        index = {e["effectId"]: e for e in generated["effects"]}
        for effect in source["effects"]:
            entry = index[effect["effectId"]]
            self.assertEqual(entry["tooltip"], effect["tooltip"])
            if effect.get("soulKey"):
                self.assertEqual(entry["soulKey"], effect["soulKey"])
                self.assertEqual(entry["soulId"], souls[effect["soulKey"]])

    def test_reference_links_and_timing(self):
        packages = json.loads((CACHE / "manifest.json").read_bytes())["packages"]
        for name in ("abilities", "souls"):
            data = (CACHE / packages[name]["file"]).read_bytes()
            self.assertEqual(packages[name]["sha256"], hashlib.sha256(data).hexdigest())
        souls = {x["id"]: x for x in json.loads((CACHE / "souls.json").read_bytes())["souls"]}
        rows = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        self.assertEqual(len(souls), 66)
        self.assertEqual(len(rows), packages["abilities"]["recordCount"])
        index = {(x["soulId"], x["name"]): x for x in rows}
        for sid, name, delay in (("mnk_tank", "Read the Wind", "120s"), ("mnk_healer", "Shifting Tides", "60s"),
                                 ("rdm_support", "Borrowed Time", "90s at Lv.10, down to 60s at Lv.70"),
                                 ("rdm_support", "Temporal Stasis", "90s on activation"),
                                 ("run_dps", "Runic Bolt", "8s"), ("run_dps", "Runic Sever", "30s"),
                                 ("blu_healer", "White Wind Surge", "40s"), ("blu_healer", "Osmotic Conduit", "60s"),
                                 ("drg_healer", "Call Wyvern", "1200s"), ("pup_healer", "Cooldown", "300s")):
            row = index[sid, name]
            self.assertEqual(row["recast"], delay)
            self.assertIn(row["id"], souls[sid][row["kind"] + "Ids"])
        for row in rows:
            if row.get("recast") and re.fullmatch(r"\d+s", row["recast"]):
                for text in re.findall(r"\b(\d+s) (?:base )?recast", row["description"]):
                    self.assertEqual(text, row["recast"], row["id"])
        for soul in souls.values():
            self.assertNotRegex(str(soul["highlights"]), r"EFF_OX_|[A-Z]+_DMG_DEALT")

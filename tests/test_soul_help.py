"""Exercise the Testing HUD and the help shown by the Reference browser."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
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
package.path = core .. '/?.lua;' .. core .. '/soulhud/?.lua;' .. package.path
local roster, tips = require('soulhud_roster'), require('soulhud_tips')
local layout, cat = require('soulhud_layout'), require('status_catalog')
local armed = layout.build('spartan', {grit=22, bi=3, brace_rem=5, bq=2})
assert(armed.bar.max==5 and armed.bar.label=='Brace armed')
assert(armed.sight[1].right=='Threatening' and armed.sight[2].text=='Sweeping Spear')
local caught = layout.build('spartan', {bi=1, bp=1, bs=480, br=10, brace_rem=3})
assert(caught.bar.label=='Brace' and caught.sight[2].right=='480 saved +10 Grit')
assert(layout.build('spartan', {bc=1}).bar.idle=='Recast')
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
    local k = require('core.soul_registry_generated').resolve(guide.id).internalKey
    assert(not found[k] and #guide.lines > 0, k)
    found[k] = true
    local header = tips.soul(assert(roster.get(k)), { kv={}, lvl=10 })
    assert(header.weapon and header.lines[2].text, k)
    assert(layout.build(k, {}), k)
    local counter, timer = help(k, 'pips', {}), help(k, 'bar', {})
    assert(k == 'bishop' or counter ~= timer, k)
    assert(not table.concat(guide.lines, ' '):find('Earlier build',1,true), k)
end
local cmd = tips.soul(roster.get('commander'), {kv={},lvl=10})
assert(cmd.lines[1].text:find('automatically'))
local mixed = help('commander','pips',{main_skill=3,sub_skill=2,ranged_skill=25})
assert(mixed:find('Sword gives melee weapon skills') and mixed:find('Dagger earns more TP'))
assert(mixed:find('Bow boosts shot damage'))
local swapped = help('commander','pips',{main_skill=8,ranged_skill=26})
assert(swapped:find('Polearm raises the melee hit rate cap') and swapped:find('crossbow shots only'))
assert(not swapped:find('Dagger') and not swapped:find('Sword'))
for id, effect in pairs({[1]='fist weapon',[4]='maximum melee damage',[5]='Double Attack',
        [6]='raises Attack',[7]='minimum melee damage',[11]='magic damage',[12]='Skillchains'}) do
    assert(help('commander','pips',{main_skill=id}):find(effect,1,true), id)
end
assert(help('commander','pips',{}):find('no mastery'))
assert(cat.byEffectId[890].tooltip:find('more TP per melee hit'))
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
assert(help('miragesentinel','pips',{}):find('Fan Dance'))
assert(tips.soul(roster.get('miragesentinel'), {kv={}}).weapon == 'Two curved swords')
local grace = assert(cat.byEffectId[861])
local name, lines = tips.buff({entry=grace, expiresAt=40}, 10, tostring)
assert(name == 'Sacred Grace' and grace.soulKey == 'bishop')
assert(lines[2].text:find('Curaga') and not lines[2].text:find('potency'))
""")

    def test_dervish_build_matches_the_equipped_weapons(self):
        rows = [line.split("\t") for line in (CORE / "data/soul_actions.tsv").read_text().splitlines()
                if line.startswith("dnc_tank\t")]
        menu = {(x[1], int(x[2])): x[4] for x in rows}
        traits = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        trait = next(t for t in traits if t["name"] == "Mirage Rhythm")
        echoes = json.loads((CORE / "data/soul-companions.json").read_bytes())["companions"]
        echo = next(x["description"] for x in echoes if x["soulId"] == "dnc_tank")
        self.assertEqual({n for kind, n in menu if kind == "weaponskill"}, set(range(32, 40)))
        self.assertIn("Heel Stamp", menu["weaponskill", 33])
        self.assertEqual(menu["ability", 1704], trait["description"])
        self.assertIn("curved swords", echo)
        self.assertNotRegex(str(rows), "(?i)dagger|iron fan")
        guide = (CORE / "data/soul_guides.lua").read_text().split('key = "dnc_tank"', 1)[1].split("} },", 1)[0]
        self.assertIn("Provoking Jig", guide)
        self.assertNotRegex(guide, "(?i)dagger|pirouette deflect|dazzling cadence")

    def test_dervish_job_abilities(self):
        # Dervish has private effects on shared Dancer commands. Native JA IDs
        # are offset by 512. Leave inherited utility dances and submenus alone.
        expected = {
            181: ("Trance", 10, 3600), 238: ("Fan Dance", 10, 15), 455: ("Provoking Jig", 10, 20),
            201: ("Silken Sway", 10, 5), 202: ("Heel Stamp", 10, 5), 203: ("Veil Turn", 10, 5),
            312: ("Mirage Slide", 10, 5), 454: ("Deflecting Flourish", 10, 15),
            208: ("Whirling Flourish", 10, 15), 204: ("Captivating Flourish", 10, 12),
            205: ("Reversal Flourish", 10, 20), 190: ("Curing Waltz", 10, 8),
            191: ("Renewing Waltz", 10, 20), 192: ("Aegis Waltz", 10, 25),
            314: ("Curtain Call", 10, 1), 193: ("Guardian Duet", 20, 30),
            206: ("Veiled Flourish", 20, 30), 207: ("Disorienting Flourish", 40, 20),
            313: ("Restorative Flourish", 50, 30), 384: ("Contradance", 50, 75),
            209: ("Tempest Flourish", 60, 30), 239: ("No Foot Rise", 75, 45),
            311: ("Last Dance", 75, 180), 264: ("Release Rhythm", 75, 1),
        }

        def commands(filename):
            rows = {}
            for line in (CORE / "data" / filename).read_text().splitlines():
                if line.startswith("dnc_tank\tability\t"):
                    _, _, number, *fields = line.split("\t")
                    if int(number) < 1024:
                        rows[int(number) - 512] = fields
            return rows

        labels = commands("soul_actions.tsv")
        levels = commands("visibility.tsv")
        entries = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        reference = {r["actionId"] - 512: r for r in entries
                     if r["soulId"] == "dnc_tank" and r["kind"] == "ability"}
        for table in (labels, levels, reference):
            self.assertEqual(table.keys(), expected.keys())
        for number, (name, level, seconds) in expected.items():
            row = reference[number]
            self.assertEqual(labels[number][:2], [name, row["description"]])
            self.assertEqual(levels[number], [str(level), "unlock"])
            self.assertEqual((row["name"], row["unlockLevel"], row["recast"]), (name, level, f"{seconds}s"))
            self.assertLessEqual(len(row["description"].encode()), 120)
            self.assertIn(f"Recast {seconds}s.", row["description"])

    @unittest.skipUnless(shutil.which("luajit") or shutil.which("lua"), "Lua runtime required")
    def test_dervish_menu_width_follows_active_soul(self):
        subprocess.run([shutil.which("luajit") or shutil.which("lua"), "-", str(CORE)], text=True, check=True, input=r"""
local core, width, seen = arg[1], nil, {}
local dervish = {job=19, branch=3, known=true}
local identity = {active=function() return dervish end, by_key={dnc_tank={job_id=19,branch_id=3}}}
vana = {soulspire={
    set_row_limit=function(limit) width=limit end,
    replace_actions=function(actions)
        for _, a in ipairs(actions) do
            if a.job==19 and a.branch==3 and a.kind==2 then seen[a.id]=a.name end
        end
        return #actions
    end,
}}
local loader = dofile(core..'/core/actions.lua').new('', identity, core)
loader:sync_to_native()
assert(seen[967]=='Provoking Jig' and seen[966]=='Deflecting Flourish')
assert(width==#'Disorienting Flourish')
for _, name in pairs(seen) do assert(#name<=width, name) end
for _, branch in ipairs({1,2}) do
    loader:sync_row_limit({job=19,branch=branch})
    assert(width==16)
    loader:sync_row_limit(dervish)
    assert(width==#'Disorienting Flourish')
end
loader:sync_row_limit(nil)
assert(width==16)
""")

    @staticmethod
    def dat_text(file, number):
        data = (ROOT / f"channels/testing/payload/dat-overlay/ROM/181/{file}.DAT").read_bytes()
        stride = struct.unpack_from("<I", data, 32)[0]
        start = 64 + number * stride
        mask = 255 if data[10] else 0
        row = bytes(b ^ mask for b in data[start:start + stride])
        offset = struct.unpack_from("<I", row, 4)[0]
        return row[offset + 28:].split(b"\0", 1)[0].decode("ascii")

    @unittest.skipUnless(shutil.which("luajit") or shutil.which("lua"), "Lua runtime required")
    def test_perfect_brace_feedback(self):
        runtime = shutil.which("luajit") or shutil.which("lua")
        stable = ROOT / "addons/vanacore/soulspire_core"
        subprocess.run([runtime, "-", str(CORE), str(stable)], check=True, text=True, input=r"""
package.path=arg[1]..'/soulhud/?.lua;'..arg[1]..'/?.lua;'..arg[2]..'/?.lua;'..arg[2]..'/soulhud/?.lua;'..package.path
package.loaded['core.foundations'] = {}
package.loaded['ox_icons'] = {crystal=function() end}
local sounds, strokes = 0,0
vana={paths={addon='folder'},system={play_sound=function(path)
    assert(path == 'folder\\spartan\\brace.wav')
    sounds=sounds+1
end}}
local ui=setmetatable({
 Begin=function() return true end, GetWindowPos=function() return {20,20} end,
 GetWindowDrawList=function() return setmetatable({
    AddLine=function(...) strokes=strokes+1 end,
 },{__index=function() return function() end end}) end
},{__index=function() return function() return false end end})
local hud=require('soulhud_gauge')
local ctx={cfg={x=20,y=20,scale=1,locked=true,layout='standard'},soulKey='spartan',kv={grit=40,bi=3,brace_rem=5},now=1}
local function step(t, saved, demo)
 ctx.kv.bs,ctx.kv.br,ctx.now,ctx.demo=saved,10,t,demo
 local lines=strokes
 hud.render(ui,ctx)
 return strokes-lines
end
local base=step(1,0)
assert(step(2,100)==base+6 and sounds==1)
assert(step(2.5,150)==base+6 and sounds==1)
assert(step(3,150)==base and sounds==1)
ctx.kv.bn = 2
assert(step(4,150)==base+6 and sounds==2)
step(6,0)
step(32,100)
assert(sounds==3)
step(36,0)
step(62,100,true)
assert(sounds==3)
hud.reset()
step(64,100,false)
assert(sounds==4)
""")

    def test_spartan_driving_thrust_native_menu(self):
        entry, = [a for a in json.loads((CACHE / "abilities.json").read_bytes())["entries"]
                  if a["id"] == "war_tank_ability_914"]
        self.assertEqual((entry["actionId"], entry["unlockLevel"], entry["recast"]), (914, 10, "5s"))
        self.assertEqual(self.dat_text(72, 914), "Driving Thrust")
        self.assertEqual(self.dat_text(74, 914), entry["description"])
        self.assertIn("war_tank\tability\t914\t10\tunlock", (CORE / "data/visibility.tsv").read_text().splitlines())
        self.assertIn("Job Abilities -> Driving Thrust", (CORE / "data/soul_guides.lua").read_text())

        data = (ROOT / "channels/testing/payload/dat-overlay/ROM/118/114.DAT").read_bytes()
        offset = 0
        while data[offset:offset+4] != b"comm":
            size = (struct.unpack_from("<I", data, offset+4)[0] >> 7) * 16
            self.assertGreaterEqual(size, 16)
            offset += size

        def command(index):
            start = offset + 16 + 48 * index
            row = bytearray(data[start:start+48])
            shift = (7, 1, 6, 2, 5)[abs(row[2].bit_count() - row[11].bit_count() + row[12].bit_count()) % 5]
            for i, byte in enumerate(row):
                if i not in (2, 11, 12):
                    row[i] = ((byte >> shift) | (byte << (8 - shift))) & 255
            return row

        entries = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        for index, name, recast in [(915, "Sweeping Spear", "5s"), (1014, "Brace", "25s")]:
            row, = [a for a in entries if a["id"] == f"war_tank_ability_{index}"]
            self.assertEqual((row["unlockLevel"], row["recast"]), (10, recast))
            self.assertEqual(self.dat_text(72, index), name)
            self.assertEqual(self.dat_text(74, index), row["description"])
        thrust, hostile = command(914), command(913)
        self.assertEqual(command(915)[8:12], thrust[8:12])
        self.assertEqual(thrust[2], 1)
        self.assertEqual(struct.unpack_from("<H", thrust, 8)[0], 7)
        self.assertEqual(thrust[10:12], hostile[10:12])
        self.assertEqual(thrust[16:20], hostile[16:20])

    def test_commander_mastery_help(self):
        def descriptions(path, key):
            rows = (line.split("\t") for line in path.read_text().splitlines()
                    if line.startswith(f"{key}\tability\t"))
            return {int(row[2]): row[4] for row in rows}

        menu = descriptions(CORE / "data/soul_actions.tsv", "war_support")
        ashita = descriptions(CORE.parents[1] / "ashita4/soulspire_soul_actions/data/soul_actions.tsv", "commander")
        souls = json.loads((CACHE / "souls.json").read_bytes())["souls"]
        commander = next(s for s in souls if s["id"] == "war_support")
        self.assertIn("automatically", commander["summary"])
        self.assertIn("dagger", commander["highlights"][0])
        self.assertIn("12 weapon types", commander["weaponModeLabel"])
        entries = json.loads((CACHE / "abilities.json").read_bytes())["entries"]
        cache = {e["actionId"]: e["description"] for e in entries if e["soulId"] == "war_support"}
        for slot, phrase in {1676: "highest skill cap", 1756: "more TP per melee hit",
                             1757: "shield or empty off hand", 1554: "no attack speed",
                             1006: "3 minutes"}.items():
            with self.subTest(slot=slot):
                self.assertIn(phrase, menu[slot])
                self.assertEqual(menu[slot], cache[slot])
                self.assertEqual(menu[slot], ashita[slot])
                if slot != 1554:  # Dual Wield uses shared native text and a Soul-specific overlay.
                    self.assertEqual(menu[slot], self.dat_text(74, slot))
        packaged = (CORE / "soulhud/soulhud_tips.lua").read_text()
        template = (ROOT / "tools/eight_souls/soulhud/soulhud_tips.lua").read_text()
        for text in (packaged, template):
            self.assertIn("local warriorSkills =", text)
        self.assertEqual(packaged.split("local warriorSkills =", 1)[1].split("E.berserker =", 1)[0],
                         template.split("local warriorSkills =", 1)[1].split("E.berserker =", 1)[0])
        status = json.loads((ROOT / "tools/custom_status_manifest.json").read_bytes())
        focus = next(e["tooltip"] for e in status["effects"] if e["effectId"] == 890)
        for path in ("ashita4/kazenoeye", "ashita4/soulspire_soulhud", "vanacore/soulspire_core/soulhud"):
            catalog = (CORE.parents[1] / path / "status_catalog.lua").read_text()
            row = next(line for line in catalog.splitlines() if "effectId = 890," in line)
            self.assertIn(f"tooltip = '{focus}'", row)
        guide = (CORE / "data/soul_guides.lua").read_text().split('key = "war_support"', 1)[1].split("} },", 1)[0]
        self.assertIn("Weapon / Mastery effect", guide)
        self.assertIn("Polearm / Raise the maximum chance", guide)
        self.assertIn("Bare fists give no bonus", guide)

    def test_dervish_exclusive_command_resources(self):
        rows = [line.split("\t") for line in (CORE / "data/soul_actions.tsv").read_text().splitlines()
                if line.startswith("dnc_tank\tability\t")]
        menu = {int(r[2]): r[3:5] for r in rows}
        for number in (966, 967, 1704):
            self.assertEqual([self.dat_text(file, number) for file in (72, 74)], menu[number])
        self.assertEqual(self.dat_text(72, 713), "Quickstep")
        self.assertEqual(self.dat_text(72, 703), "Curing Waltz II")
        souls = json.loads((CACHE / "souls.json").read_bytes())["souls"]
        role = next(s["roleLabel"] for s in souls if s["id"] == "dnc_tank")
        registry = (CORE / "core/soul_registry_generated.lua").read_text()
        self.assertIn(f"roleLabel = '{role}'", next(s for s in registry.splitlines() if "id = 'dnc_tank'" in s))

    def test_dervish_macro_and_combat_names(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("LuaJIT via lupa required")
        lua = LuaRuntime()
        lua.globals().core = CORE.as_posix()
        names = lua.table()
        for line in (CORE / "data/soul_actions.tsv").read_text().splitlines():
            if line.startswith("dnc_tank\tability\t"):
                number, name = line.split("\t")[2:4]
                if int(number) < 1024:
                    names[int(number)] = lua.table_from(dict(name=name, native=self.dat_text(72, int(number))))
        lua.globals().names = names
        lua.execute(r"""
local branch, visible = 3, true
package.loaded['windower.res.weapon_skills'] = {}
vana = {
    game = {self=function() return 1 end, entity_by_id=function() return {name='Rin'} end},
    soulspire = {
        enabled=function() return true end,
        identity=function() return {known=true,job=19,branch=branch} end,
        lookup_action=function(kind,id) assert(kind==2) return names[id] end,
        decide_visibility=function() return visible and 'show' or 'hide' end,
    },
}
local m = dofile(core..'/core/weapon_names.lua')
local function check(fn, text, expected)
    local e = {mode=121,message_modified=text}
    fn(e)
    assert(e.message_modified==(expected or text), text..' -> '..e.message_modified)
end
for _,row in pairs(names) do
    local cmd = '/ja "'..row.name..'" <stnpc> <wait 2>'
    local log = 'Rin uses '..row.native..' on Crab.'
    check(m.outgoing,cmd,'/ja "'..row.native..'" <stnpc> <wait 2>')
    check(m.incoming,log,'Rin uses '..row.name..' on Crab.')
    check(m.incoming,'Ally uses '..row.native..'.')
    visible=false
    check(m.outgoing,cmd)
    check(m.incoming,log)
    visible=true
    for _,other in ipairs({1,2}) do
        branch=other
        check(m.outgoing,cmd)
        check(m.incoming,log)
    end
    branch=3
end
check(m.outgoing,'/jobability "Dazzling Cadence" <t>', '/jobability "Provoking Jig" <t>')
check(m.outgoing,'/ja "Pirouette Deflect" <me>', '/ja "Deflecting Flourish" <me>')
check(m.outgoing,'/ja "Box Step" <t>')
check(m.outgoing,'/ws "Heel Stamp" <t>')
check(m.outgoing,'/ja "Heel Stampede" <t>')
""")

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

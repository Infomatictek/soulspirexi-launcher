"""Check the White Mage data consumed by the native Testing client."""
import json
import unittest
from pathlib import Path


CHANNEL = Path(__file__).resolve().parents[1] / "channels/testing"
CORE = CHANNEL / "payload/addons/vanacore/soulspire_core"
SOULS = {"bishop": "whm_healer", "zealot": "whm_dps", "valkyrie": "whm_support"}


def table(name):
    for line in (CORE / "data" / name).read_text(encoding="utf-8").splitlines():
        row = line.split("\t")
        if row[0] in SOULS.values():
            slot = int(row[2])
            # Native trait labels occupy the 1536 + trait ID command range.
            kind = "trait" if row[1] == "ability" and 1536 < slot < 1792 else row[1]
            yield (row[0], kind, slot), row[3:]


class WhiteMageContent(unittest.TestCase):
    def test_divine_sight_matches_the_private_packet(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("LuaJIT via lupa required")
        lua = LuaRuntime()
        lua.globals().layout = str(CORE / "soulhud/soulhud_layout.lua")
        lua.execute("""
            local build=dofile(layout).build
            local kv={bank='100,100,100', bless='AllyA:718512,AllyB:41e', cov=2, draw=2, families=7, polearm=1,
                queue='575', relief=30, self='000201', sight='A:0002011,B:000200a,C:0080000,D:8002000', sins=3}
            local result=build('valkyrie',kv)
            local rows=result.sight
            assert(result.pips.right=='Protection' and result.bar.cur==3)
            -- 1: Reserves
            assert(#rows[1].text <= 34 and rows[1].text:find('TP 100%%'))
            -- 2..4: Active Sin Debuffs on the Intercessor (header + Gluttony x2 + Lust with 30% relief)
            assert(rows[2].tone=='warn' and rows[2].text:find('Sin Debuffs %(3/7%)') and rows[2].text:find('Next: Gluttony'))
            assert(rows[2].detail:find('Burden Bearer relief: %-30%%'))
            assert(rows[3].tone=='warn' and rows[3].text:find('> Gluttony x2') and rows[3].text:find('%-10 HP/tick'))
            assert(rows[3].detail:find('%-5 HP/tick per stack'))
            assert(rows[4].tone=='warn' and rows[4].text:find('Lust') and rows[4].text:find('%+9%% WHM MP'))
            -- 5: Active self ailments on the Intercessor
            assert(rows[5].tone=='warn' and rows[5].text:find('You %(debuff%)') and rows[5].text:find('Silence %+1'))
            assert(rows[5].detail:find('Poison') and rows[5].detail:find('cannot Absolve self'))
            -- 6..8: Active Ally Blessings granted by eating their Sin
            assert(rows[6].tone=='buff' and rows[6].text:find('Ally Blessings') and rows[6].text:find('3 active'))
            assert(rows[7].tone=='buff' and rows[7].text:find('%+ AllyA') and rows[7].text:find('Fast Cast 24s') and rows[7].text:find('Regen 18s'))
            assert(rows[7].detail:find('%+10%% Fast Cast') and rows[7].detail:find('%[from Lust%]'))
            assert(rows[8].tone=='buff' and rows[8].text:find('%+ AllyB') and rows[8].text:find('Haste 30s'))
            -- 9..15: Divine Sight absorbable ailments preview
            assert(rows[9].text:find('Absolve draws 2'))
            assert(rows[10].text:find('Silence') and rows[10].detail:find('Poison'))
            assert(rows[11].text:find('Fast Cast') and rows[11].text:find('Lust'))
            assert(rows[12].text:find('Poison') and rows[13].text:find('Regen'))
            assert(rows[14].text:find('ineligible') and rows[15].text:find('far'))
            kv.draw,kv.sins,kv.queue,kv.bless,kv.self,kv.sight=0,7,'5555555','','','A:0002010'
            local fullRows=build('valkyrie',kv).sight
            assert(fullRows[4].text:find('Release a Sin'))
            assert(not build('bishop',kv).sight)
        """)


    def test_action_labels_and_native_pages(self):
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        catalog = {(r["soulId"], r["kind"], r["actionId"]): r for r in entries
                   if r["soulId"] in SOULS.values() and "actionId" in r}
        actions = list(table("soul_actions.tsv"))
        self.assertEqual(len(actions), 76)
        self.assertEqual(set(catalog), set(dict(actions)))
        visible = dict(table("visibility.tsv"))
        self.assertEqual(len(visible), 65)
        for key, label in actions:
            row = catalog[key]
            self.assertEqual(label, [row["name"], row["description"]])
            self.assertLessEqual(len(label[1].encode("ascii")), 120, label[0])
            # Active commands are granted in the server ability packet.
            if key[:2] == ("whm_support", "ability"):
                self.assertNotIn(key, visible)
            else:
                self.assertEqual(visible[key], [str(row["unlockLevel"]), "unlock"])
        for code, name in [(757, "Afflatus Solace"), (758, "Afflatus Misery")]:
            key = ("whm_healer", "ability", code)
            self.assertEqual(catalog[key]["name"], name)
            self.assertEqual(visible[key], ["10", "unlock"])

    def test_penitent_controls_and_whm_traits(self):
        visible = dict(table("visibility.tsv"))
        actions = dict(table("soul_actions.tsv"))
        spells = {name: int(visible[key][0]) for key, (name, _) in actions.items()
                  if key[:2] == ("whm_dps", "spell")}
        self.assertEqual(spells, {"Dawnfire": 10, "Sunmark": 10, "Daybreak": 20, "Sunbrand": 30,
                                  "Flareglass": 40, "Pillar of Day": 50, "Last Light": 50,
                                  "Second Sun": 60, "Day's End": 75})
        controls = {name for (soul, kind, _), (name, _) in actions.items()
                    if (soul, kind) == ("whm_dps", "ability")}
        self.assertEqual(controls, {"Consecration", "Heavy Artillery", "Rapid Fire",
                                    "M. Penetration", "Recover", "Empower"})
        for soul, levels in (("whm_dps", [10] * 6), ("whm_support", [10] * 6 + [10, 30])):
            self.assertEqual(sorted(int(level) for (job, kind, _), (level, _) in visible.items()
                                    if (job, kind) == (soul, "trait")), levels)

    def test_intercessor_help_explains_the_cost_and_recipient(self):
        help_by_name = {name: desc for (soul, kind, _), (name, desc) in table("soul_actions.tsv")
                        if (soul, kind) == ("whm_support", "ability")}
        self.assertEqual(len(set(help_by_name.values())), 11)
        for action, help_text in (("Blood Offering", "max HP"), ("Soul Transfer", "max MP"),
                                  ("Absolve", "one ailment per nearby ally"),
                                  ("Mass Absolution", "multiple ailments"),
                                  ("Purification", "oldest Sin")):
            self.assertIn(help_text, help_by_name[action])
        self.assertNotRegex(" ".join(help_by_name), r"Pledge|Transfer Amount|Self-Punishment")

    def test_ward_help_explains_equipment_and_mp(self):
        wards = {name: desc for (soul, kind, _), (name, desc) in table("soul_actions.tsv")
                 if (soul, kind) == ("whm_healer", "spell")}
        for ward, cost in (("Vigil Ward", 40), ("Chapel Ward", 30)):
            self.assertIn("Club and shield", wards[ward])
            self.assertIn(f"{cost} MP", wards[ward])

    def test_character_screen_references_current_kit(self):
        souls = json.loads((CORE / "cache/souls.json").read_bytes())["souls"]
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        by_id = {r["id"]: r for r in entries}
        for soul in (s for s in souls if s["id"] in ("whm_healer", "whm_support")):
            bishop = soul["id"] == "whm_healer"
            self.assertEqual(len(soul["abilityIds"]), 6 if bishop else 11)
            self.assertEqual(len(soul["spellIds"]), 2 if bishop else 8)
            text = [soul["summary"], *soul["highlights"]]
            for kind in ("ability", "spell", "trait"):
                for key in soul[kind + "Ids"]:
                    entry = by_id[key]
                    self.assertEqual((entry["soulId"], entry["kind"]), (soul["id"], kind))
                    text.append(entry["description"])
            self.assertNotRegex(" ".join(text), r"Wingmate|Vigil Lance|Escort|Cures apply Solace Ward")

    def test_current_ward_and_echo_descriptions(self):
        cache = CORE / "cache"
        manifest = json.loads((cache / "manifest.json").read_bytes())
        for file in ("abilities", "souls"):
            data = json.loads((cache / (file + ".json")).read_bytes())
            for key in ("contentVersion", "registryHash"):
                self.assertEqual(data[key], manifest[key])
        entries = json.loads((cache / "abilities.json").read_bytes())["entries"]
        for row in entries:
            if row["soulId"] != "whm_healer":
                continue
            self.assertNotIn("15y party", row["description"])
            if row["name"] in ("Martyr", "Devotion"):
                self.assertEqual(row["recast"], "600s")
        guide = next(s for s in data["souls"] if s["id"] == "whm_support")
        self.assertIn("whm_support_ability_548", guide["abilityIds"])
        echoes = json.loads((CORE / "data/soul-companions.json").read_bytes())["companions"]
        descriptions = {e["soulId"]: e["description"] for e in echoes}
        self.assertIn("wards", descriptions["whm_healer"])
        self.assertIn("spear", descriptions["whm_support"])

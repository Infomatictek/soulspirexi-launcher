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
        if row[0] in SOULS:
            slot = int(row[2])
            # Native trait labels occupy the 1536 + trait ID command range.
            kind = "trait" if row[1] == "ability" and 1536 < slot < 1792 else row[1]
            yield (SOULS[row[0]], kind, slot), row[3:]


class WhiteMageContent(unittest.TestCase):
    def test_action_labels_and_native_pages(self):
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        catalog = {(r["soulId"], r["kind"], r["actionId"]): r for r in entries
                   if r["soulId"] in SOULS.values() and "actionId" in r}
        actions = list(table("soul_actions.tsv"))
        self.assertEqual(len(actions), 123)
        self.assertEqual(set(catalog), set(dict(actions)))
        visible = dict(table("visibility.tsv"))
        self.assertEqual(len(visible), 77)
        for key, label in actions:
            row = catalog[key]
            self.assertEqual(label, [row["name"], row["description"]])
            self.assertLessEqual(len(label[1].encode("ascii")), 120, label[0])
            # Only server packet 0x0AC knows which Covenant or Sin page is open.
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
        self.assertEqual(spells, {"Dawnfire": 10, "Sunmark": 15, "Daybreak": 20, "Sunbrand": 30,
                                  "Flareglass": 40, "Pillar of Day": 50, "Last Light": 50,
                                  "Second Sun": 60, "Day's End": 75})
        controls = {name for (soul, kind, _), (name, _) in actions.items()
                    if (soul, kind) == ("whm_dps", "ability")}
        self.assertEqual(controls, {"Consecration", "Heavy Artillery", "Rapid Fire",
                                    "M. Penetration", "Recover", "Empower"})
        for soul, levels in (("whm_dps", [10] * 6), ("whm_support", [10] * 6 + [15, 35])):
            self.assertEqual(sorted(int(level) for (job, kind, _), (level, _) in visible.items()
                                    if (job, kind) == (soul, "trait")), levels)

    def test_intercessor_help_explains_the_cost_and_recipient(self):
        help_by_name = {name: desc for (soul, kind, _), (name, desc) in table("soul_actions.tsv")
                        if (soul, kind) == ("whm_support", "ability")}
        self.assertEqual(len(set(help_by_name.values())), 46)
        for pledge, stat in zip(("Strength", "Wisdom", "Vitality", "Spirit", "Precision", "Endurance",
                                 "Faith", "Devotion", "Swiftness"),
                                ("STR", "INT", "VIT", "MND", "DEX", "DEF", "Magic Accuracy",
                                 "Magic Attack Bonus", "AGI")):
            help_text = help_by_name["Pledge " + pledge]
            self.assertIn(stat, help_text)
            self.assertIn("80%", help_text)
        self.assertIn("another living party member or Echo within 16 yalms", help_by_name["Confirm Pledge"])

        for percent in (10, 20, 30):
            self.assertIn(f"{percent}% of your selected stat", help_by_name[f"Offer {percent}%"])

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
            self.assertEqual(len(soul["abilityIds"]), 6 if bishop else 15)
            self.assertEqual(len(soul["spellIds"]), 2 if bishop else 20)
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
                self.assertEqual(row["recast"], "15s")
        guide = next(s for s in data["souls"] if s["id"] == "whm_support")
        self.assertIn("whm_support_ability_768", guide["abilityIds"])
        echoes = json.loads((CORE / "data/soul-companions.json").read_bytes())["companions"]
        descriptions = {e["soulId"]: e["description"] for e in echoes}
        self.assertIn("wards", descriptions["whm_healer"])
        self.assertIn("spear", descriptions["whm_support"])

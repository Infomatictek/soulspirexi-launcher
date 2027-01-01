"""Check the actual Testing tables and character cache against Main's eight trait kits."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest


CORE = Path(__file__).resolve().parents[1] / "channels/testing/payload/addons/vanacore/soulspire_core"
# Server registry/eight_souls.json. Shared bit numbers have different meanings per Soul.
# Each entry lists job, branch, permanent Soul ID and (trait bit, menu title, unlock level).
KITS = {
    "scarletweaver": (5, 3, "rdm_dps", [
        (238, "Spell Memory", 10),
        (239, "Spell Fusion", 10),
        (240, "Arcane Control", 10),
        (241, "Duelist Training", 10),
        (242, "Economy", 20),
        (243, "Fusion Mastery", 30),
        (244, "Sword Cadence", 40),
        (245, "Elemental Aim", 50),
        (246, "Exact Cut", 60),
        (250, "Soul Mastery", 10),
    ]),
    "royaltactician": (5, 2, "rdm_support", [
        (238, "Forethought", 10),
        (239, "Expansive Magic", 10),
        (240, "Healing Support", 10),
        (241, "Timecraft", 10),
        (242, "Arcane Economy", 30),
        (243, "Binding Chain", 50),
    ]),
    "trickster": (6, 1, "thf_support", [
        (238, "Grand Larceny", 10),
        (239, "Unfair Exchange", 10),
        (240, "Counterfeit", 10),
        (241, "Dirty Tricks", 10),
        (18, "Dual Mastery", 10),
        (243, "Dagger Mastery", 10),
        (2, "Evasion Bonus", 10),
        (67, "Subtle Blow", 10),
        (246, "Low Profile", 10),
        (19, "Treasure Hunter", 10),
    ]),
    "bandit": (6, 2, "thf_dps", [
        (238, "Opportunism", 10),
        (239, "Dismantling", 10),
        (240, "Dirty Fighting", 10),
        (241, "Fatal Flaw", 10),
        (242, "Dagger Training", 10),
        (18, "Dual Wield", 10),
        (250, "Soul Mastery", 10),
    ]),
    "phantom": (6, 3, "thf_tank", [
        (238, "Paired Assault", 10),
        (239, "Double-Cross", 10),
        (240, "Bolt Belt", 10),
        (233, "Elusive Presence", 10),
        (242, "Slip", 10),
        (243, "Grand Larceny", 10),
        (16, "Triple Attack", 50),
    ]),
    "templar": (7, 1, "pld_healer", [
        (238, "Eternal Light", 10),
        (239, "Living Sanctuary", 10),
        (25, "Shield Mastery", 10),
        (241, "Frontline Healer", 10),
        (242, "Quiet Vigil", 30),
        (243, "Lasting Light", 60),
        (244, "Shelter", 70),
        (245, "Holy Sanctuary", 75),
    ]),
    "oathbreaker": (7, 3, "pld_dps", [
        (238, "Forsaken Grace", 10),
        (239, "Divine Blade", 10),
        (240, "Divine Critical", 10),
        (241, "Retribution", 10),
        (242, "Communion", 10),
    ]),
    "blackbelt": (2, 3, "mnk_dps", [
        (23, "Martial Arts", 10),
        (239, "Martial Flow", 10),
        (240, "Precision", 10),
        (241, "Anatomy", 10),
        (242, "Footwork Mastery", 10),
        (243, "Barefoot Mastery", 10),
        (244, "Follow-Through", 10),
        (245, "Heavy Impact", 10),
        (246, "Unbroken Rhythm", 10),
        (247, "Third Step", 10),
        (248, "Perfect Sequence", 10),
        (250, "Soul Mastery", 10),
    ]),
}


def trait_rows(filename):
    rows = {sid: [] for _, _, sid, _ in KITS.values()}
    for line in (CORE / "data" / filename).read_text(encoding="utf-8").splitlines():
        fields = line.split("\t")
        if fields[0] in rows and fields[1] == "ability" and 1536 <= int(fields[2]) < 1792:
            rows[fields[0]].append((int(fields[2]), fields[3:]))
    return rows


class EightSoulTraits(unittest.TestCase):
    def test_native_traits_match_server_and_character_cache(self):
        labels = trait_rows("soul_actions.tsv")
        rules = trait_rows("visibility.tsv")
        souls = json.loads((CORE / "cache/souls.json").read_bytes())["souls"]
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        for key, (job, branch, sid, grants) in KITS.items():
            with self.subTest(soul=key):
                expected = {1536 + bit: (title, level) for bit, title, level in grants}
                self.assertCountEqual([(slot, fields[0]) for slot, fields in labels[sid]],
                                      [(slot, title) for slot, (title, _) in expected.items()])
                self.assertCountEqual(rules[sid], [(slot, [str(level), "unlock"])
                                                   for slot, (_, level) in expected.items()])
                soul = next(row for row in souls if row["id"] == sid)
                self.assertEqual((soul["jobId"], soul["branchId"], soul["internalKey"]), (job, branch, key))
                traits = [row for row in entries if row["soulId"] == sid and row["kind"] == "trait"]
                self.assertCountEqual(soul["traitIds"], [row["id"] for row in traits])
                self.assertCountEqual([(row["actionId"], row["name"], row["description"], row["unlockLevel"])
                                       for row in traits],
                                      [(slot, fields[0], fields[1], expected[slot][1]) for slot, fields in labels[sid]])
                for slot, fields in labels[sid]:
                    self.assertLessEqual(len(fields[0].encode("ascii")), 16, slot)
                    self.assertTrue(fields[1].strip(), slot)
                    self.assertLessEqual(len(fields[1].encode("ascii")), 120, slot)


class EightSoulKits(unittest.TestCase):
    # Ability carrier IDs are shared across branches. Check the name in each
    # branch as well as the size of that Soul's full non-trait action list.
    ACTIONS = {
        "scarletweaver": (14, 784, "Arcane Focus"),
        "royaltactician": (63, 759, "Composure"),
        "trickster": (17, 553, "Steal Strength"),
        "bandit": (15, 553, "Gap: Overextend"),
        "phantom": (14, 553, "Pilfer"),
        "templar": (22, 559, "Grace"),
        "oathbreaker": (27, 789, "Condemnation"),
        "blackbelt": (25, 739, "Iron Palm"),
    }

    def test_menu_and_unlocks_match_character_cache(self):
        def rows(filename):
            result = {}
            for line in (CORE / "data" / filename).read_text(encoding="utf-8").splitlines():
                fields = line.split("\t")
                if fields[0] in {kit[2] for kit in KITS.values()}:
                    key = fields[0], fields[1], int(fields[2])
                    self.assertNotIn(key, result)
                    result[key] = fields[3:]
            return result

        labels, rules = rows("soul_actions.tsv"), rows("visibility.tsv")
        self.assertEqual(labels.keys(), rules.keys())
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        souls = {s["id"]: s for s in json.loads((CORE / "cache/souls.json").read_bytes())["souls"]}
        guides = (CORE / "data/soul_guides.lua").read_text(encoding="utf-8")
        for key, (count, slot, title) in self.ACTIONS.items():
            with self.subTest(soul=key):
                sid = KITS[key][2]
                self.assertEqual(labels[sid, "ability", slot][0], title)
                owned = [e for e in entries if e["soulId"] == sid]
                self.assertEqual(len(owned), count + len(KITS[key][3]))
                self.assertEqual(len(owned), sum(k[0] == sid for k in labels))
                self.assertEqual(len({e["id"] for e in owned}), len(owned))
                for kind in ("ability", "spell", "trait"):
                    self.assertEqual(souls[sid][kind + "Ids"], [e["id"] for e in owned if e["kind"] == kind])
                for entry in owned:
                    kind, number = entry["kind"], entry["actionId"]
                    self.assertEqual(entry["id"], f"{sid}_{kind}_{number}")
                    row = sid, "ability" if kind == "trait" else kind, number
                    self.assertEqual(labels[row], [entry["name"], entry["description"]])
                    self.assertEqual(rules[row], [str(entry["unlockLevel"]), "unlock"])
                    for value, limit in zip(labels[row], (16, 120)):
                        self.assertTrue(0 < len(value.strip().encode("ascii")) <= limit)
                self.assertIn(f'key = "{sid}", id = "{sid}"', guides)
        self.assertNotIn("Spellweave", guides)
        self.assertNotIn("Bladeweave", guides)
        self.assertFalse(any("Yin" in fields[1] for row, fields in labels.items() if row[0] == "scarletweaver"))

    def test_testing_hud_decodes_server_packets(self):
        script = Path(__file__).with_name("eight_soul_hud.lua")
        base = Path(__file__).resolve().parents[1] / "addons/vanacore/soulspire_core"
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            binary = shutil.which("luajit")
            if not binary:
                self.skipTest("LuaJIT unavailable")
            subprocess.run([binary, str(script), str(CORE), str(base)], check=True)
        else:
            LuaRuntime().eval("loadfile")(str(script))(str(CORE), str(base))

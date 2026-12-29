"""Check the actual Testing tables and character cache against Main's eight trait kits."""
import json
from pathlib import Path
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
    ]),
    "phantom": (6, 3, "thf_tank", [
        (238, "Paired Assault", 10),
        (239, "Double-Cross", 10),
        (240, "Bolt Belt", 10),
        (233, "Elusive Presence", 10),
        (242, "Slip", 10),
        (243, "Grand Larceny", 10),
        (16, "Triple Attack", 55),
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
    ]),
}


def trait_rows(filename):
    rows = {key: [] for key in KITS}
    for line in (CORE / "data" / filename).read_text(encoding="utf-8").splitlines():
        fields = line.split("\t")
        if fields[0] in KITS and fields[1] == "ability" and 1536 <= int(fields[2]) < 1792:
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
                self.assertCountEqual([(slot, fields[0]) for slot, fields in labels[key]],
                                      [(slot, title) for slot, (title, _) in expected.items()])
                self.assertCountEqual(rules[key], [(slot, [str(level), "unlock"])
                                                   for slot, (_, level) in expected.items()])
                soul = next(row for row in souls if row["id"] == sid)
                self.assertEqual((soul["jobId"], soul["branchId"], soul["internalKey"]), (job, branch, key))
                traits = [row for row in entries if row["soulId"] == sid and row["kind"] == "trait"]
                self.assertCountEqual(soul["traitIds"], [row["id"] for row in traits])
                self.assertCountEqual([(row["actionId"], row["name"], row["description"], row["unlockLevel"])
                                       for row in traits],
                                      [(slot, fields[0], fields[1], expected[slot][1]) for slot, fields in labels[key]])
                for slot, fields in labels[key]:
                    self.assertLessEqual(len(fields[0].encode("ascii")), 16, slot)
                    self.assertTrue(fields[1].strip(), slot)
                    self.assertLessEqual(len(fields[1].encode("ascii")), 120, slot)

"""Verify the Oathbreaker rows delivered to VanaCore by Testing."""
import json
from pathlib import Path
import unittest


CORE = Path(__file__).resolve().parents[1] / "channels/testing/payload/addons/vanacore/soulspire_core"
# Main's eight_traits.lua grants PLD branch 3 these five bits at level 10.
TRAITS = {
    238: "Forsaken Grace",
    239: "Divine Blade",
    240: "Divine Critical",
    241: "Retribution",
    242: "Communion",
}


def trait_rows(filename):
    for line in (CORE / "data" / filename).read_text(encoding="utf-8").splitlines():
        if line.startswith("oathbreaker\tability\t"):
            _, _, slot, *fields = line.split("\t")
            if 1536 <= int(slot) < 1792:
                yield int(slot), fields


class OathbreakerTraits(unittest.TestCase):
    def test_job_traits_have_names_help_and_level_ten_unlocks(self):
        expected = {1536 + bit: name for bit, name in TRAITS.items()}
        labels = list(trait_rows("soul_actions.tsv"))
        self.assertCountEqual([(slot, fields[0]) for slot, fields in labels], expected.items())
        self.assertCountEqual(trait_rows("visibility.tsv"), [(slot, ["10", "unlock"]) for slot in expected])

        souls = json.loads((CORE / "cache/souls.json").read_bytes())["souls"]
        soul = next(row for row in souls if row["id"] == "pld_dps")
        self.assertEqual((soul["jobId"], soul["branchId"], soul["internalKey"]), (7, 3, "oathbreaker"))
        entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        traits = [row for row in entries if row["soulId"] == soul["id"] and row["kind"] == "trait"]
        self.assertCountEqual(soul["traitIds"], [row["id"] for row in traits])
        self.assertCountEqual([(row["actionId"], row["name"], row["description"], row["unlockLevel"])
                               for row in traits], [(slot, fields[0], fields[1], 10) for slot, fields in labels])
        for slot, fields in labels:
            self.assertLessEqual(len(fields[0].encode("ascii")), 16, expected[slot])
            self.assertTrue(fields[1].strip(), expected[slot])
            self.assertLessEqual(len(fields[1].encode("ascii")), 120, expected[slot])

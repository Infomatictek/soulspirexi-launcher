"""Extract numeric equipment properties from Soulspire's pinned LandSandBoat data.

Run with the server checkout as the argument. No server scripts are executed.
The derived data is supplied under GPL-3.0, like the source tables.
"""
import argparse
import csv
import json
from pathlib import Path
import re
import subprocess

PIN = "091e7409d1c9d702f366dc374115f939393c46ab"
OUTPUT = Path(__file__).resolve().parents[1] / "channels/testing/payload/addons/vanacore/soulspire_loadouts/armor.json"
STATS = set("""
STR DEX AGI VIT MND INT HP MP ATT ACC RATT RACC DEF MACC MATT HASTE_GEAR DOUBLE_ATTACK STORETP
DMG DMGPHYS DMGMAGIC CURE_POTENCY FASTCAST REFRESH ALL_WSDMG_FIRST_HIT ALL_WSDMG_ALL_HITS SNAPSHOT
""".split())


def build(repo):
    def source(path):
        return subprocess.check_output(["git", "show", PIN + ":" + path], cwd=repo, text=True)

    def rows(table):
        for row in re.findall(r"^INSERT INTO \x60" + table + r"\x60 VALUES \((.*?)\);", source(f"sql/{table}.sql"), re.M):
            yield next(csv.reader([row], quotechar="'", escapechar="\\"))

    modifiers = {int(number): name.upper() for name, number in re.findall(
        r"^  (\w+):\s*(\d+)", source("data/enums/mod.yaml"), re.M) if name.upper() in STATS}
    assert set(modifiers.values()) == STATS, STATS - set(modifiers.values())
    result = dict(source="https://github.com/LandSandBoat/server/tree/" + PIN, license="GPL-3.0",
                  items={}, restricted={}, charged={}, augments={}, latents={}, sets=[])
    for row in rows("item_equipment"):
        if int(row[9]):
            result["restricted"][int(row[0])] = int(row[9])
    for row in rows("item_usable"):
        if int(row[6]):
            result["charged"][int(row[0])] = True
    for row in rows("item_mods"):
        item, mod, value = map(int, row)
        if mod in modifiers:
            stats = result["items"].setdefault(item, {})
            stats[modifiers[mod]] = stats.get(modifiers[mod], 0) + value
    for row in rows("augments"):
        identifier, scale, mod, value, pet, _ = map(int, row)
        if not pet and mod in modifiers:
            result["augments"].setdefault(identifier, []).append([modifiers[mod], value, max(scale, 1)])
    for row in rows("item_latents"):
        item, mod, value, condition, param = map(int, row)
        if mod in modifiers:
            result["latents"].setdefault(item, []).append(
                dict(mod=modifiers[mod], value=value, condition=condition, param=param))
    ids = {k: int(v) for k, v in re.findall(r"^\s*(\w+)\s*=\s*(\d+),", source("scripts/enum/item.lua"), re.M)}
    groups = re.sub(r"--[^\n]*", "", source("scripts/globals/gear_sets.lua"))
    for block in re.findall(r"^    \[\d+\]\s*=\s*\{(.*?)^    \},", groups, re.M | re.S):
        items = [ids[name] for name in re.findall(r"xi\.item\.(\w+)", block)]
        least = re.search(r"minEquipped\s*=\s*(\d+)", block)
        least = int(least.group(1)) if least else 2
        bonuses = {stat: list(map(int, re.findall(r"-?\d+", values)))
                   for stat, values in re.findall(r"\{\s*xi\.mod\.(\w+),([^}]+)\}", block) if stat in STATS}
        if bonuses and items:
            most = least + max(map(len, bonuses.values())) - 1
            result["sets"].append(dict(items=items, least=least, most=most, bonuses=bonuses))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", type=Path)
    data = build(parser.parse_args().repo)
    print({k: len(v) for k, v in data.items()})
    OUTPUT.write_text(json.dumps(data, separators=(",", ":"), sort_keys=True) + "\n")

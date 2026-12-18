"""Build an isolated, unsigned Shadowseal Testing preview from adjacent server sources.

Run with a new output directory. The preview has no retail certification. Release
packaging must refresh compatibility against the new registry and client build.
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path

from channel_payload_packaging import assemble_channel, verify_channel_policy

ROOT = Path(__file__).resolve().parents[1]
PREFIX = "channels/testing/payload/"


def encode(value):
    return (json.dumps(value, indent=2) + "\n").encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def stage(out, server):
    sys.path.insert(0, str(server / "tools"))
    import registry_compiler as compiler

    registry = server / "registry"
    souls = compiler.load_json(registry / "souls.json")
    sync = compiler.load_json(registry / "sync_manifest.json")
    revision = sync["registryHash"]
    header = ROOT / "soulspire_native/registry/labels_generated.h"
    if header.read_text() != compiler.render_native_labels_header(souls, revision):
        raise ValueError("Compile and verify the matching server and native registries first")
    identities = compiler.render_runtime_soul_identities_json(souls, revision).encode()
    weapons = compiler.render_client_weapon_config_json(
        souls, compiler.load_json(registry / "weapon_configs.json"), revision
    ).encode()

    if out.is_relative_to(ROOT):
        raise ValueError("Use a fresh preview directory outside the launcher repository")
    out.mkdir(parents=True, exist_ok=False)
    for directory in ("addons", "plugins/ashita4", "dat-overlay", "dat-overlays", "channels/testing/payload"):
        shutil.copytree(ROOT / directory, out / directory)
    for file in ("manifest.json", "registry_sync.json", "channels/testing/modern-client.json"):
        shutil.copyfile(ROOT / file, out / file)
    policy = compiler.load_json(ROOT / "channels/payload-policy.json")
    testing = out / "channels/testing"
    manifest = compiler.load_json(ROOT / "channels/testing/manifest.json")
    files = {e["sourcePath"].removeprefix(PREFIX): e for e in manifest["files"]}

    def read(logical):
        return (out / files[logical]["sourcePath"]).read_bytes()

    def overlay(logical, data):
        target = out / PREFIX / logical
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        files[logical].update(sourcePath=PREFIX + logical, size=len(data), sha256=digest(data))
        policy["testingOverrides"].setdefault(logical, {
            "kind": "stable_freeze_shadow", "category": "soul_identity",
            "promoteToBaseOnStableRelease": True,
            "reason": "Shadowseal presentation for Ninja Support in Testing.",
        })

    for logical in files:
        name = Path(logical).name
        if name == "soul-identities.json":
            overlay(logical, identities)
        elif name == "soul-weapon-config.json":
            overlay(logical, weapons)
        elif name == "soul-companions.json":
            overlay(logical, (registry / "soul_companions_generated.json").read_bytes())
        elif name in ("soul_registry_generated.lua", "soulhud_roster_generated.lua",
                      "soulhud_roster.lua", "data_service.lua", "soulforge_state.lua"):
            original = read(logical).decode()
            updated = original.replace("'Fūin'", "'Shadowseal'").replace("'FUI'", "'SHS'")
            updated = updated.replace("'Nightblade', 'NGB'", "'Shadowseal', 'SHS'")
            updated = updated.replace("fuin = { 9 },", "fuin = { 9 }, shadowseal = { 9 },")
            updated = updated.replace("fuin           = { 9 },", "fuin           = { 9 },\n    shadowseal     = { 9 },")
            if original != updated:
                overlay(logical, updated.encode())

    for core in ("ashita4", "vanacore"):
        cache = f"addons/{core}/soulspire_core/cache/"
        package = json.loads(read(cache + "souls.json"))
        meta = json.loads(read(cache + "manifest.json"))
        ninja, = (s for s in package["souls"] if s["canonicalKey"] == "nightblade")
        ninja.update(displayName="Shadowseal", abbreviation="SHS")
        # Derive the preview version from the records before embedding it in the package.
        content = digest(encode(package["souls"]))[:12]
        version = f"{sync['registryVersion']}+{revision[:8]}.{content}"
        package.update(registryHash=revision, contentVersion=version)
        data = encode(package)
        overlay(cache + "souls.json", data)
        meta.update(registryHash=revision, contentHash=content, contentVersion=version)
        meta["packages"]["souls"].update(sha256=digest(data), size=len(data))
        overlay(cache + "manifest.json", encode(meta))
        if core == "ashita4":
            manifest["clientDataCache"].update(registryHash=revision, contentHash=content,
                contentVersion=version, manifestSha256=digest(encode(meta)))

    manifest["registry"]["hash"] = revision
    # Never transfer certification from the old registry to an unsigned preview.
    manifest.pop("retailCompatibility", None)
    manifest["notes"] = "Local Shadowseal preview only. Retail compatibility pending."
    (testing / "manifest.json").write_bytes(encode(manifest))
    (testing / "registry_sync.json").write_bytes(encode(sync))
    (out / "channels/payload-policy.json").write_bytes(encode(policy))
    errors = verify_channel_policy(out)
    if errors:
        raise ValueError("\n".join(errors))
    for channel in ("stable", "testing"):
        path = out / "manifest.json" if channel == "stable" else testing / "manifest.json"
        subprocess.run([sys.executable, ROOT / "scripts/verify-launcher-manifest.py",
                        out, "--manifest", path], check=True)
        result = assemble_channel(out, channel, out / "assembled" / channel)
        print(channel, result["fileCount"], result["treeSha256"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--server", type=Path, default=ROOT.parent / "soulspirexi")
    args = parser.parse_args()
    stage(args.output.resolve(), args.server.resolve())

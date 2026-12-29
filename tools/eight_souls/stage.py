"""Stage a private unsigned overlay against this checkout's Testing payload."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CORE = Path('addons/vanacore/soulspire_core')
PAYLOAD = ROOT / 'channels/testing/payload'
CACHE = CORE / 'cache'
RECORDS = {'souls': 'souls', 'abilities': 'entries', 'equipment': 'items',
           'talents': 'trees', 'ui_metadata': 'modules', 'weapon_skills': 'weaponSkills'}


def verify_cache(out, server):
    """Check the merged cache the client will actually read, including inherited files."""
    manifest = json.loads((out / CACHE / 'manifest.json').read_bytes())
    sync = json.loads((server / 'registry/sync_manifest.json').read_bytes())
    kits = json.loads((server / 'registry/eight_souls.json').read_bytes())
    if set(manifest['packages']) != set(RECORDS) or manifest['registryHash'] != sync['registryHash']:
        raise SystemExit('Unexpected cache package set or registry hash')
    if not manifest['contentHash'] or manifest['contentVersion'] != (
            f"{sync['registryVersion']}+{sync['registryHash'][:8]}.{manifest['contentHash']}"):
        raise SystemExit('Private cache version mismatch')
    changed = {}
    for name, field in RECORDS.items():
        info = manifest['packages'][name]
        if info['file'] != name + '.json':
            raise SystemExit(f'Invalid package name for {name}')
        relative = CACHE / info['file']
        staged = name in ('souls', 'abilities')
        # Testing only distributes its delta over the launcher's base payload.
        path = out / relative
        if not staged and not path.exists():
            path = PAYLOAD / relative if (PAYLOAD / relative).exists() else ROOT / relative
        raw = path.read_bytes()
        if len(raw) != info['size'] or hashlib.sha256(raw).hexdigest() != info['sha256']:
            raise SystemExit(f'Cache integrity failure in {name}')
        package = json.loads(raw)
        if (package['packageId'] != name or package['schemaVersion'] != info['schemaVersion'] or
                len(package[field]) != info['recordCount']):
            raise SystemExit(f'Incorrect cache schema or record count for {name}')
        if staged:
            if (any(package[key] != manifest[key] for key in ('registryHash', 'contentHash', 'contentVersion')) or
                    manifest['counts'][name] != info['recordCount']):
                raise SystemExit(f'Mismatched cache metadata in {name}')
            changed[name] = package[field]
    souls = {row['id']: row for row in changed['souls']}
    for kit in kits:
        sid = kit['soulId']
        owned = [e for e in changed['abilities'] if e['soulId'] == sid]
        if len(owned) != len(kit['actions']) + len(kit['traits']):
            raise SystemExit(f'Incomplete action cache for {sid}')
        for kind in ('ability', 'spell', 'trait'):
            if souls[sid][kind + 'Ids'] != [e['id'] for e in owned if e['kind'] == kind]:
                raise SystemExit(f'Stale {kind} reference for {sid}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--server', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    out = args.output.resolve()
    if out.is_relative_to(ROOT) or out.is_relative_to(args.server.resolve()):
        parser.error('Use a separate private staging directory')
    check = ['--check'] if args.check else []
    tools = args.server / 'tools'
    subprocess.run([sys.executable, '-X', 'utf8', str(tools / 'compile_eight_souls.py'),
                    '--payload', str(PAYLOAD), '--overlay', str(out), *check], check=True)
    subprocess.run([sys.executable, '-X', 'utf8', str(tools / 'compile_soul_guides.py'),
                    str(out), *check], check=True)
    verify_cache(out, args.server)
    hud = list((HERE / 'soulhud').glob('*.lua'))
    if len(hud) != 3:
        raise SystemExit('Incomplete HUD overlay')
    # Enable the new English macro / local log names only in this paired overlay.
    names = CORE / 'core/weapon_names.lua'
    source = (PAYLOAD / names).read_text(encoding='utf8')
    before = 'if who.job == 7 then return who.branch == 1 or who.branch == 3 end'
    after = 'if who.job == 7 then return who.branch == 1 or who.branch == 2 or who.branch == 3 end'
    if before not in source and after not in source:
        raise SystemExit('Review the Paladin macro gate in the paired client')
    gate = 'if who.job == 8 then return who.branch == 2 end'
    source = source.replace(before, after)
    if gate not in source:
        if 'who.job == 8' in source:
            raise SystemExit('Review the Dark Knight macro gate in the paired client')
        source = source.replace(after, after + '\n    ' + gate)
    pet_gates = ('if who.job == 9 or who.job == 11 then return who.branch == 2 end\n'
                 '    if who.job == 18 then return who.branch == 1 end')
    if pet_gates not in source:
        if 'who.job == 9' in source or 'who.job == 11' in source or 'who.job == 18' in source:
            raise SystemExit('Review the pet tank macro gates in the paired client')
        source = source.replace(gate, gate + '\n    ' + pet_gates)
    translated = source.encode('utf8')
    if not args.check:
        (out / names).parent.mkdir(parents=True, exist_ok=True)
        (out / names).write_bytes(translated)
    if (out / names).read_bytes() != translated:
        raise SystemExit('Stale tank weapon name mapping')
    # Axe techniques are available alongside the two Saurian weapon families.
    service = CORE / 'core/data_service.lua'
    source = (PAYLOAD / service).read_text(encoding='utf8')
    old = '    huntsman       = { 25, 26 },'
    current = '    huntsman       = { 5, 25, 26 },'
    if source.count(old) + source.count(current) != 1:
        raise SystemExit('Review the paired Fangbound weapon families')
    expected = source.replace(old, current).encode('utf8')
    if not args.check:
        (out / service).write_bytes(expected)
    if (out / service).read_bytes() != expected:
        raise SystemExit('Stale Fangbound weapon families')
    # Keep the order of the compact barrier fields identical at both ends.
    bridge = CORE / 'core/soulhud_bridge.lua'
    source = (PAYLOAD / bridge).read_text(encoding='utf8')
    marker = 'local compactHud =\n{\n'
    fields = """    dreadnought = { 'tithe', 'tithe_rem', 'reap_rem', 'veil_hp', 'veil_rem', 'veil_max',
        'spite_hp', 'spite_rem', 'carapace_rem', 'carapace_pow', 'bastion_rem', 'bastion_pow', 'spikes_hp', 'spikes_max' },
"""
    provider = args.server / 'modules/custom/lua/soulspire_soul_hud.lua'
    if marker not in source or fields not in provider.read_text(encoding='utf8'):
        raise SystemExit('Review the paired Dreadnought HUD fields')
    if fields not in source:
        source = source.replace(marker, marker + fields, 1)
    if not args.check:
        (out / bridge).write_bytes(source.encode('utf8'))
    if (out / bridge).read_bytes() != source.encode('utf8'):
        raise SystemExit('Stale Dreadnought HUD bridge')
    hashes = {}
    for file in hud:
        path = out / CORE / 'soulhud' / file.name
        if not args.check:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(file.read_bytes())
        if path.read_bytes() != file.read_bytes():
            raise SystemExit(f'Unexpected HUD file: {path}')
    for file in ['core/weapon_names.lua', 'core/data_service.lua', 'core/soulhud_bridge.lua', *('soulhud/' + f.name for f in hud), 'data/visibility.tsv', 'data/soul_actions.tsv',
                 'data/soul_guides.lua', 'data/soul-identities.json', 'data/soul-weapon-config.json',
                 'data/soul-companions.json', 'cache/manifest.json', 'cache/abilities.json', 'cache/souls.json']:
        path = out / CORE / file
        hashes[path.relative_to(out).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    hints = Path('dat-overlay/ROM/181/74.DAT')
    hashes[hints.as_posix()] = hashlib.sha256((out / hints).read_bytes()).hexdigest()
    inventory = out / 'private-overlay.json'
    report = dict(files=hashes, channel='private', signed=False,
                  inputManifest=hashlib.sha256((ROOT / 'channels/testing/manifest.json').read_bytes()).hexdigest())
    if not args.check:
        inventory.write_text(json.dumps(report, sort_keys=True, indent=2) + '\n', encoding='utf8')
    if json.loads(inventory.read_bytes()) != report:
        raise SystemExit('Stale private inventory')
    print(f'Private overlay verified. {len(hashes)} files, no channel changes.')


if __name__ == '__main__':
    main()

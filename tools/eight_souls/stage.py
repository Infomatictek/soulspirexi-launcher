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
    translated = source.encode('utf8')
    if not args.check:
        (out / names).parent.mkdir(parents=True, exist_ok=True)
        (out / names).write_bytes(translated)
    if (out / names).read_bytes() != translated:
        raise SystemExit('Stale tank weapon name mapping')
    hashes = {}
    for file in hud:
        path = out / CORE / 'soulhud' / file.name
        if not args.check:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(file.read_bytes())
        if path.read_bytes() != file.read_bytes():
            raise SystemExit(f'Unexpected HUD file: {path}')
    for file in ['core/weapon_names.lua', *('soulhud/' + f.name for f in hud), 'data/visibility.tsv', 'data/soul_actions.tsv',
                 'data/soul_guides.lua', 'data/soul-identities.json', 'data/soul-weapon-config.json',
                 'data/soul-companions.json', 'cache/manifest.json', 'cache/abilities.json', 'cache/souls.json']:
        path = out / CORE / file
        hashes[path.relative_to(out).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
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

"""Stage a private unsigned overlay against this checkout's Testing payload."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import unicodedata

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
    labels = json.loads((server / 'registry/soul_names.json').read_bytes())
    native = json.loads((out / CORE / 'data/soul-identities.json').read_bytes())['souls']
    if set(labels) != set(souls) or {r['id'] for r in native} != set(labels) or len(native) != 66:
        raise SystemExit('Expected one native identity and cache record per role')
    for role in native:
        sid = role['id']
        cache = souls[sid]
        if role['name'] != unicodedata.normalize('NFKD', labels[sid]).encode('ascii', 'ignore').decode() or cache['displayName'] != labels[sid] or (
                role['jobId'], role['branch']) != (cache['jobId'], cache['branchId']):
            raise SystemExit(f'Inconsistent identity for {sid}')
    for filename in ('soul_actions.tsv', 'visibility.tsv'):
        for line in (out / CORE / 'data' / filename).read_text(encoding='utf8').splitlines():
            if line and not line.startswith('#') and line.partition('\t')[0] not in labels:
                raise SystemExit(f'Non-role key in {filename}')
    for kit in kits:
        sid = kit['soulId']
        owned = [e for e in changed['abilities'] if e['soulId'] == sid]
        # Soul Mastery is generated separately from the eight base kits.
        mastery = int(sid in ('rdm_dps', 'thf_dps', 'mnk_dps'))
        if (len(owned) != len(kit['actions']) + len(kit['traits']) + mastery or
                sum(e['kind'] == 'trait' and e.get('actionId') == 1786 for e in owned) != mastery):
            raise SystemExit(f'Incomplete action cache for {sid}')
        for kind in ('ability', 'spell', 'trait'):
            if souls[sid][kind + 'Ids'] != [e['id'] for e in owned if e['kind'] == kind]:
                raise SystemExit(f'Stale {kind} reference for {sid}')


def stage_identity(out, check):
    """Include the same role readers as the signed Testing channel."""
    paths = (
        'core/identity.lua', 'crystalsocket/state.lua', 'core/soulforge.lua',
        'soulforge/soulforge_state.lua', 'soulhud/soulhud_roster.lua',
        'modules/character.lua', 'modules/soul_guide.lua', 'modules/soul_ratings.lua',
        'core/drachenward.lua', 'soulforge/soulforge_ui.lua', 'modules/soul_talents.lua',
        'core/peer_actions.lua', 'core/flintlock.lua', 'core/data_service.lua',
        'core/soulhud_bridge.lua', 'core/weapon_names.lua',
    )
    for file in paths:
        target = out / CORE / file
        expected = (PAYLOAD / CORE / file).read_bytes()
        if not check:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(expected)
        if target.read_bytes() != expected:
            raise SystemExit(f'Stale role reader: {file}')
    return paths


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
    subprocess.run([sys.executable, '-X', 'utf8', str(tools / 'generate_soul_equipment.py'),
                    '--launcher', str(ROOT), '--overlay', str(out), *check], check=True)
    verify_cache(out, args.server)
    hud = list((HERE / 'soulhud').glob('*.lua'))
    if len(hud) != 3:
        raise SystemExit('Incomplete HUD overlay')
    # Keep the compact barrier fields identical at both ends.
    source = (PAYLOAD / CORE / 'core/soulhud_bridge.lua').read_text(encoding='utf8')
    fields = """    dreadnought = { 'tithe', 'tithe_rem', 'reap_rem', 'veil_hp', 'veil_rem', 'veil_max',
        'spite_hp', 'spite_rem', 'carapace_rem', 'carapace_pow', 'bastion_rem', 'bastion_pow', 'spikes_hp', 'spikes_max' },
"""
    provider = args.server / 'modules/custom/lua/soulspire_soul_hud.lua'
    if fields not in source or fields not in provider.read_text(encoding='utf8'):
        raise SystemExit('Review the paired Dreadnought HUD fields')
    hashes = {}
    for file in hud:
        path = out / CORE / 'soulhud' / file.name
        if not args.check:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(file.read_bytes())
        if path.read_bytes() != file.read_bytes():
            raise SystemExit(f'Unexpected HUD file: {path}')
    for file in [*stage_identity(out, args.check), 'core/soul_registry_generated.lua', 'soulhud/soulhud_roster_generated.lua', *('soulhud/' + f.name for f in hud), 'data/visibility.tsv', 'data/soul_actions.tsv',
                 'data/soul_guides.lua', 'data/soul-identities.json', 'data/soul-weapon-config.json',
                 'data/soul-companions.json', 'cache/manifest.json', 'cache/abilities.json', 'cache/souls.json']:
        path = out / CORE / file
        hashes[path.relative_to(out).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    for table in ('72.DAT', '74.DAT'):
        path = Path('dat-overlay/ROM/181') / table
        hashes[path.as_posix()] = hashlib.sha256((out / path).read_bytes()).hexdigest()
    weapon_dat = 'dat-overlay/ROM/118/108.DAT'
    hashes[weapon_dat] = hashlib.sha256((out / weapon_dat).read_bytes()).hexdigest()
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

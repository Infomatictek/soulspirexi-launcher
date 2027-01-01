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


def role_hud(source):
    """Select the local renderer only after validating a permanent role ID."""
    start = source.index('function M:resolve_soul_key(')
    end = source.index('function M:ensure_runtime(', start)
    source = source[:start] + """local identities = require('core.soul_registry_generated')

function M:resolve_soul_key(key, job, branch)
    local entry = identities.byId[key]
    if key == nil or key == '' then entry = identities.byJob(job, branch) end
    if not entry or (job and job > 0 and job ~= entry.jobId) then return '' end
    return entry.internalKey
end

""" + source[end:]
    for old, new in (
        ('function M:_apply_hud_payload(soul_key, job_id, unlocked, kv, now)',
         'function M:_apply_hud_payload(soul_key, job_id, unlocked, kv, now)\n'
         '    local role_id = soul_key\n'
         '    soul_key = self:resolve_soul_key(role_id, job_id)\n'
         "    if role_id ~= '' and soul_key == '' then return false end"),
        ('self.identity.by_key[soul_key]', 'self.identity.by_key[role_id]'),
        ("if type(snap) == 'table' then",
         "if type(snap) == 'table' and (not snap.soul_key or snap.soul_key == '' or "
         "self:resolve_soul_key(snap.soul_key) ~= '') then"),
        ('st.soul_key = snap.soul_key', 'st.soul_key = self:resolve_soul_key(snap.soul_key)'),
    ):
        if source.count(old) != 1:
            raise ValueError('Review the Testing HUD identity decoder')
        source = source.replace(old, new)
    return source


def identity_reader(source):
    """Read the same ID as VanaCore, without deriving identifiers from labels."""
    def replace_block(start, end, replacement=''):
        nonlocal source
        i = source.index(start)
        source = source[:i] + replacement + source[source.index(end, i):]

    replace_block('local function normalize_key(', 'local function decode_json(')
    replace_block('local function build_generated_key_map()', 'local function read_first(')
    replace_block('    local gen_keys = build_generated_key_map()', '\n')
    replace_block('                local gen_meta =', '                    local rec =', """                local key = item.id
                local role = generatedReg and generatedReg.byId[key]
                if role and j == role.jobId and b == role.branchId and name ~= '' then
""")
    replace_block('                    -- Index canonicalKey', '                    self.by_pair[pair] = rec')
    replace_block('        local k = normalize_key(key)', '    end', '        return self.by_key[key]\n')
    return source


def stage_identity(out, check):
    paths = []
    for file, patches in (
        ('core/identity.lua', []),
        ('crystalsocket/state.lua', [
            ("pcall(require, 'soul_registry_generated')", "pcall(require, 'core.soul_registry_generated')"),
            ("soulRegistry and soulRegistry.resolve and soulRegistry.resolve(e.key)", "soulRegistry and soulRegistry.byId[e.key]"),
        ]),
        ('core/soulforge.lua', [
            ('self.spec_name    = parts[9] or self.spec_name',
             "self.spec_name    = require('core.soul_registry_generated').displayName(parts[9], 'Base')"),
        ]),
        ('soulforge/soulforge_state.lua', []),
        ('soulhud/soulhud_roster.lua', []),
        ('modules/character.lua', [
            ('key          = s.internalKey,', 'key          = s.id,'),
            ('key          = cs.internalKey,', 'key          = cs.id,'),
            ('key          = reg.internalKey,', 'key          = reg.id,'),
            ('self.soul_registry.resolve and self.soul_registry.resolve(ce.key)', 'self.soul_registry.byId[ce.key]'),
        ]),
        ('modules/soul_guide.lua', [
            ("if row.key == selected or row.id == selected or\n"
             "           (selected == 'aegistemplar' and row.key == 'defender') then", "if row.id == selected then"),
        ]),
        ('core/peer_actions.lua', [
            ('registry.resolve(d:sub(23+n, last))', 'registry.byId[d:sub(23+n, last)]'),
            ("registry.resolve('skyborn')", "registry.byId['drg_tank']"),
            ("internalKey == 'skyborn'", "id == 'drg_tank'"),
            ("internalKey ~= 'skyborn'", "id ~= 'drg_tank'"),
            ("internalKey == 'valkyrie'", "id == 'whm_support'"),
        ]),
        ('core/flintlock.lua', [("== 'flintlock'", "== 'cor_ranged_dps'")]),
    ):
        path = CORE / file
        text = ((PAYLOAD / path) if (PAYLOAD / path).exists() else (ROOT / path)).read_text(encoding='utf8')
        if file == 'soulhud/soulhud_roster.lua':
            text = """local M = { list = {} }
local byKey = {}
for _, row in ipairs(require('soulhud.soulhud_roster_generated')) do
    byKey[row.key] = row
    if row.primary then M.list[#M.list + 1] = row end
end
""" + text[text.index('M.ROLE_LABEL ='):]
        if file == 'soulforge/soulforge_state.lua':
            start = text.index("            if parts[10] and parts[10] ~= '' then", text.index("state.rawSpecKey  = parts[9]"))
            end = text.index("            state.soulRole =", start)
            text = text[:start] + "            state.specKey = parts[10] or 'base'\n" + text[end:]
        if file == 'core/identity.lua':
            text = identity_reader(text)
        for before, after in patches:
            if before not in text:
                raise ValueError(f'Review the role IDs in {file}')
            text = text.replace(before, after)
        if not check:
            (out / path).parent.mkdir(parents=True, exist_ok=True)
            (out / path).write_bytes(text.encode())
        if (out / path).read_bytes() != text.encode():
            raise SystemExit(f'Stale role IDs in {file}')
        paths.append(file)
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
    # Preserve the Testing macro gate alongside the action and visibility tables.
    names = CORE / 'core/weapon_names.lua'
    translated = (PAYLOAD / names).read_bytes()
    if not args.check:
        (out / names).parent.mkdir(parents=True, exist_ok=True)
        (out / names).write_bytes(translated)
    if (out / names).read_bytes() != translated:
        raise SystemExit('Stale Soul weapon name mapping')
    # Axe techniques are available alongside the two Saurian weapon families.
    service = CORE / 'core/data_service.lua'
    source = (PAYLOAD / service).read_text(encoding='utf8')
    # Role IDs are the only cache keys. Job/branch indexing stays numeric.
    start = source.index("            if type(s.internalKey)")
    end = source.index("            local jid = tonumber(s.jobId)", start)
    source = source[:start] + source[end:]
    source = source.replace(" or self.souls_by_key[string.lower(key_or_name)]", "")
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
    source = role_hud((PAYLOAD / bridge).read_text(encoding='utf8'))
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
    for file in [*stage_identity(out, args.check), 'core/weapon_names.lua', 'core/data_service.lua', 'core/soulhud_bridge.lua', 'core/soul_registry_generated.lua', 'soulhud/soulhud_roster_generated.lua', *('soulhud/' + f.name for f in hud), 'data/visibility.tsv', 'data/soul_actions.tsv',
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

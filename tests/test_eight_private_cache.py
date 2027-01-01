"""Check private cache verification against the actual Testing delta and inherited packages."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from tools.eight_souls import stage


class PrivateCacheTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.out = Path(temp.name)
        self.server = self.out / 'source'
        self.cache = self.out / stage.CACHE
        self.cache.mkdir(parents=True)
        registry = self.server / 'registry'
        registry.mkdir(parents=True)
        self.meta = json.loads((stage.PAYLOAD / stage.CACHE / 'manifest.json').read_bytes())
        self.meta.update(registryHash='0123456789abcdef', contentHash='abcdef123456',
                         contentVersion='private+01234567.abcdef123456')
        (registry / 'sync_manifest.json').write_text(
            '{"registryHash":"0123456789abcdef","registryVersion":"private"}', encoding='utf8')
        (registry / 'eight_souls.json').write_text(
            '[{"soulId":"thf_tank","actions":[{}],"traits":[]}]', encoding='utf8')
        data = self.out / stage.CORE / 'data'
        data.mkdir(parents=True)
        ids = ['thf_tank', 'rdm_dps'] + [f'role_{i}' for i in range(64)]
        self.roles = {sid: dict(id=sid, jobId=i // 3 + 1, branchId=i % 3 + 1, displayName=f'Name{i}')
                      for i, sid in enumerate(ids)}
        labels = {sid: role['displayName'] for sid, role in self.roles.items()}
        (registry / 'soul_names.json').write_text(json.dumps(labels))
        native = [dict(id=r['id'], jobId=r['jobId'], branch=r['branchId'], name=r['displayName'])
                  for r in self.roles.values()]
        (data / 'soul-identities.json').write_text(json.dumps(dict(souls=native)))
        for name in ('soul_actions.tsv', 'visibility.tsv'):
            (data / name).write_text('thf_tank\t1\n')
        self.soul = dict(id='thf_tank', abilityIds=['pilfer'], traitIds=[], spellIds=[])
        self.package('souls', [self.soul])
        self.package('abilities', [dict(soulId='thf_tank', kind='ability', id='pilfer')])

    def package(self, name, rows):
        if name == 'souls':
            overrides = {row['id']: row for row in rows}
            rows = [{**role, **overrides.get(sid, {})} for sid, role in self.roles.items()]
        pkg = {key: self.meta[key] for key in ('registryHash', 'contentHash', 'contentVersion')}
        pkg.update(packageId=name, schemaVersion=1)
        pkg[stage.RECORDS[name]] = rows
        raw = json.dumps(pkg).encode()
        (self.cache / (name + '.json')).write_bytes(raw)
        self.meta['packages'][name].update(size=len(raw), sha256=hashlib.sha256(raw).hexdigest(),
                                           recordCount=len(rows))
        self.meta['counts'][name] = len(rows)
        (self.cache / 'manifest.json').write_text(json.dumps(self.meta), encoding='utf8')

    def test_native_label_must_match_folded_spelling(self):
        path = self.server / 'registry/soul_names.json'
        labels = json.loads(path.read_bytes())
        labels['thf_tank'] = 'Fūin'
        path.write_text(json.dumps(labels))
        self.roles['thf_tank']['displayName'] = 'Fūin'
        self.package('souls', [self.soul])
        with self.assertRaisesRegex(SystemExit, 'Inconsistent identity'):
            stage.verify_cache(self.out, self.server)
        native = self.out / stage.CORE / 'data/soul-identities.json'
        native.write_text(native.read_text().replace('Name0', 'Fuin'))
        stage.verify_cache(self.out, self.server)

    def test_display_name_is_rejected_as_a_key(self):
        (self.out / stage.CORE / 'data/visibility.tsv').write_text('Name0\t1\n')
        with self.assertRaisesRegex(SystemExit, 'Non-role key'):
            stage.verify_cache(self.out, self.server)

    def test_inherited_files_are_verified(self):
        stage.verify_cache(self.out, self.server)
        (self.cache / 'equipment.json').write_bytes(b'{}')
        with self.assertRaisesRegex(SystemExit, 'integrity failure in equipment'):
            stage.verify_cache(self.out, self.server)

    def test_mastery_is_additional_to_the_base_kit(self):
        (self.server / 'registry/eight_souls.json').write_text(
            '[{"soulId":"rdm_dps","actions":[],"traits":[]}]', encoding='utf8')
        self.package('souls', [dict(id='rdm_dps', abilityIds=[], traitIds=['mastery'], spellIds=[])])
        self.package('abilities', [dict(soulId='rdm_dps', kind='trait', id='mastery', actionId=1786)])
        stage.verify_cache(self.out, self.server)
        self.package('abilities', [dict(soulId='rdm_dps', kind='trait', id='mastery', actionId=1704)])
        with self.assertRaisesRegex(SystemExit, 'Incomplete action cache'):
            stage.verify_cache(self.out, self.server)

    def test_stale_reference_rejected_even_with_matching_package_hash(self):
        self.soul['abilityIds'] = ['retired_ability']
        self.package('souls', [self.soul])
        with self.assertRaisesRegex(SystemExit, 'Stale ability reference'):
            stage.verify_cache(self.out, self.server)

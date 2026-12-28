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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--server', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    out = args.output.resolve()
    if out.is_relative_to(ROOT) or out.is_relative_to(args.server.resolve()):
        parser.error('Use a separate private staging directory')
    cmd = [sys.executable, '-X', 'utf8', str(args.server / 'tools/compile_eight_souls.py'),
           '--payload', str(PAYLOAD), '--overlay', str(out)]
    subprocess.run(cmd + (['--check'] if args.check else []), check=True)
    hud = list((HERE / 'soulhud').glob('*.lua'))
    if len(hud) != 3:
        raise SystemExit('Incomplete HUD overlay')
    hashes = {}
    for file in hud:
        path = out / CORE / 'soulhud' / file.name
        if not args.check:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(file.read_bytes())
        if path.read_bytes() != file.read_bytes():
            raise SystemExit(f'Unexpected HUD file: {path}')
    for file in [*('soulhud/' + f.name for f in hud), 'data/visibility.tsv', 'data/soul_actions.tsv',
                 'cache/manifest.json', 'cache/abilities.json']:
        path = out / CORE / file
        hashes[path.relative_to(out).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    inventory = out / 'private-overlay.json'
    report = dict(files=hashes, channel='private', signed=False,
                  inputManifest=hashlib.sha256((ROOT / 'channels/testing/manifest.json').read_bytes()).hexdigest())
    if not args.check:
        inventory.write_text(json.dumps(report, sort_keys=True, indent=2) + '\n', encoding='utf8')
    if json.loads(inventory.read_bytes()) != report:
        raise SystemExit('Stale private inventory')
    print('Private overlay verified. 7 files, no channel changes.')


if __name__ == '__main__':
    main()

"""Build the per-hand VanaCore Pivot overlay using this install's effective file tables."""
import argparse
import hashlib
import os
import shutil
import struct
import tempfile
from pathlib import Path

from flintlock_pair import Gun, compose, require


# Index zero is an empty hand. Keep the order stable for saved and broadcast looks.
MODELS = (0, 57, 58, 59, 60, 63, 83, 85, 90, 92, 93, 94, 95, 97, 99, 103, 107,
          109, 120, 123, 127, 134, 139, 143, 149, 152, 155)
RACE_BASES = (9416, 12592, 15768, 18944, 22120, 25520, 28696)
FILE_BASE = 500000
PLACE_BASE = 448 * 128
SPAN = len(MODELS) ** 2
NAME = "flintlock-independent-models"


def dat_path(place):
    return Path("ROM", str(place >> 7), f"{place & 127}.DAT")


def build(game, compact, overlays, stage):
    roots = [*overlays, game]

    def effective(rel):
        return next((root / rel for root in roots if (root / rel).is_file()), None)

    # Mirror the install's resolved tables and retain custom entries from its
    # other active overlays. All volume tables must cover the new file-ID range.
    tables = []
    for rom in range(1, 21):
        suffix = str(rom) if rom > 1 else ""
        folder = Path("ROM" + suffix) if suffix else Path()
        f, v = (folder / (key + suffix + ".DAT") for key in ("FTABLE", "VTABLE"))
        fp, vp = effective(f), effective(v)
        require(bool(fp) == bool(vp), f"Incomplete volume {rom} tables")
        if fp:
            places, volumes = bytearray(fp.read_bytes()), bytearray(vp.read_bytes())
            require(len(places) == 2*len(volumes), f"Inconsistent volume {rom} tables")
            require(not any(volumes[FILE_BASE:FILE_BASE+SPAN*7]), "Pair file IDs already in use")
            for idx, vol in enumerate(volumes):
                if vol == 1:
                    place, = struct.unpack_from("<H", places, 2*idx)
                    require(not PLACE_BASE <= place < PLACE_BASE+SPAN*7, "Model ROM paths already registered")
            tables.append((rom, f, v, places, volumes))
    require(tables and tables[0][0] == 1, "Missing base game tables")
    entries = max(FILE_BASE + SPAN*len(RACE_BASES), *(len(row[4]) for row in tables))
    _, _, _, base_places, base_volumes = tables[0]
    for _, f, v, places, volumes in tables:
        places.extend(bytes(2*entries-len(places)))
        volumes.extend(bytes(entries-len(volumes)))

    for race, base in enumerate(RACE_BASES):
        guns = [None]
        for model in MODELS[1:]:
            source_id = base + model
            require(base_volumes[source_id] == 1, f"Missing source model {model} in race {race}")
            source, = struct.unpack_from("<H", base_places, 2*source_id)
            guns.append(Gun((compact / dat_path(source)).read_bytes()))
        for main, primary in enumerate(guns):
            for sub, secondary in enumerate(guns):
                if main == sub:
                    continue  # The stock Akimbo model already depicts two identical guns.
                offset = race*SPAN + main*len(MODELS) + sub
                place, file_id = PLACE_BASE+offset, FILE_BASE+offset
                dest = dat_path(place)
                require(effective(dest) is None, f"Occupied model path {dest}")
                target = stage / dest
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(compose(primary, secondary))
                struct.pack_into("<H", base_places, 2*file_id, place)
                base_volumes[file_id] = 1
        print(f"Built 702 appearances for {guns[1].rig.decode()}", flush=True)

    for _, f, v, places, volumes in tables:
        (stage / f).parent.mkdir(parents=True, exist_ok=True)
        (stage / f).write_bytes(places)
        (stage / v).write_bytes(volumes)
    (stage / "flintlock-pairs-v1").write_bytes(b"FLP1")


def sync_profile(game, profile):
    """Refresh only the launcher's generated Pivot folder, retaining it if the build fails."""
    import msvcrt

    pivot = profile / "pivot"
    compact = pivot / "flintlock-akimbo-compact"
    roots = [pivot / "soulspirexi", compact]
    dest = pivot / NAME
    backup = profile / (NAME + ".previous")
    marker = "flintlock-pairs-v1"
    with (profile / ".flintlock-model-build.lock").open("a+b") as guard:
        guard.seek(0)
        msvcrt.locking(guard.fileno(), msvcrt.LK_NBLCK, 1)
        # A stopped launcher can leave the old complete folder here during activation.
        if backup.exists() and not dest.exists():
            require((backup / marker).read_bytes() == b"FLP1", "Unrecognized backup folder")
            backup.rename(dest)
        digest = hashlib.sha256(b"Flintlock pair layout v1")
        for rom in range(1, 21):
            suffix = str(rom) if rom > 1 else ""
            for kind in ("FTABLE", "VTABLE"):
                rel = (Path("ROM"+suffix) if suffix else Path()) / (kind+suffix+".DAT")
                source = next((p / rel for p in [*roots, game] if (p / rel).is_file()), None)
                if source:
                    digest.update(str(rel).encode())
                    digest.update(source.read_bytes())
        assets = sorted((compact / "ROM").rglob("*.DAT"))
        require(len(assets) == 278, "Compact Flintlock overlay is incomplete")
        for file in assets:
            digest.update(file.relative_to(compact).as_posix().encode())
            digest.update(file.read_bytes())
        stamp = digest.hexdigest()
        signature = dest / "input.sha256"
        if (signature.is_file() and signature.read_text() == stamp and
                (dest / marker).is_file() and (dest / dat_path(PLACE_BASE+1)).is_file() and
                (dest / "FTABLE.DAT").is_file() and (dest / "VTABLE.DAT").is_file()):
            return
        if dest.exists():
            require((dest / marker).read_bytes() == b"FLP1", "Unrecognized existing overlay folder")
        if backup.exists():
            require((backup / marker).read_bytes() == b"FLP1", "Unrecognized backup folder")
            shutil.rmtree(backup)
        with tempfile.TemporaryDirectory(dir=profile) as temp:
            stage = Path(temp) / NAME
            stage.mkdir()
            build(game, compact, roots, stage)
            (stage / "input.sha256").write_text(stamp)
            if dest.exists():
                dest.rename(backup)
            try:
                stage.rename(dest)
            except OSError:
                if backup.exists():
                    backup.rename(dest)
                raise
        if backup.exists():
            shutil.rmtree(backup)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--compact", type=Path, default=Path(__file__).resolve().parents[1] /
                        "dat-overlays" / "flintlock-akimbo-compact")
    parser.add_argument("--overlay", type=Path, action="append", default=[],
                        help="Existing active table overlays, highest priority first (repeatable)")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--output", type=Path, help="New Pivot overlay directory")
    mode.add_argument("--sync-profile", type=Path, help="Managed Modern Native launcher profile")
    args = parser.parse_args()
    if args.sync_profile:
        sync_profile(args.game, args.sync_profile)
        raise SystemExit(0)
    dest = args.output.resolve()
    require(not dest.exists(), f"Output already exists: {dest}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
        stage = Path(temp) / NAME
        stage.mkdir()
        build(args.game, args.compact, args.overlay, stage)
        os.rename(stage, dest)

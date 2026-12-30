#!/usr/bin/env python3
"""Builds and verifies channels/testing/manifest.json independently of Stable manifest.json.

Never modifies Stable manifest.json or Stable plugins/addons/dat-overlay payloads.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

TEXT_LF_SUFFIXES = {
    ".lua", ".md", ".json", ".yml", ".yaml", ".py", ".cs", ".xaml",
    ".csproj", ".tsv", ".txt", ".csv", ".cfg", ".ini", ".conf",
}

TESTING_SEMVER_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)-testing\.(\d+)$")


def parse_testing_semver(version: str) -> tuple[int, int, int, int] | None:
    m = TESTING_SEMVER_RE.match(version.strip())
    if not m:
        return None
    return tuple(int(part) for part in m.groups())


def _fetch_remote_canonical_manifest_version(repo_root: Path, stable_manifest: dict) -> str | None:
    """Fetch the current remote canonical Testing manifestVersion from main (HTTP raw or git origin/main)."""
    repo_cfg = stable_manifest.get("repo") or {}
    owner = str(repo_cfg.get("owner") or "Infomatictek").strip()
    name = str(repo_cfg.get("name") or "soulspirexi-launcher").strip()
    url = f"https://raw.githubusercontent.com/{owner}/{name}/main/channels/testing/manifest.json"
    try:
        req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "SoulspireReleaseGov/1.0"})
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            if isinstance(data, dict):
                ver = str(data.get("manifestVersion") or "").strip()
                if ver:
                    return ver
    except Exception:
        pass

    # Fallback to local git tracking ref origin/main when offline
    try:
        proc = subprocess.run(
            ["git", "-C", str(repo_root), "show", "origin/main:channels/testing/manifest.json"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            data = json.loads(proc.stdout)
            if isinstance(data, dict):
                ver = str(data.get("manifestVersion") or "").strip()
                if ver:
                    return ver
    except Exception:
        pass
    return None


def validate_canonical_testing_governance(
    repo_root: Path,
    testing_dir: Path,
    *,
    manifest_version: str,
    repo_branch: str | None,
    allow_non_main_branch: bool = False,
    allow_same_version: bool = False,
    remote_manifest_version: str | None = None,
    check_remote: bool = True,
) -> None:
    """Enforce single authoritative Testing manifest governance:
    - Canonical Testing must target `main` (prevents feature-branch manifest collisions).
    - Canonical Testing manifest versions must be strictly monotonically increasing SemVer
      against BOTH local AND remote canonical `main` manifests.
    - No stale addon override for the render probe may exist under channels/testing/payload/addons/.
    - Canonical probe Lua (when present) must include mandatory provenance fields.
    - Registry hash compatibility (when registry_sync.json is present) must match manifest.json.
    """
    effective_branch = (repo_branch or "main").strip()
    if not allow_non_main_branch and effective_branch != "main":
        raise ValueError(
            f"Refusing to publish canonical Testing manifest from non-main branch {effective_branch!r}. "
            "Merge changes into 'main' first so all Testing clients receive one unified canonical payload."
        )

    new_ver = parse_testing_semver(manifest_version)
    if new_ver is None:
        raise ValueError(
            f"Canonical Testing manifestVersion {manifest_version!r} must match "
            "'MAJOR.MINOR.PATCH-testing.N' (e.g. '2.2.2-testing.2')."
        )

    versions_to_check: list[tuple[str, str]] = []
    existing_manifest_path = testing_dir / "manifest.json"
    if existing_manifest_path.is_file():
        try:
            existing_data = json.loads(existing_manifest_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            existing_data = None
        if isinstance(existing_data, dict):
            existing_ver_str = str(existing_data.get("manifestVersion") or "").strip()
            if existing_ver_str:
                versions_to_check.append(("local", existing_ver_str))

    if remote_manifest_version:
        versions_to_check.append(("remote", remote_manifest_version.strip()))
    elif check_remote and (repo_root / ".git").exists():
        stable_path = repo_root / "manifest.json"
        stable_data = json.loads(stable_path.read_text(encoding="utf-8")) if stable_path.is_file() else {}
        fetched_remote = _fetch_remote_canonical_manifest_version(repo_root, stable_data)
        if fetched_remote:
            versions_to_check.append(("remote", fetched_remote))

    for source_label, existing_ver_str in versions_to_check:
        existing_ver = parse_testing_semver(existing_ver_str)
        if existing_ver is not None:
            if allow_same_version:
                if new_ver < existing_ver:
                    raise ValueError(
                        f"Refusing non-monotonic Testing manifest version {manifest_version!r} "
                        f"< {source_label} {existing_ver_str!r}."
                    )
            elif new_ver <= existing_ver:
                raise ValueError(
                    f"Refusing non-monotonic Testing manifest version {manifest_version!r} "
                    f"<= {source_label} {existing_ver_str!r}. Increment the testing revision."
                )

    # Verify registry compatibility when registry_sync.json is present
    reg_sync_path = repo_root / "registry_sync.json"
    stable_path = repo_root / "manifest.json"
    if reg_sync_path.is_file() and stable_path.is_file():
        reg_sync = json.loads(reg_sync_path.read_text(encoding="utf-8"))
        stable_data = json.loads(stable_path.read_text(encoding="utf-8"))
        sync_hash = str(reg_sync.get("registryHash") or "").strip()
        manifest_reg_hash = str((stable_data.get("registry") or {}).get("hash") or "").strip()
        if sync_hash and manifest_reg_hash and sync_hash != manifest_reg_hash:
            raise ValueError(
                f"Registry hash mismatch before Testing publication: "
                f"registry_sync.json ({sync_hash}) != manifest.json ({manifest_reg_hash})."
            )

    stale_probe_override = (
        testing_dir
        / "payload"
        / "addons"
        / "ashita4"
        / "soulspire_core"
        / "core"
        / "weapon_render_probe.lua"
    )
    if stale_probe_override.exists():
        raise ValueError(
            f"Stale probe override detected at {stale_probe_override}. "
            "Canonical Testing must inherit addons/ashita4/soulspire_core/core/weapon_render_probe.lua."
        )

    canonical_probe = (
        repo_root / "addons" / "ashita4" / "soulspire_core" / "core" / "weapon_render_probe.lua"
    )
    if canonical_probe.is_file():
        probe_text = canonical_probe.read_text(encoding="utf-8")
        for required in ("M.PROBE_VERSION", '"captureId"', '"generatedAtUtc"', '"loadedLuaPath"'):
            if required not in probe_text:
                raise ValueError(
                    f"Canonical weapon render probe is missing required provenance token: {required}"
                )


def sha256_file(path: Path) -> tuple[str, int]:
    raw = path.read_bytes()
    if path.suffix.lower() in TEXT_LF_SUFFIXES and b"\r\n" in raw:
        raw = raw.replace(b"\r\n", b"\n")
        path.write_bytes(raw)
    return hashlib.sha256(raw).hexdigest(), len(raw)


def load_module(script_path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, str(script_path))
    if not spec or not spec.loader:
        raise RuntimeError(f"Could not load module: {script_path}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def build_testing_manifest(
    repo_root: Path,
    *,
    crystaljobs_dll: Path | None,
    build_info: Path | None,
    manifest_version: str,
    server_version: str,
    server_branch: str,
    server_commit: str,
    server_image: str,
    crystaljobs_hooks: int,
    testing_notes: str,
    repo_branch: str | None = None,
    candidate: str = "default-27hook",
    provenance_json: Path | None = None,
    modern_client_json: Path | None = None,
    allow_non_main_branch: bool = False,
    allow_same_version: bool = False,
) -> Path:
    repo_root = repo_root.resolve()
    stable_manifest_path = repo_root / "manifest.json"
    if not stable_manifest_path.is_file():
        raise FileNotFoundError(f"Stable manifest not found: {stable_manifest_path}")

    candidate_dirs = {
        "default-27hook": repo_root / "channels" / "testing",
        "registry-24hook": repo_root / "channels" / "testing-registry-24hook",
        "search-legacy-text": repo_root / "channels" / "testing-search-legacy-text",
        "search-aligned-text": repo_root / "channels" / "testing-search-aligned-text",
        "core-ui-24hook": repo_root / "channels" / "testing-core-ui",
    }
    if candidate not in candidate_dirs:
        raise ValueError(f"Unknown Testing candidate {candidate!r}; expected one of {tuple(candidate_dirs)}")
    if candidate == "default-27hook" and crystaljobs_hooks < 26:
        raise ValueError(
            "Refusing to replace the 27-hook Testing channel with a 24-hook DLL. "
            "Use --candidate registry-24hook (or search-legacy-text / search-aligned-text) to publish an isolated 24-hook candidate."
        )

    testing_dir = candidate_dirs[candidate]
    if candidate == "default-27hook":
        validate_canonical_testing_governance(
            repo_root,
            testing_dir,
            manifest_version=manifest_version,
            repo_branch=repo_branch,
            allow_non_main_branch=allow_non_main_branch,
            allow_same_version=allow_same_version,
        )
        if not repo_branch and not allow_non_main_branch:
            repo_branch = "main"
    payload_root = testing_dir / "payload"
    payload_root.mkdir(parents=True, exist_ok=True)

    # Verify and stage the candidate native DLL (soulspire_native.dll or legacy crystaljobs.dll) when provided
    staged_dll_sha: str | None = None
    if crystaljobs_dll is not None:
        is_soulspire_native = crystaljobs_dll.name.lower() == "soulspire_native.dll"
        if is_soulspire_native:
            dll_verifier = load_module(repo_root / "scripts" / "verify-soulspire-native-dll.py", "verify_soulspire_native_dll")
            dll_verifier.verify_dll(
                crystaljobs_dll,
                require_27_hooks=(crystaljobs_hooks >= 27),
                require_31_hooks=(crystaljobs_hooks >= 31),
                build_info_path=build_info,
                manifest_path=None,
            )
            dest_dll = payload_root / "plugins" / "ashita4" / "soulspire_native.dll"
        else:
            dll_verifier = load_module(repo_root / "scripts" / "verify-crystaljobs-dll.py", "verify_crystaljobs_dll")
            dll_verifier.verify_dll(
                crystaljobs_dll,
                require_26_hooks=(crystaljobs_hooks >= 26),
                build_info_path=build_info,
                manifest_path=None,
            )
            dest_dll = payload_root / "plugins" / "ashita4" / "crystaljobs.dll"
        dest_dll.parent.mkdir(parents=True, exist_ok=True)
        if crystaljobs_dll.resolve() != dest_dll.resolve():
            shutil.copy2(crystaljobs_dll, dest_dll)
        staged_dll_sha, _ = sha256_file(dest_dll)

    if provenance_json is not None and provenance_json.is_file():
        dest_prov = testing_dir / "crystaljobs-provenance.json"
        if provenance_json.resolve() != dest_prov.resolve():
            shutil.copy2(provenance_json, dest_prov)

    stable_manifest = json.loads(stable_manifest_path.read_text(encoding="utf-8"))
    testing_manifest = copy.deepcopy(stable_manifest)

    testing_manifest["channel"] = "testing"
    testing_manifest["candidateId"] = candidate
    testing_manifest["manifestVersion"] = manifest_version
    testing_manifest["tagline"] = "Soul Crystals • Soul Actions • Faerie Companions"
    testing_manifest["version"] = manifest_version
    testing_manifest["notes"] = testing_notes
    testing_manifest["minLauncherVersion"] = "2.1.0"
    testing_manifest["serverCompatibility"] = {
        "version": server_version,
        "branch": server_branch,
        "commit": server_commit,
        "dockerImage": server_image,
        "crystalJobsHooks": crystaljobs_hooks,
        "notes": testing_notes,
    }
    if candidate == "core-ui-24hook":
        testing_manifest["stagingServer"] = {
            "name": "SoulspireXI Staging",
            "host": "192.168.86.117",
            "useHairpin": False,
            "localLoopbackHost": "127.0.0.1",
            "ports": {
                "auth": 55231,
                "data": 55230,
                "view": 55001,
                "search": 55002,
                "profile": 51221,
                "profileIrc": 51241,
                "map": 55230,
            },
            "notes": (
                "Isolated SoulspireXI Staging server (+1000 alternate ports). "
                "Managed in-process loopback TCP relay requires no administrator privileges "
                "and never modifies Windows netsh portproxy rules."
            ),
        }

    if candidate in ("registry-24hook", "search-legacy-text", "search-aligned-text", "core-ui-24hook"):
        reg_sync_path = repo_root / "registry_sync.json"
        reg_sync = json.loads(reg_sync_path.read_text(encoding="utf-8")) if reg_sync_path.is_file() else {}
        prov = json.loads(provenance_json.read_text(encoding="utf-8-sig")) if (provenance_json and provenance_json.is_file()) else {}
        testing_manifest["registry"] = {
            "version": str(reg_sync.get("registryVersion") or ""),
            "hash": str(reg_sync.get("registryHash") or ""),
            "idLockStatus": str(reg_sync.get("idLockStatus") or ""),
            "nativeDllCompiledHash": str(prov.get("compiledRegistryHash") or reg_sync.get("registryHash") or ""),
            "nativeDllSha256": staged_dll_sha or str(prov.get("dllSha256") or ""),
            "nativeDllClientVerified": False,  # Never mark client-verified from CI alone
            "nativeHooks": crystaljobs_hooks,
            "crystalJobsHooks": crystaljobs_hooks,
        }
    elif isinstance(testing_manifest.get("registry"), dict):
        effective_dll_sha = staged_dll_sha
        if not effective_dll_sha:
            for entry in testing_manifest.get("files", []):
                if entry.get("category") == "plugin" and str(entry.get("targetPath", "")).lower().endswith("soulspire_native.dll"):
                    effective_dll_sha = str(entry.get("sha256") or "")
                    break
        if effective_dll_sha:
            testing_manifest["registry"]["nativeDllSha256"] = effective_dll_sha
            testing_manifest["registry"]["nativeDllClientVerified"] = False
            testing_manifest["registry"]["nativeHooks"] = crystaljobs_hooks
            testing_manifest["registry"]["crystalJobsHooks"] = crystaljobs_hooks

    channel_sync = testing_dir / "registry_sync.json"
    if channel_sync.is_file() and isinstance(testing_manifest.get("registry"), dict):
        registry = json.loads(channel_sync.read_text(encoding="utf-8"))
        testing_manifest["registry"].update(version=registry["registryVersion"], hash=registry["registryHash"],
                                            idLockStatus=registry["idLockStatus"])

    if repo_branch:
        repo_cfg = testing_manifest.setdefault("repo", {})
        owner = repo_cfg.get("owner", "Infomatictek")
        name = repo_cfg.get("name", "soulspirexi-launcher")
        repo_cfg["branch"] = repo_branch
        repo_cfg["rawBaseUrl"] = f"https://raw.githubusercontent.com/{owner}/{name}/{repo_branch}"

    # Scan channels/testing/payload overrides and replace matching Stable entries (or append new ones)
    override_roots = [
        ("dat", payload_root / "dat-overlay" / "ROM", payload_root / "dat-overlay"),
        ("plugin", payload_root / "plugins" / "ashita4", payload_root / "plugins" / "ashita4"),
        ("addon", payload_root / "addons" / "ashita4", payload_root / "addons" / "ashita4"),
    ]
    if (repo_root / "addons" / "vanacore").is_dir():
        override_roots.append(("addon", payload_root / "addons" / "vanacore", payload_root / "addons"))

    overrides: dict[tuple[str, str], dict[str, object]] = {}
    for category, scan_root, target_base in override_roots:
        if not scan_root.exists():
            continue
        for file_path in sorted(
            (p for p in scan_root.rglob("*") if p.is_file()),
            key=lambda p: p.relative_to(repo_root).as_posix().lower(),
        ):
            rel_source = file_path.relative_to(repo_root).as_posix()
            rel_target = file_path.relative_to(target_base).as_posix()
            digest, size = sha256_file(file_path)
            overrides[(category, rel_target.lower())] = {
                "category": category,
                "sourcePath": rel_source,
                "targetPath": rel_target,
                "sha256": digest,
                "size": size,
            }

    merged_files: list[dict[str, object]] = []
    consumed: set[tuple[str, str]] = set()
    for entry in testing_manifest.get("files", []):
        key = (str(entry.get("category", "")), str(entry.get("targetPath", "")).lower())
        if key in overrides:
            merged_files.append(overrides[key])
            consumed.add(key)
        else:
            merged_files.append(entry)

    for key, entry in sorted(overrides.items()):
        if key not in consumed:
            merged_files.append(entry)

    testing_manifest["files"] = merged_files

    # Refresh the inherited cache summary from the effective Testing manifest.
    for entry in merged_files:
        if entry.get("targetPath") == "soulspire_core/cache/manifest.json":
            cache = json.loads((repo_root / str(entry["sourcePath"])).read_bytes())
            testing_manifest["clientDataCache"] = {
                key: cache[key] for key in ("schemaVersion", "protocolVersion", "contentVersion",
                                            "contentHash", "registryHash")
            }
            testing_manifest["clientDataCache"].update(
                manifestTargetPath=entry["targetPath"], manifestSha256=entry["sha256"],
                packageCount=len(cache["packages"]),
            )
            break

    # Always synchronize registry.nativeDllSha256 with the final effective soulspire_native.dll entry
    # (including pre-staged Testing overrides under channels/testing/payload/plugins/ashita4/).
    if isinstance(testing_manifest.get("registry"), dict):
        for entry in merged_files:
            if entry.get("category") == "plugin" and str(entry.get("targetPath", "")).lower().endswith("soulspire_native.dll"):
                testing_manifest["registry"]["nativeDllSha256"] = str(entry.get("sha256") or "")
                break

    # Compatibility belongs to the Testing package, never inherit Stable's profiles.
    out_path = testing_dir / "manifest.json"
    previous = json.loads(out_path.read_text(encoding="utf-8")) if out_path.is_file() else {}
    if isinstance(previous.get("optionalOverlays"), list):
        testing_manifest["optionalOverlays"] = previous["optionalOverlays"]
    if modern_client_json is not None and modern_client_json.is_file():
        testing_manifest["modernClient"] = json.loads(modern_client_json.read_text(encoding="utf-8"))
    elif isinstance(previous.get("modernClient"), dict):
        testing_manifest["modernClient"] = previous["modernClient"]
    testing_manifest.pop("retailCompatibility", None)
    if "retailCompatibility" in previous:
        rows = previous["retailCompatibility"]
        package = testing_manifest["modernClient"]["native"]["packageSha256"]
        registry = testing_manifest["registry"]["hash"]
        if (len(rows) != 3 or {r["region"] for r in rows} != {"US", "EU", "JP"}
                or any(r["packageSha256"].lower() != package.lower()
                       or r["identityHash"] != registry or r["registryHash"] != registry for r in rows)):
            raise ValueError("Refresh Testing retail compatibility before changing package or registry")
        testing_manifest["retailCompatibility"] = rows

    out_path.write_text(json.dumps(testing_manifest, indent=2) + "\n", encoding="utf-8", newline="\n")
    return out_path


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--native-dll", "--crystaljobs-dll", dest="crystaljobs_dll", type=Path, default=None, help="Verified 27-hook soulspire_native.dll (or legacy crystaljobs.dll) to stage into Testing payload")
    parser.add_argument("--build-info", type=Path, default=None, help="Optional soulspire_native-build-info.txt for build provenance validation")
    parser.add_argument("--manifest-version", default="2.2.0-testing.1")
    parser.add_argument("--server-version", default="main (Soulspire Native 27-hook)")
    parser.add_argument("--server-branch", default="main")
    parser.add_argument("--server-commit", default="HEAD")
    parser.add_argument("--server-image", default="soulspirexi/server:main")
    parser.add_argument("--native-hooks", "--crystaljobs-hooks", dest="crystaljobs_hooks", type=int, default=27)
    parser.add_argument(
        "--notes",
        default="Testing channel build pairing verified 27-hook Soulspire Native (soulspire_native.dll) with server.",
    )
    parser.add_argument("--repo-branch", default=None, help="Optional branch override for testing manifest rawBaseUrl")
    parser.add_argument(
        "--candidate",
        choices=("default-27hook", "registry-24hook", "search-legacy-text", "search-aligned-text", "core-ui-24hook"),
        default="default-27hook",
        help="Explicit Testing candidate track (preserves 27-hook channel and isolates each 24-hook Search/Registry candidate).",
    )
    parser.add_argument("--provenance-json", type=Path, default=None, help="Optional crystaljobs-provenance.json to bundle with candidate.")
    parser.add_argument("--modern-client-json", type=Path, default=None, help="Optional modernClient experimental descriptor JSON for Testing manifest.")
    args = parser.parse_args(argv)

    out_path = build_testing_manifest(
        args.repo,
        crystaljobs_dll=args.crystaljobs_dll,
        build_info=args.build_info,
        manifest_version=args.manifest_version,
        server_version=args.server_version,
        server_branch=args.server_branch,
        server_commit=args.server_commit,
        server_image=args.server_image,
        crystaljobs_hooks=args.crystaljobs_hooks,
        testing_notes=args.notes,
        repo_branch=args.repo_branch,
        candidate=args.candidate,
        provenance_json=args.provenance_json,
        modern_client_json=args.modern_client_json,
    )
    print(f"Wrote verified Testing channel manifest: {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

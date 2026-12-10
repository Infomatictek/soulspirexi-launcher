#!/usr/bin/env python3
"""Authoritative source-to-channel payload policy verification and deterministic assembly.

Reconciles the frozen Stable base roots (`addons/`, `dat-overlay/`, `plugins/ashita4/`)
with the Testing channel overlay (`channels/testing/payload/`) without mutating signed
published manifests.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

VALID_KINDS = {"testing_only", "stable_freeze_shadow"}
REQUIRED_BASE_ROOTS = ["addons", "dat-overlay", "plugins/ashita4"]


def _sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _sha256_file(path: Path) -> tuple[str, int]:
    data = path.read_bytes()
    return _sha256_bytes(data), len(data)


def expected_base_client_files(repo_root: Path) -> set[str]:
    """Return repo-relative POSIX paths for all base client payload files."""
    roots = [
        repo_root / "dat-overlay" / "ROM",
        repo_root / "plugins" / "ashita4",
        repo_root / "addons" / "ashita4",
        repo_root / "addons" / "vanacore",
    ]
    paths: set[str] = set()
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if p.is_file():
                paths.add(p.relative_to(repo_root).as_posix())
    return paths


def _load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def verify_channel_policy(
    repo_root: Path,
    *,
    check_git_diff: str | None = None,
) -> list[str]:
    """Validate channels/payload-policy.json against disk and channel manifests."""
    repo_root = repo_root.resolve()
    errors: list[str] = []

    policy_path = repo_root / "channels" / "payload-policy.json"
    if not policy_path.is_file():
        return [f"Missing payload policy file: {policy_path.relative_to(repo_root).as_posix()}"]

    try:
        policy = _load_json(policy_path)
    except Exception as exc:
        return [f"Invalid JSON in {policy_path.relative_to(repo_root).as_posix()}: {exc}"]

    if policy.get("schemaVersion") != 1:
        errors.append(f"Unsupported payload-policy schemaVersion: {policy.get('schemaVersion')!r}")
    if policy.get("baseRoots") != REQUIRED_BASE_ROOTS:
        errors.append(f"payload-policy baseRoots must equal {REQUIRED_BASE_ROOTS}, got {policy.get('baseRoots')!r}")
    overlay_rel = str(policy.get("testingOverlayRoot") or "").strip().rstrip("/")
    if overlay_rel != "channels/testing/payload":
        errors.append(f"payload-policy testingOverlayRoot must be 'channels/testing/payload', got {overlay_rel!r}")
        overlay_rel = "channels/testing/payload"

    overrides = policy.get("testingOverrides")
    if not isinstance(overrides, dict):
        errors.append("payload-policy testingOverrides must be an object mapping logical paths to rules")
        return errors

    overlay_root = repo_root / overlay_rel
    disk_overlay: dict[str, Path] = {}
    if overlay_root.is_dir():
        for p in sorted(overlay_root.rglob("*"), key=lambda item: item.as_posix()):
            if p.is_file():
                logical = p.relative_to(overlay_root).as_posix()
                disk_overlay[logical] = p

    # 1. Policy <-> Disk parity
    for logical in sorted(disk_overlay):
        if logical not in overrides:
            errors.append(f"Undeclared file in {overlay_rel}/: {logical} (register in channels/payload-policy.json)")

    for logical, spec in sorted(overrides.items()):
        if not isinstance(spec, dict):
            errors.append(f"Override spec for {logical} must be an object")
            continue
        kind = spec.get("kind")
        if kind not in VALID_KINDS:
            errors.append(f"Invalid override kind for {logical}: {kind!r} (expected {sorted(VALID_KINDS)})")
        if not isinstance(spec.get("category"), str) or not spec["category"].strip():
            errors.append(f"Missing category for override {logical}")
        if not isinstance(spec.get("promoteToBaseOnStableRelease"), bool):
            errors.append(f"Missing boolean promoteToBaseOnStableRelease for override {logical}")
        if not isinstance(spec.get("reason"), str) or not spec["reason"].strip():
            errors.append(f"Missing reason for override {logical}")

        overlay_file = overlay_root / logical
        base_file = repo_root / logical
        if not overlay_file.is_file():
            errors.append(f"Declared Testing override missing on disk: {overlay_rel}/{logical}")
            continue

        if kind == "testing_only":
            if base_file.exists():
                errors.append(
                    f"Override {logical} marked testing_only but also exists in base tree: {logical}"
                )
        elif kind == "stable_freeze_shadow":
            if not base_file.is_file():
                errors.append(
                    f"Override {logical} marked stable_freeze_shadow but base file is missing: {logical}"
                )
            elif overlay_file.read_bytes() == base_file.read_bytes():
                errors.append(
                    f"Redundant byte-identical shadow in {overlay_rel}/{logical}; remove shadow or keep Testing delta distinct"
                )

    # 2. Manifest parity (Testing & Stable)
    testing_manifest_path = repo_root / "channels" / "testing" / "manifest.json"
    stable_manifest_path = repo_root / "manifest.json"
    sidecar_path = repo_root / "channels" / "testing" / "modern-client.json"
    testing_reg_path = repo_root / "channels" / "testing" / "registry_sync.json"

    if not testing_manifest_path.is_file():
        errors.append("Missing channels/testing/manifest.json")
        return errors
    testing_manifest = _load_json(testing_manifest_path)

    if sidecar_path.is_file():
        if _load_json(sidecar_path) != testing_manifest.get("modernClient"):
            errors.append("channels/testing/modern-client.json does not match channels/testing/manifest.json['modernClient']")
    else:
        errors.append("Missing channels/testing/modern-client.json")

    if testing_reg_path.is_file():
        reg_hash = (_load_json(testing_reg_path) or {}).get("registryHash")
        m_hash = (testing_manifest.get("registry") or {}).get("hash")
        if reg_hash != m_hash:
            errors.append(f"channels/testing/registry_sync.json ({reg_hash!r}) != testing manifest ({m_hash!r})")
    else:
        errors.append("Missing channels/testing/registry_sync.json")

    testing_sources: dict[str, dict[str, Any]] = {
        str(e.get("sourcePath")): e
        for e in testing_manifest.get("files", [])
        if isinstance(e, dict) and e.get("sourcePath")
    }

    # Every file in channels/testing/payload/ must be referenced with exact sha256 & size in Testing manifest
    for logical, overlay_file in sorted(disk_overlay.items()):
        rel_src = f"{overlay_rel}/{logical}"
        entry = testing_sources.get(rel_src)
        if entry is None:
            errors.append(f"Orphaned Testing payload file not referenced in channels/testing/manifest.json: {rel_src}")
            continue
        actual_sha, actual_size = _sha256_file(overlay_file)
        if entry.get("sha256") != actual_sha or entry.get("size") != actual_size:
            errors.append(
                f"Testing manifest digest mismatch for {rel_src}: "
                f"manifest=({str(entry.get('sha256'))[:12]}, {entry.get('size')}) vs disk=({actual_sha[:12]}, {actual_size})"
            )

    # Every base client file must appear in Testing manifest (either directly or via declared shadow)
    for base_rel in sorted(expected_base_client_files(repo_root)):
        shadow_src = f"{overlay_rel}/{base_rel}"
        if base_rel in overrides:
            if shadow_src not in testing_sources:
                errors.append(f"Declared shadow {shadow_src} missing from channels/testing/manifest.json")
            if base_rel in testing_sources:
                errors.append(f"Testing manifest references both base {base_rel} and shadow {shadow_src}")
        elif base_rel not in testing_sources:
            errors.append(f"Base file silently excluded from channels/testing/manifest.json: {base_rel}")

    if stable_manifest_path.is_file():
        stable_manifest = _load_json(stable_manifest_path)
        for e in stable_manifest.get("files", []):
            src = str((e or {}).get("sourcePath") or "")
            if src.startswith("channels/"):
                errors.append(f"Stable manifest must never reference channel payload paths: {src}")

    # 3. Git diff silent-shadowing guard
    if check_git_diff:
        diff_range = f"{check_git_diff}...HEAD"
        proc = subprocess.run(
            ["git", "-C", str(repo_root), "diff", "--name-only", diff_range],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            proc = subprocess.run(
                ["git", "-C", str(repo_root), "diff", "--name-only", check_git_diff],
                capture_output=True,
                text=True,
                check=False,
            )
        if proc.returncode != 0:
            errors.append(f"git diff failed for {check_git_diff!r}: {proc.stderr.strip()}")
        else:
            changed = {line.strip() for line in proc.stdout.splitlines() if line.strip()}
            for logical, spec in sorted(overrides.items()):
                if spec.get("kind") != "stable_freeze_shadow":
                    continue
                shadow_rel = f"{overlay_rel}/{logical}"
                if logical in changed and shadow_rel not in changed:
                    errors.append(
                        f"Base file {logical} changed without updating Testing shadow {shadow_rel}; "
                        "changes would be silently masked in Testing!"
                    )

    return errors


def assemble_channel(repo_root: Path, channel: str, output_dir: Path) -> dict[str, Any]:
    """Deterministically materialize a verified channel tree from base + overlay."""
    repo_root = repo_root.resolve()
    output_dir = output_dir.resolve()
    if channel not in {"stable", "testing"}:
        raise ValueError(f"Unsupported channel {channel!r}; expected 'stable' or 'testing'")

    manifest_path = repo_root / ("manifest.json" if channel == "stable" else "channels/testing/manifest.json")
    manifest = _load_json(manifest_path)
    overlay_prefix = "channels/testing/payload/"

    if output_dir.exists():
        shutil.rmtree(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)

    assembled_records: list[dict[str, Any]] = []
    for entry in sorted(manifest.get("files", []), key=lambda item: str(item.get("sourcePath") or "")):
        src_rel = str(entry["sourcePath"])
        src_path = repo_root / src_rel
        if not src_path.is_file():
            raise FileNotFoundError(f"Missing manifest source file: {src_rel}")
        actual_sha, actual_size = _sha256_file(src_path)
        if actual_sha != entry["sha256"] or actual_size != entry["size"]:
            raise ValueError(f"Digest mismatch for {src_rel}")

        logical_rel = src_rel[len(overlay_prefix):] if (channel == "testing" and src_rel.startswith(overlay_prefix)) else src_rel
        dst_path = output_dir / logical_rel
        dst_path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src_path, dst_path)
        assembled_records.append(
            {
                "logicalPath": logical_rel,
                "sourcePath": src_rel,
                "targetPath": entry["targetPath"],
                "category": entry["category"],
                "sha256": actual_sha,
                "size": actual_size,
            }
        )

    tree_digest_input = "\n".join(
        f"{r['logicalPath']}|{r['sha256']}|{r['size']}"
        for r in sorted(assembled_records, key=lambda r: r["logicalPath"])
    ).encode("utf-8")

    return {
        "channel": channel,
        "manifestVersion": manifest.get("manifestVersion"),
        "fileCount": len(assembled_records),
        "overriddenCount": sum(1 for r in assembled_records if r["sourcePath"].startswith(overlay_prefix)),
        "treeSha256": _sha256_bytes(tree_digest_input),
        "outputDir": str(output_dir),
    }


def diff_report(repo_root: Path) -> dict[str, Any]:
    """Summarize Stable vs Testing file divergences declared in payload-policy.json."""
    policy = _load_json(repo_root / "channels" / "payload-policy.json")
    overrides = policy.get("testingOverrides") or {}
    by_category: dict[str, dict[str, int]] = {}
    for _logical, spec in overrides.items():
        cat = str(spec.get("category") or "uncategorized")
        kind = str(spec.get("kind") or "unknown")
        bucket = by_category.setdefault(cat, {"testing_only": 0, "stable_freeze_shadow": 0, "total": 0})
        if kind in bucket:
            bucket[kind] += 1
        bucket["total"] += 1
    return {
        "schemaVersion": policy.get("schemaVersion"),
        "totalOverrides": len(overrides),
        "testingOnly": sum(1 for v in overrides.values() if v.get("kind") == "testing_only"),
        "stableFreezeShadows": sum(1 for v in overrides.values() if v.get("kind") == "stable_freeze_shadow"),
        "byCategory": dict(sorted(by_category.items())),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_verify = sub.add_parser("verify", help="Verify payload policy and channel manifest completeness")
    p_verify.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    p_verify.add_argument("--check-git-diff", default=None, help="Base git ref to check for shadowed base-file edits")
    p_verify.add_argument("--json", action="store_true")

    p_asm = sub.add_parser("assemble", help="Assemble a verified deterministic channel tree")
    p_asm.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    p_asm.add_argument("--channel", choices=("stable", "testing"), required=True)
    p_asm.add_argument("--output", type=Path, required=True)
    p_asm.add_argument("--json", action="store_true")

    p_diff = sub.add_parser("diff-report", help="Report Stable vs Testing payload divergences")
    p_diff.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])

    args = parser.parse_args(argv)
    if args.cmd == "verify":
        errors = verify_channel_policy(args.repo, check_git_diff=args.check_git_diff)
        report = {"ok": not errors, "errorCount": len(errors), "errors": errors}
        if args.json:
            print(json.dumps(report, indent=2))
        elif errors:
            print(f"Channel payload policy FAILED ({len(errors)} error(s)):", file=sys.stderr)
            for err in errors:
                print(f"  - {err}", file=sys.stderr)
        else:
            summary = diff_report(args.repo.resolve())
            print(
                f"Channel payload policy PASSED ({summary['totalOverrides']} Testing overrides: "
                f"{summary['stableFreezeShadows']} shadows, {summary['testingOnly']} testing-only)."
            )
        return 1 if errors else 0

    if args.cmd == "assemble":
        res = assemble_channel(args.repo, args.channel, args.output)
        if args.json:
            print(json.dumps(res, indent=2))
        else:
            print(
                f"Assembled {res['channel']} ({res['manifestVersion']}): {res['fileCount']} files "
                f"({res['overriddenCount']} overrides), tree_sha256={res['treeSha256']}"
            )
        return 0

    if args.cmd == "diff-report":
        print(json.dumps(diff_report(args.repo.resolve()), indent=2))
        return 0

    return 2


if __name__ == "__main__":
    raise SystemExit(main())

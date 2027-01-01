#!/usr/bin/env python3
"""Tests for channel payload policy verification and deterministic assembly."""
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


def _load_packaging():
    path = REPO_ROOT / "scripts" / "channel_payload_packaging.py"
    spec = importlib.util.spec_from_file_location("channel_payload_packaging", str(path))
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


pkg = _load_packaging()


def _copy_minimal_repo(dst: Path) -> None:
    """Create a lightweight repo copy retaining real files/hashes for policy mutation tests."""
    for rel in (
        "manifest.json",
        "registry_sync.json",
        "channels/payload-policy.json",
        "channels/testing/manifest.json",
        "channels/testing/modern-client.json",
        "channels/testing/registry_sync.json",
    ):
        src = REPO_ROOT / rel
        target = dst / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, target)

    for folder in ("addons", "dat-overlay", "plugins/ashita4", "channels/testing/payload"):
        shutil.copytree(REPO_ROOT / folder, dst / folder)


class ChannelPayloadReconciliationTests(unittest.TestCase):
    def test_repo_policy_and_diff_report_pass(self) -> None:
        errors = pkg.verify_channel_policy(REPO_ROOT)
        self.assertEqual(errors, [])
        report = pkg.diff_report(REPO_ROOT)
        self.assertEqual(report["totalOverrides"], 281)
        self.assertEqual(report["stableFreezeShadows"], 65)
        self.assertEqual(report["byCategory"]["ws_talent_retirement"]["stable_freeze_shadow"], 6)
        self.assertEqual(report["byCategory"]["soul_hud_decks"]["stable_freeze_shadow"], 4)
        self.assertEqual(report["testingOnly"], 216)
        self.assertEqual(report["byCategory"]["peer_action_names"]["testing_only"], 1)
        self.assertEqual(report["byCategory"]["camp_picker"]["testing_only"], 12)
        self.assertEqual(report["byCategory"]["intercessor_sin_statuses"]["testing_only"], 21)
        self.assertEqual(report["byCategory"]["intercessor_covenant_statuses"]["testing_only"], 12)
        self.assertEqual(report["byCategory"]["thornveil_status_overlay"]["testing_only"], 39)
        self.assertEqual(report["byCategory"]["thornveil_spell_text"]["stable_freeze_shadow"], 2)
        self.assertEqual(report["byCategory"]["soul_guides"]["testing_only"], 3)
        self.assertEqual(report["byCategory"]["spellfletcher_combat"]["testing_only"], 2)

    def test_rejects_undeclared_overlay_file(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sxi_payload_undecl_") as tmp:
            root = Path(tmp)
            _copy_minimal_repo(root)
            rogue = root / "channels/testing/payload/addons/vanacore/soulspire_core/rogue.lua"
            rogue.write_text("-- rogue\n", encoding="utf-8")
            errors = pkg.verify_channel_policy(root)
            self.assertTrue(any("Undeclared file" in e and "rogue.lua" in e for e in errors), errors)

    def test_rejects_redundant_byte_identical_shadow(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sxi_payload_ident_") as tmp:
            root = Path(tmp)
            _copy_minimal_repo(root)
            rel = "addons/vanacore/soulspire_core/soulspire_core.lua"
            shutil.copyfile(root / rel, root / "channels/testing/payload" / rel)
            errors = pkg.verify_channel_policy(root)
            self.assertTrue(any("Redundant byte-identical shadow" in e for e in errors), errors)

    def test_rejects_orphaned_overlay_not_in_manifest(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sxi_payload_orphan_") as tmp:
            root = Path(tmp)
            _copy_minimal_repo(root)
            m_path = root / "channels/testing/manifest.json"
            m = json.loads(m_path.read_text(encoding="utf-8"))
            target_src = "channels/testing/payload/addons/vanacore/soulspire_core/soulspire_core.lua"
            m["files"] = [e for e in m["files"] if e.get("sourcePath") != target_src]
            m_path.write_text(json.dumps(m, indent=2) + "\n", encoding="utf-8")
            errors = pkg.verify_channel_policy(root)
            self.assertTrue(any("Orphaned Testing payload file" in e for e in errors), errors)

    def test_check_git_diff_catches_shadowed_base_edit_without_testing_update(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sxi_payload_gitdiff_") as tmp:
            root = Path(tmp)
            _copy_minimal_repo(root)
            env = {
                **os.environ,
                "GIT_AUTHOR_NAME": "Test",
                "GIT_AUTHOR_EMAIL": "test@example.com",
                "GIT_COMMITTER_NAME": "Test",
                "GIT_COMMITTER_EMAIL": "test@example.com",
            }
            subprocess.run(["git", "init", "-q"], cwd=root, check=True, env=env)
            subprocess.run(["git", "add", "."], cwd=root, check=True, env=env)
            subprocess.run(["git", "commit", "-q", "-m", "base"], cwd=root, check=True, env=env)
            base_sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()

            shadowed_base = root / "addons/vanacore/soulspire_core/soulhud/soulhud_tips.lua"
            shadowed_base.write_text(shadowed_base.read_text(encoding="utf-8") + "\n-- base edit\n", encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=root, check=True, env=env)
            subprocess.run(["git", "commit", "-q", "-m", "edit base only"], cwd=root, check=True, env=env)

            errors = pkg.verify_channel_policy(root, check_git_diff=base_sha)
            self.assertTrue(any("silently masked in Testing" in e for e in errors), errors)

    def test_deterministic_assembly_and_testing_soulspire_core_lua_suite(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sxi_assemble_") as tmp:
            tmp_path = Path(tmp)
            s1 = pkg.assemble_channel(REPO_ROOT, "stable", tmp_path / "stable_1")
            s2 = pkg.assemble_channel(REPO_ROOT, "stable", tmp_path / "stable_2")
            self.assertEqual(s1["fileCount"], 1441)
            self.assertEqual(s1["overriddenCount"], 0)
            self.assertEqual(s1["treeSha256"], s2["treeSha256"])

            t1 = pkg.assemble_channel(REPO_ROOT, "testing", tmp_path / "testing_1")
            t2 = pkg.assemble_channel(REPO_ROOT, "testing", tmp_path / "testing_2")
            self.assertEqual(t1["fileCount"], 1657)
            self.assertEqual(t1["overriddenCount"], 281)
            self.assertEqual(t1["treeSha256"], t2["treeSha256"])
            self.assertNotEqual(s1["treeSha256"], t1["treeSha256"])

            weapon = Path("dat-overlay/ROM/118/108.DAT")
            self.assertEqual((tmp_path / "stable_1" / weapon).read_bytes(), (REPO_ROOT / weapon).read_bytes())
            self.assertEqual((tmp_path / "testing_1" / weapon).read_bytes(),
                             (REPO_ROOT / "channels/testing/payload" / weapon).read_bytes())

            # The legacy tab and talent fixtures exercise the frozen Stable UI.
            core_dir = tmp_path / "testing_1" / "addons" / "ashita4" / "soulspire_core"
            tests = sorted((core_dir / "tests").glob("*_test.lua"))
            self.assertEqual(len(tests), 11)
            stable_core = tmp_path / "stable_1" / "addons" / "ashita4" / "soulspire_core"
            legacy = {"mouse_lifecycle_test.lua", "soulspire_core_test.lua", "sync_reliability_test.lua"}
            core_cases = [(stable_core if path.name in legacy else core_dir, path.relative_to(core_dir))
                          for path in tests]
            core_cases.append((core_dir, REPO_ROOT / "tests/ashita_without_talents.lua"))
            try:
                from lupa.luajit21 import LuaRuntime  # type: ignore[import-not-found]
            except ImportError:
                LuaRuntime = None

            vana_core = tmp_path / "testing_1" / "addons" / "vanacore" / "soulspire_core"
            testing_root = tmp_path / "testing_1"
            core_cases.append((testing_root, REPO_ROOT / "tests/drachenward.lua"))
            core_cases.append((vana_core, REPO_ROOT / "tests/soulforge_roles.lua"))
            allocation_test = stable_core.parents[1] / "vanacore/soulspire_core/tests/test_soulforge_allocation.lua"
            socket = testing_root / "addons" / "ashita4" / "crystalsocket"
            socket_test = socket / "tests" / "weapon_config_test.lua"
            scaling_test = REPO_ROOT / "tests" / "menu_scaling.lua"
            camps_test = REPO_ROOT / "tests/camps.lua"
            keyboard_test = REPO_ROOT / "tests" / "menu_keyboard.lua"
            row_test = REPO_ROOT / "tests" / "menu_row_limit.lua"
            guide_test = REPO_ROOT / "tests" / "soul_guides.lua"
            if LuaRuntime is not None:
                prev_cwd = os.getcwd()
                try:
                    os.chdir(tmp_path / "stable_1")
                    LuaRuntime().execute(f"dofile({str(allocation_test)!r})")
                    os.chdir(socket)
                    LuaRuntime().execute(f"dofile({str(socket_test)!r})")
                    os.chdir(vana_core)
                    LuaRuntime().execute(f"dofile({str(scaling_test)!r})")
                    LuaRuntime().execute(f"dofile({str(keyboard_test)!r})")
                    LuaRuntime().execute(f"dofile({str(camps_test)!r})")
                    LuaRuntime().execute(f"dofile({str(row_test)!r})")
                    LuaRuntime().execute(f"dofile({str(guide_test)!r})")
                    for cwd, test_path in core_cases:
                        os.chdir(cwd)
                        LuaRuntime().execute(f"dofile({str(test_path)!r})")
                finally:
                    os.chdir(prev_cwd)
            else:
                luajit_bin = shutil.which("luajit")
                if not luajit_bin:
                    self.skipTest("luajit/lupa not installed in this environment")
                cases = [(tmp_path / "stable_1", allocation_test), (socket, socket_test), (vana_core, scaling_test), (vana_core, keyboard_test), (vana_core, camps_test), (vana_core, row_test), (vana_core, guide_test)] + core_cases
                for cwd, test_path in cases:
                    proc = subprocess.run(
                        [luajit_bin, str(test_path)],
                        cwd=cwd,
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertEqual(proc.returncode, 0, f"{test_path.name} failed:\n{proc.stdout}\n{proc.stderr}")


if __name__ == "__main__":
    unittest.main()

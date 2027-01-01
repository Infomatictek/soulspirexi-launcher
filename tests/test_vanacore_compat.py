"""Static & contract verification for CLIENT-MODERN-001 (VanaCore dual-host & launcher integration)."""
from __future__ import annotations

import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


class VanaCoreCompatibilityTests(unittest.TestCase):
    def test_soulspire_native_supports_dual_host_detours_fail_closed(self):
        hm = (REPO_ROOT / "soulspire_native" / "hooks" / "hook_manager.h").read_text(encoding="utf-8")
        cpp = (REPO_ROOT / "soulspire_native" / "soulspire_native.cpp").read_text(encoding="utf-8")
        self.assertIn("detect_vanacore_host_module", hm)
        self.assertIn('L"VanaCore.Core.dll"', hm)
        self.assertIn('L"SoulspireClient.Core.dll"', hm)
        self.assertIn("host_packet_detour_matches", hm)
        self.assertIn("host_detour(entry, expected, length, 7, vanacore_host)", hm)
        self.assertIn("host_packet_detour_matches(", cpp)
        # Singlemenu Button ID 16 collision fail-closed guard
        self.assertIn("VanaCore singlemenu=1", cpp)

    def test_soulspire_core_and_companion_addons_support_vanacore(self):
        inp = (REPO_ROOT / "addons" / "ashita4" / "soulspire_core" / "core" / "input.lua").read_text(encoding="utf-8")
        self.assertIn("normalize_xinput_state", inp)
        self.assertIn("normalize_dinput_state", inp)
        self.assertIn("SXI_XINPUT_STATE*", inp)

        pivot = (REPO_ROOT / "addons" / "ashita4" / "soulspire_flintlock" / "pivot_config.lua").read_text(encoding="utf-8")
        self.assertIn("pivot.order", pivot)
        self.assertIn("detect_section_name", pivot)

        flint = (REPO_ROOT / "addons" / "ashita4" / "soulspire_flintlock" / "soulspire_flintlock.lua").read_text(encoding="utf-8")
        self.assertIn("is_vanacore_host", flint)
        self.assertIn("VanaCore.Core.dll", flint)

        gear = (REPO_ROOT / "addons" / "ashita4" / "soulspire_gear" / "soulspire_gear.lua").read_text(encoding="utf-8")
        self.assertIn("ashita.interface_version >= 4.3", gear)

    def test_launcher_modern_engine_uses_password_stdin_and_stable_safety_gate(self):
        gls = (REPO_ROOT / "SoulspireLauncher" / "Services" / "GameLaunchService.cs").read_text(encoding="utf-8")
        self.assertIn("--password-stdin", gls)
        self.assertIn("RedirectStandardInput", gls)

        mcg = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientConfigGenerator.cs").read_text(encoding="utf-8")
        self.assertIn("singlemenu=0", mcg)
        self.assertIn("ashita.interface=4.30", mcg)
        self.assertIn("0=soulspirexi", mcg)

        mus = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ManifestUpdateService.cs").read_text(encoding="utf-8")
        self.assertIn("modernClient.clientVerified=false", mus)

    def test_modern_compat_host_aware_paths_native_plugin_layout_and_rate_limited_logging(self):
        # 1. VanaCore requires Ashita plugins under plugins/ashita/ and data under plugins/ashita/data/ + plugins/data/
        mis = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientInstallService.cs").read_text(encoding="utf-8")
        self.assertIn('Path.Combine(compatDir, "plugins", "ashita")', mis)
        self.assertIn('Path.Combine(compatDir, "plugins", "ashita", "data")', mis)

        mcg = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientConfigGenerator.cs").read_text(encoding="utf-8")
        self.assertIn("[soulspire]", mcg)
        self.assertIn("enabled={(isBaseline ? 0 : 1)}", mcg)
        self.assertNotIn('sb.AppendLine("/plugin load soulspire_native ashita");', mcg)

        # VanaCore-native vana.soulspire bridge in native_actions.lua & menu_bridge.lua (DEC-028)
        na = (REPO_ROOT / "addons" / "ashita4" / "soulspire_soul_actions" / "native_actions.lua").read_text(encoding="utf-8")
        self.assertIn("vana.soulspire", na)
        self.assertIn("replace_actions", na)
        self.assertIn("replace_visibility", na)
        mb = (REPO_ROOT / "addons" / "ashita4" / "soulspire_core" / "core" / "menu_bridge.lua").read_text(encoding="utf-8")
        self.assertIn("vana.soulspire", mb)

        # 2. Host-aware soul-weapon-config.json resolution for both Classic (../../) and VanaCore (../../../)
        cs_wc = (REPO_ROOT / "addons" / "ashita4" / "crystalsocket" / "weapon_config.lua").read_text(encoding="utf-8")
        self.assertIn("../../../plugins/ashita/data/soul-weapon-config.json", cs_wc)
        self.assertIn("../../../plugins/data/soul-weapon-config.json", cs_wc)

        fl_st = (REPO_ROOT / "addons" / "ashita4" / "soulspire_flintlock" / "flintlock_state.lua").read_text(encoding="utf-8")
        self.assertIn("../../../plugins/ashita/data/soul-weapon-config.json", fl_st)
        self.assertIn("../../../plugins/data/soul-weapon-config.json", fl_st)

        cs_lua = (REPO_ROOT / "addons" / "ashita4" / "crystalsocket" / "crystalsocket.lua").read_text(encoding="utf-8")
        self.assertIn("plugins\\\\ashita\\\\soulspire_native.dll", cs_lua)

        # 3. Capability-aware rate-limited Soul Actions logging (no per-tick spam)
        sa = (REPO_ROOT / "addons" / "ashita4" / "soulspire_soul_actions" / "soulspire_soul_actions.lua").read_text(encoding="utf-8")
        self.assertIn("state.rowLimitCapState", sa)

    def test_phase2b_native_callee_detours_soulforge_hud_and_oxmob_suppression(self):
        # 1. soulspire_native.dll must allow VanaCore's verified callee-only detours (chatfont 0x1CAD80, buttons 0x121110/0x120FF0)
        hm = (REPO_ROOT / "soulspire_native" / "hooks" / "hook_manager.h").read_text(encoding="utf-8")
        self.assertIn("0x1CAD80u", hm)
        self.assertIn("0x121110u", hm)
        self.assertIn("0x120FF0u", hm)
        diag = (REPO_ROOT / "soulspire_native" / "diagnostics" / "diagnostics.h").read_text(encoding="utf-8")
        self.assertIn("soulspire_native.log", diag)

        # 2. Launcher compat overlay syncs soulspire_talents (sibling modules for Core), soulspire_soulhud, and kazenoeye
        mis = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientInstallService.cs").read_text(encoding="utf-8")
        self.assertIn('"soulspire_talents"', mis)
        self.assertIn('"soulspire_soulhud"', mis)
        self.assertIn('"kazenoeye"', mis)

        # 3. Compat boot script restores full polished Soulspire UI/HUD/Soulforge/Soul Actions (zero placeholder regression)
        mcg = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientConfigGenerator.cs").read_text(encoding="utf-8")
        self.assertIn("/addon load kazenoeye ashita", mcg)
        self.assertIn("/addon load soulspire_soulhud ashita", mcg)
        self.assertIn("/addon load soulspire_core ashita", mcg)
        self.assertIn("/addon load soulspire_soul_actions ashita", mcg)
        self.assertNotIn("/addon load soulspire_talents", mcg)
        self.assertLess(mcg.index("/addon load kazenoeye ashita"), mcg.index("/addon load soulspire_core ashita"))

        # 4. Phase C VanaCore-native soulspire_core entrypoint uses real 'present' event (never non-existent 'frame')
        vc_root = REPO_ROOT / "addons" / "vanacore" / "soulspire_core"
        for rel in [
            "soulspire_core.lua",
            "core/identity.lua",
            "core/actions.lua",
            "core/hud.lua",
            "core/soulforge.lua",
            "core/weapon_mastery.lua",
            "core/crystalsocket.lua",
            "core/flintlock.lua",
            "core/mob_status.lua",
            "tests/test_vanacore_entrypoint_lifecycle.lua",
        ]:
            self.assertTrue((vc_root / rel).is_file(), f"Missing Phase C module: {rel}")

        vc_core = (vc_root / "soulspire_core.lua").read_text(encoding="utf-8")
        self.assertIn("vana.events.on('present'", vc_core)
        self.assertNotIn("vana.events.on('frame'", vc_core)
        self.assertIn("vana.gamepad.nav", vc_core)
        self.assertIn("vana.soulspire", vc_core)
        self.assertIn("/soulactions capabilities", vc_core)
        self.assertIn("startup_report", vc_core)

        vc_sf = (vc_root / "core" / "soulforge.lua").read_text(encoding="utf-8")
        self.assertIn("resolve_node_idx", vc_sf)
        self.assertIn("PENDING_TIMEOUT_SEC", vc_sf)
        self.assertIn("vana.packets.inject", vc_sf)

        # 5. Classic fallback soulforge_state.lua also receives the WS talent allocation & pendingOp timeout fix
        sf_state = (REPO_ROOT / "addons" / "ashita4" / "soulspire_talents" / "soulforge_state.lua").read_text(encoding="utf-8")
        self.assertIn("resolveServerNodeIndex", sf_state)
        self.assertIn("pending_op_timeout", sf_state)

        # 6. soulspire_core (Ashita fallback) suppresses raw [OXMOB]| 0x017 transport frames
        core = (REPO_ROOT / "addons" / "ashita4" / "soulspire_core" / "soulspire_core.lua").read_text(encoding="utf-8")
        self.assertIn("'[OXMOB]|'", core)

    def test_full_vanacore_native_soulspire_core_has_zero_ashita_dependencies_and_polished_parity(self):
        vc_root = REPO_ROOT / "addons" / "vanacore" / "soulspire_core"
        # Polished UI, Soul Sanctum, Soulforge Constellation, 66-Soul HUD, and Core artwork must all be present
        required_files = [
            "soulspire_core.lua",
            "core/ui.lua",
            "core/imgui_constants.lua",
            "core/foundations.lua",
            "core/theme.lua",
            "core/focus.lua",
            "core/input.lua",
            "core/registry.lua",
            "core/assets.lua",
            "core/soulhud_bridge.lua",
            "data/soul-identities.json",
            "data/soul-weapon-config.json",
            "data/soul_actions.tsv",
            "data/visibility.tsv",
            "data/presentation.cfg",
            "modules/character.lua",
            "modules/weapon_mastery.lua",
            "modules/soul_talents.lua",
            "modules/abilities.lua",
            "modules/status_and_diag.lua",
            "soulforge/soulforge_state.lua",
            "soulforge/soulforge_ui.lua",
            "soulforge/premium_ui.lua",
            "soulforge/art.lua",
            "soulforge/ws_registry_generated.lua",
            "soulhud/soulhud_layout.lua",
            "soulhud/soulhud_gauge.lua",
            "soulhud/soulhud_roster_generated.lua",
            "soulhud/ox_icons.lua",
            "assets/soulspire_crest.png",
            "assets/soulforge_backdrop.png",
            "assets/character_chamber_bg.png",
        ]
        for rel in required_files:
            self.assertTrue((vc_root / rel).is_file(), f"Missing VanaCore-native parity asset/module: {rel}")

        # Zero Ashita / d3d8 / legacy DLL calls anywhere in addons/vanacore/soulspire_core/ (excluding tests/)
        forbidden_tokens = [
            "AshitaCore:",
            "AshitaCore.",
            "ashita.events.",
            "ashita.memory.",
            "ashita.packets.",
            "ashita.fs.",
            "ashita.time.",
            "require('d3d8')",
            'require("d3d8")',
            "D3DXCreateTexture",
            "GetModuleHandleA('soulspire_native.dll')",
            "GetModuleHandleA('crystaljobs.dll')",
        ]
        for lua_file in vc_root.rglob("*.lua"):
            if "tests" in lua_file.parts:
                continue
            text = lua_file.read_text(encoding="utf-8", errors="replace")
            for tok in forbidden_tokens:
                self.assertNotIn(tok, text, f"Forbidden Ashita/legacy token '{tok}' found in {lua_file.relative_to(REPO_ROOT)}")

        # ModernNative profile must disable Ashita compat & load exactly one unified VanaCore addon
        mcg = (REPO_ROOT / "SoulspireLauncher" / "Services" / "ModernClientConfigGenerator.cs").read_text(encoding="utf-8")
        self.assertIn("ClientEngineMode.ModernNative", mcg)
        self.assertIn("ashita.enabled={(isNative ? 0 : 1)}", mcg)
        self.assertIn("/addon load soulspire_core vanacore", mcg)

        # Zero Ashita-style ImGui global enum lookups (which are nil when ashita.enabled=0)
        import re
        bad_imgui_global = re.compile(r"\bImGui(?:WindowFlags|StyleVar|Col|Cond|ChildFlags)_[A-Za-z0-9_]+")
        for lua_file in vc_root.rglob("*.lua"):
            if "tests" in lua_file.parts:
                continue
            for idx, line in enumerate(lua_file.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                code = line.split("--", 1)[0]
                m = bad_imgui_global.search(code)
                self.assertIsNone(
                    m,
                    f"Ashita ImGui global '{m.group(0) if m else ''}' found in {lua_file.relative_to(REPO_ROOT)}:{idx}; use core/imgui_constants.lua",
                )

        # Native packet sync & HUD wiring in soulspire_core.lua
        vc_core = (vc_root / "soulspire_core.lua").read_text(encoding="utf-8")
        self.assertIn("character_mod:handle_packet_in(", vc_core)
        self.assertIn("character_mod:tick(", vc_core)
        self.assertIn("soulhud:handle_packet_in(", vc_core)
        self.assertNotIn("character_mod:handle_packet(", vc_core)

    def test_testing_modern_client_profiles_are_synced_and_pin_interface_fix(self):
        import json

        modern_cfg = json.loads((REPO_ROOT / "channels" / "testing" / "modern-client.json").read_text(encoding="utf-8"))
        testing_mf = json.loads((REPO_ROOT / "channels" / "testing" / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(
            testing_mf.get("modernClient"),
            modern_cfg,
            "channels/testing/modern-client.json must match channels/testing/manifest.json['modernClient'] exactly",
        )
        self.assertFalse(modern_cfg["clientVerified"])
        self.assertTrue(modern_cfg["experimentalEligible"])

        unfixed_tags = {
            "v0.9.9-soulspire-baseline.4",
            "v0.9.9-soulspire-baseline.5",
            "v0.9.9-soulspire-native.3",
            "v0.9.9-soulspire-native.4",
        }
        for profile_key in ("baseline", "compat", "native"):
            self.assertIn(profile_key, modern_cfg, f"Missing modernClient profile: {profile_key}")
            prof = modern_cfg[profile_key]
            self.assertEqual(prof["profile"], profile_key)
            self.assertFalse(prof["clientVerified"])
            self.assertTrue(prof["experimentalEligible"])
            self.assertNotIn(
                prof["tag"],
                unfixed_tags,
                f"Profile {profile_key} must not pin unfixed pre-Interface-fix VanaCore tag {prof['tag']}",
            )
            self.assertEqual(len(prof["packageSha256"]), 64)
            self.assertIn(prof["tag"], prof["packageUrl"])
            # Private builds use a ten-character revision. Pin each exact URL to its full revision and digest.
            mirror_35 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.9-soulspire-native.35/"
                         "soulspirexi-client-experimental-0.9.9-3692013d9a-win32.zip")
            mirror_36 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.36/"
                         "soulspirexi-client-experimental-0.9.57-ca70ceb613-win32.zip")
            mirror_37 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.37/"
                         "soulspirexi-client-experimental-0.9.57-0c1fefc4dc-win32.zip")
            mirror_38 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.38/"
                         "soulspirexi-client-experimental-0.9.57-849349f072-win32.zip")
            mirror_39 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.39/"
                         "soulspirexi-client-experimental-0.9.57-7288fcf432-win32.zip")
            mirror_40 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.40/"
                         "soulspirexi-client-experimental-0.9.57-8bfdef22aa-win32.zip")
            mirror_41 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.41/"
                         "soulspirexi-client-experimental-0.9.57-499039fdbf-win32.zip")
            mirror_42 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.42/"
                         "soulspirexi-client-experimental-0.9.57-4c4133b21c-win32.zip")
            mirror_43 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.43/"
                         "soulspirexi-client-experimental-0.9.57-df8aa8bdd3-win32.zip")
            mirror_44 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.44/"
                         "soulspirexi-client-experimental-0.9.57-8b7ad2a95d-win32.zip")
            mirror_45 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.45/"
                         "soulspirexi-client-experimental-0.9.57-07a0a55ef1-win32.zip")
            mirror_46 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.46/"
                         "soulspirexi-client-experimental-0.9.57-e1e78e8445-win32.zip")
            mirror_47 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.47/"
                         "soulspirexi-client-experimental-0.9.57-30c33b8a0e-win32.zip")
            mirror_48 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.48/"
                         "soulspirexi-client-experimental-0.9.57-16b36b7487-win32.zip")
            mirror_49 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.49/"
                         "soulspirexi-client-experimental-0.9.57-672eb55add-win32.zip")
            mirror_50 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.50/"
                         "soulspirexi-client-experimental-0.9.57-1b5f4df50c-win32.zip")
            mirror_51 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.51/"
                         "soulspirexi-client-experimental-0.9.57-3308eccc6b-win32.zip")
            mirror_52 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.52/"
                         "soulspirexi-client-experimental-0.9.57-9442ce1de1-win32.zip")
            mirror_53 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.53/"
                         "soulspirexi-client-experimental-0.9.57-4349297b40-win32.zip")
            mirror_54 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.54/"
                         "soulspirexi-client-experimental-0.9.57-98e3de99f7-win32.zip")
            mirror_56 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.56/"
                         "soulspirexi-client-experimental-0.9.57-d9ee182dd9-win32.zip")
            mirror_55 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.55/"
                         "soulspirexi-client-experimental-0.9.57-e9f3a0bb45-win32.zip")
            mirror_57 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.57/"
                         "soulspirexi-client-experimental-0.9.57-14187e766c-win32.zip")
            mirror_58 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.58/"
                         "soulspirexi-client-experimental-0.9.57-50df908de6-win32.zip")
            mirror_59 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.59/"
                         "soulspirexi-client-experimental-0.9.57-a3272f0ed0-win32.zip")
            mirror_60 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.60/"
                         "soulspirexi-client-experimental-0.9.57-769d62e1b1-win32.zip")
            mirror_61 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.61/"
                         "soulspirexi-client-experimental-0.9.57-a4bb71013d-win32.zip")
            mirror_62 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.62/"
                         "soulspirexi-client-experimental-0.9.57-a1406f3b56-win32.zip")
            mirror_63 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.63/"
                         "soulspirexi-client-experimental-0.9.57-cbbe50fb65-win32.zip")
            mirror_64 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.64/"
                         "soulspirexi-client-experimental-0.9.57-62f8d69459-win32.zip")
            mirror_65 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.65/"
                         "soulspirexi-client-experimental-0.9.57-d373fe9431-win32.zip")
            mirror_67 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.67/"
                         "soulspirexi-client-experimental-0.9.57-77c4fb3128-win32.zip")
            mirror_66 = ("https://downloads.soulspirexi.com/client/vanacore/v0.9.57-soulspire-native.66/"
                         "soulspirexi-client-experimental-0.9.57-6a335bf5e8-win32.zip")
            if prof["packageUrl"] == mirror_67:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.67")
                self.assertEqual(prof["commitSha"], "77c4fb3128aeb204028b0a8056c2330ac6bb064c")
                self.assertEqual(prof["packageSha256"], "bfe89dd0d76b71cdc2c1c958cd72a331c77259929b905ad72846a72d687b01e1")
                self.assertEqual(prof["packageSize"], 96654993)
            elif prof["packageUrl"] == mirror_66:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.66")
                self.assertEqual(prof["commitSha"], "6a335bf5e885d21385eceee49e5a8504bd2e3a05")
                self.assertEqual(prof["packageSha256"], "bb6b08c153e80753771aa660f68012b4af1740857e99a1b8b1efa1cfbb10d8a5")
                self.assertEqual(prof["packageSize"], 96652947)
            elif prof["packageUrl"] == mirror_65:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.65")
                self.assertEqual(prof["commitSha"], "d373fe9431db3014936902dc681bf661e95932f0")
                self.assertEqual(prof["packageSha256"], "73b4ebaccd6292b4ba4a816bda5b901b7328f7c5fa2b7dd7b72d17babfbcdf40")
                self.assertEqual(prof["packageSize"], 96652866)
            elif prof["packageUrl"] == mirror_64:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.64")
                self.assertEqual(prof["commitSha"], "62f8d694598b56b698f747db1535430033deeb44")
                self.assertEqual(prof["packageSha256"], "f7f6c3273a623caeaee5515ff08a5008b191e79633c3e5bc75bc4e579a73ca39")
                self.assertEqual(prof["packageSize"], 96652937)
            elif prof["packageUrl"] == mirror_63:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.63")
                self.assertEqual(prof["commitSha"], "cbbe50fb655c59c49c735608ad80fa70c391a0a8")
                self.assertEqual(prof["packageSha256"], "63842d9aa629170270155059613480086a76dcecfe72abec3e539b062366e7cd")
                self.assertEqual(prof["packageSize"], 96637934)
            elif prof["packageUrl"] == mirror_62:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.62")
                self.assertEqual(prof["commitSha"], "a1406f3b56a6e57339d019aafd19c35c567676b7")
                self.assertEqual(prof["packageSha256"], "6e8f5ef8019249cdfe675c4719d056143645f3079badaba897d3589a11997c94")
                self.assertEqual(prof["packageSize"], 96635090)
            elif prof["packageUrl"] == mirror_61:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.61")
                self.assertEqual(prof["commitSha"], "a4bb71013d1ee3da085110a1e31df57ccc2bca5d")
                self.assertEqual(prof["packageSha256"], "c57e14a3a132a0995876675af6af1572066341f7b0757d222913b41c251f6f81")
                self.assertEqual(prof["packageSize"], 96591530)
            elif prof["packageUrl"] == mirror_60:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.60")
                self.assertEqual(prof["commitSha"], "769d62e1b1b13f7faf651363fea03ef4fcb2446e")
                self.assertEqual(prof["packageSha256"], "36b3abf5103494c50a92f573036313afd742ad82fbe4c8d5c6144503ebf81a89")
                self.assertEqual(prof["packageSize"], 96590745)
            elif prof["packageUrl"] == mirror_59:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.59")
                self.assertEqual(prof["commitSha"], "a3272f0ed0ec6fa927bf0835ac541ccfa62adc1b")
                self.assertEqual(prof["packageSha256"], "88129177658409edce6c7e49fbc9e66be2ec4aa596649ad6654d0a9d2cddb851")
                self.assertEqual(prof["packageSize"], 96577816)
            elif prof["packageUrl"] == mirror_58:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.58")
                self.assertEqual(prof["commitSha"], "50df908de63f38031a300f6b2711a71fa97fa4d4")
                self.assertEqual(prof["packageSha256"], "66da57ef4e953b8da1d94d712ff8f3d2222691e673ec0910003afa98ce63fe02")
                self.assertEqual(prof["packageSize"], 96576728)
            elif prof["packageUrl"] == mirror_57:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.57")
                self.assertEqual(prof["commitSha"], "14187e766c8777d7968bcf020986e900cb977a7b")
                self.assertEqual(prof["packageSha256"], "3efc5d8603ea5e262cb5c90cbef01f1c7288d8c686d5581e5dca1e06130b3d5e")
                self.assertEqual(prof["packageSize"], 96577345)
            elif prof["packageUrl"] == mirror_56:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.56")
                self.assertEqual(prof["commitSha"], "d9ee182dd9b6aeadc7b64bd039feb3d13621d0c0")
                self.assertEqual(prof["packageSha256"], "a5c9f89e69d20bd1566d805c5fb66501272bc1854408302fc48486f2078478ba")
                self.assertEqual(prof["packageSize"], 96579807)
            elif prof["packageUrl"] == mirror_55:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.55")
                self.assertEqual(prof["commitSha"], "e9f3a0bb45f426c37b21a2bac0375ad99e84dcbf")
                self.assertEqual(prof["packageSha256"], "7520f8234b04624860de4b155be32a489b5323308cd1eb22634308ffd7d7a243")
                self.assertEqual(prof["packageSize"], 96579135)
            elif prof["packageUrl"] == mirror_54:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.54")
                self.assertEqual(prof["commitSha"], "98e3de99f777f929b2a678d2b2d7e9ec3619c4e6")
                self.assertEqual(prof["packageSha256"], "dfc4f76606f9cc6af4b295b0a78b0a72ce187b91a692ba4fa8a5b9818e1e9505")
                self.assertEqual(prof["packageSize"], 96578499)
            elif prof["packageUrl"] == mirror_53:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.53")
                self.assertEqual(prof["commitSha"], "4349297b40390a938079bd6cb873896f05c805f2")
                self.assertEqual(prof["packageSha256"], "7dbeaf598df8811c2ba8a93ef6fd5ccdd49dfee5981cfed84f7221e5719bbe4e")
                self.assertEqual(prof["packageSize"], 96578319)
            elif prof["packageUrl"] == mirror_52:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.52")
                self.assertEqual(prof["commitSha"], "9442ce1de11e3f4dc50b2ac60e51cab21123f26b")
                self.assertEqual(prof["packageSha256"], "f36021eaa368e5d7b4b7a1ba44ce3c0bf776d4ad3b8eddedaf2af4005a929b1f")
                self.assertEqual(prof["packageSize"], 96577186)
            elif prof["packageUrl"] == mirror_51:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.51")
                self.assertEqual(prof["commitSha"], "3308eccc6b119a9437ea682e73c617b96cf784a4")
                self.assertEqual(prof["packageSha256"], "ea7a2e09894a99a39661c5f95527940e09e04333991a4b5591834010042d2854")
                self.assertEqual(prof["packageSize"], 96576486)
            elif prof["packageUrl"] == mirror_50:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.50")
                self.assertEqual(prof["commitSha"], "1b5f4df50cf71f137fd7b8e0693973af56c57265")
                self.assertEqual(prof["packageSha256"], "ad5ad2372bfb1491716d6e207b5ae1ecf0b798cf6b9051a76e5e077f90e1450b")
                self.assertEqual(prof["packageSize"], 96576360)
            elif prof["packageUrl"] == mirror_49:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.49")
                self.assertEqual(prof["commitSha"], "672eb55add2ba08bd3776d868a5ba0b83b1d8e2a")
                self.assertEqual(prof["packageSha256"], "5bd693ef7321a8d5afd5a82183d0f76e2c3d4859ee23546f2fceb4b8bcc18b5b")
                self.assertEqual(prof["packageSize"], 96573836)
            elif prof["packageUrl"] == mirror_48:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.48")
                self.assertEqual(prof["commitSha"], "16b36b748725eef60f9bb31860f8a30e91c726b1")
                self.assertEqual(prof["packageSha256"], "b6334a08f813dd4d7f2120e0d5dd6a8327d0d58dded414604b51cc375fb7e6b1")
                self.assertEqual(prof["packageSize"], 96566008)
            elif prof["packageUrl"] == mirror_47:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.47")
                self.assertEqual(prof["commitSha"], "30c33b8a0e0c76bbb28fdc06b88e95cc758fad4d")
                self.assertEqual(prof["packageSha256"], "b92968bfae5deae355f8dec6dcb44552e03ba410f5edc3de8bfeba5489b5be4a")
                self.assertEqual(prof["packageSize"], 96565719)
            elif prof["packageUrl"] == mirror_46:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.46")
                self.assertEqual(prof["commitSha"], "e1e78e844544e60e228b2788e52056d0511ba7f6")
                self.assertEqual(prof["packageSha256"], "d20386419ea7a6865f05087001e00a99bd81b1be86606184141f4336f114486e")
                self.assertEqual(prof["packageSize"], 96562513)
            elif prof["packageUrl"] == mirror_45:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.45")
                self.assertEqual(prof["commitSha"], "07a0a55ef1b9ea3199432560eb6fc717817f77a3")
                self.assertEqual(prof["packageSha256"], "7afb0e299bcdc707256520c718b0a97b6b087a6a80063afea5c3f3698dc543e3")
                self.assertEqual(prof["packageSize"], 96568195)
            elif prof["packageUrl"] == mirror_44:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.44")
                self.assertEqual(prof["commitSha"], "8b7ad2a95d99ca5f9f648ac83382620a9b0fac5d")
                self.assertEqual(prof["packageSha256"], "e500d0d6b6d81521d30ba01c41dc9df7cf1177612e5204868abe60d5836a9f17")
                self.assertEqual(prof["packageSize"], 96561740)
            elif prof["packageUrl"] == mirror_43:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.43")
                self.assertEqual(prof["commitSha"], "df8aa8bdd3e2f40584959c5f81e21fa86ca09285")
                self.assertEqual(prof["packageSha256"], "04969b1adca7e9e086ed2ba3cc6862214524340f43c96f9b99c08247dda4b021")
                self.assertEqual(prof["packageSize"], 96561811)
            elif prof["packageUrl"] == mirror_42:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.42")
                self.assertEqual(prof["commitSha"], "4c4133b21c26bec5cf7eb30ed78459c7fc27400d")
                self.assertEqual(prof["packageSha256"], "b3fcbbad097f2290204daab92eae12964524eea6e0b6f2825e06de4ee7557567")
                self.assertEqual(prof["packageSize"], 96560301)
            elif prof["packageUrl"] == mirror_41:
                self.assertEqual(prof["tag"], "v0.9.57-soulspire-native.41")
                self.assertEqual(prof["commitSha"], "499039fdbf742094d55334fa9ca2b96d249d2dcf")
                self.assertEqual(prof["packageSha256"], "8f6bf36655b66c1e63d776817a895f6680c84a7c5a90b1e542552b4a75b14a8a")
                self.assertEqual(prof["packageSize"], 96558735)
            elif prof["packageUrl"] == mirror_40:
                self.assertEqual(prof["commitSha"], "8bfdef22aad655e9d09fb17e868c2f3266391a4a")
                self.assertEqual(prof["packageSha256"], "6325ec7263ee74cff1d658a06b9f7798f24718ce6fdc129971f0b8bba31d564e")
                self.assertEqual(prof["packageSize"], 96555151)
            elif prof["packageUrl"] == mirror_39:
                self.assertEqual(prof["commitSha"], "7288fcf4322029b15a36b4a36cc2285c9adc78c1")
                self.assertEqual(prof["packageSha256"], "92296e9f4b2dba36e57d1afbc8e98e66a18f1965db8b92ac0f339fe3ffcc1e20")
                self.assertEqual(prof["packageSize"], 96550602)
            elif prof["packageUrl"] == mirror_38:
                self.assertEqual(prof["commitSha"], "849349f07260bc6cc1385234cb77ee4e2ffd3455")
                self.assertEqual(prof["packageSha256"], "c9df5e364b99f02e1b7083931bdc69ddbc7db5cb9efe85a9658975b9c1fbd2c4")
                self.assertEqual(prof["packageSize"], 96548082)
            elif prof["packageUrl"] == mirror_37:
                self.assertEqual(prof["commitSha"], "0c1fefc4dc8c20486d5c408d72a7bc506256ca7e")
                self.assertEqual(prof["packageSha256"], "5433dba9915a7161a7dcabfe46a77dc0ff989a139c813ed16330d299fb82ef6c")
            elif prof["packageUrl"] == mirror_36:
                self.assertEqual(prof["commitSha"], "ca70ceb613faa3dfe6045955659ad770c754e1fd")
                self.assertEqual(prof["packageSha256"], "e66a48d79afe6fadf8ace9ba5a9ec47be74cd1cf94976159309bc4394dd7dae3")
            elif prof["packageUrl"] == mirror_35:
                self.assertEqual(prof["commitSha"], "3692013d9adb878ac57af30b89297b52e65cb318")
                self.assertEqual(prof["packageSha256"], "05028ea5499623a56eb1d0d8ced3b83bc9b7ba2e18f99ef608ba2c6d6813315d")
            else:
                self.assertIn(prof["commitSha"], prof["packageUrl"])

    def test_goetist_astral_rebirth_hud_fractional_and_exact_tick_display(self):
        hud_path = REPO_ROOT / "channels" / "testing" / "payload" / "addons" / "vanacore" / "soulspire_core" / "soulhud" / "soulhud_layout.lua"
        src = hud_path.read_text(encoding="utf-8")
        self.assertIn("(rbSnap * 5) % 100 ~= 0", src)
        self.assertIn("Next +%d", src)
        self.assertIn("rb_granted", src)
        self.assertIn("rb_total", src)
        self.assertIn("resolve_pct", src)
        self.assertIn("RES -%d%%", src)
        self.assertNotIn("Overchannel", src)

    def test_channeler_living_conduit_two_slot_hud(self):
        hud_path = REPO_ROOT / "channels" / "testing" / "payload" / "addons" / "vanacore" / "soulspire_core" / "soulhud" / "soulhud_layout.lua"
        src = hud_path.read_text(encoding="utf-8")
        self.assertIn("ally_kind", src)
        self.assertIn("enemy_kind", src)
        self.assertIn("Absolute Convergence", src)
        self.assertIn("TORR", src)
        self.assertIn("CASC", src)
        self.assertNotIn("Conduit Link", src)


if __name__ == "__main__":
    unittest.main()

# SoulspireXI Launcher — Automatic Self-Updater & One-Time Migration Guide

## Architecture Overview

Starting with `SoulspireLauncher` `v2.2.0` (on `feat/launcher-auto-self-updater`):

- **Zero-Admin Per-User Installation (`%LOCALAPPDATA%\SoulspireXI\Launcher\`)**:
  - `SoulspireLauncher.exe` — canonical entry point (Start Menu & Desktop shortcuts remain stable across updates).
  - `SoulspireUpdater.exe` — independently packaged, self-contained atomic updater & rollback helper.
  - `releases\<version>\` — versioned release archive (automatically retains current + previous 2 versions).
  - `rollback\SoulspireLauncher.prev.exe` and `rollback\SoulspireUpdater.prev.exe` retain the previous release pair.
  - `install-state.json` tracks the active release and both executable hashes. `pending-release-pair.json` lets the updater resume an interrupted replacement before the launcher opens.
  - `logs\updater.log` — structured updater & rollback diagnostic log.
- **Preserved Player Data**:
  - `%APPDATA%\SoulspireXI\settings.json` (Update Channel, Production/Staging environment, Staging ports, graphics, gamepad, DPAPI-encrypted credentials, Ashita path) is **never overwritten**.
  - Existing `Ashita/` installations are preserved untouched.
- **Verified Trust Chain**:
  - Stable and Testing prefer `https://downloads.soulspirexi.com/launcher/{channel}/latest.json`. GitHub channel feeds and Releases remain available during migration.
  - The pinned ECDSA P-256 key authenticates launcher metadata and the detached signature for each managed manifest. The launcher verifies download origins and redirects, package size and SHA-256, and both launcher ZIP executable hashes.
  - The verified target updater runs from staging so it can replace the active launcher and updater. Both executables must match the same release before startup can proceed.
- **Staging Relay Coordination**:
  - Automatic updates defer cleanly if the Staging TCP relay (`StagingRelayService`) is running so active gameplay sessions are never severed; manual update clicks explicitly warn and require user confirmation before stopping the relay.

---

## Bridge release for installations that only trust GitHub

Publish the bridge for each supported channel through the existing signed release workflow. Keep the bridge metadata on the existing GitHub discovery path and sign a GitHub Release asset URL in that metadata. A launcher that only trusts GitHub must be able to install the complete bridge ZIP before it receives links to the self-hosted origin. Validate the upgrade with the actual old launcher and through its normal update action.

Keep the signed bridge ZIP and verification instructions available through the official downloads page for players who miss the automatic transition, including after the GitHub compatibility feed is eventually retired. The manual recovery route uses the full paired ZIP. Replace or install both executables together and keep the existing settings and profile directories. Do not retire the existing feed until the bridge and manual recovery route have passed acceptance.

---

## One-Time Manual Migration (Existing Players on Pre-2.2.0 Launchers)

> **Honest Migration Note:** Earlier `SoulspireLauncher.exe` builds (`v2.1.10` and temporary GitHub Actions artifacts without `SoulspireUpdater.exe` or channel-scoped `launcher-release.json` support) cannot automatically acquire the new standalone updater, SHA-256/ECDSA package verification, or per-user versioned directory layout until updated **once**.

To migrate an existing Windows PC onto the self-updating installation (one time only):

1. Download the published **`SoulspireLauncher-win-x64.zip`** from the GitHub Release for your channel (Stable or Testing Core UI) and extract `SoulspireLauncher.exe` + `SoulspireUpdater.exe` into any temporary folder (e.g. `Downloads\SoulspireLauncher\`).
2. Run `SoulspireLauncher.exe` (no Administrator prompt required).
3. Open **Setup & Diagnostics** → click **`Install Per-User`** (installs into `%LOCALAPPDATA%\SoulspireXI\Launcher\`, preserves your existing `Ashita` folder and `%APPDATA%\SoulspireXI\settings.json`, creates Start Menu + Desktop shortcuts, and relaunches from the installed copy).
4. Delete the temporary folder in `Downloads`. From this point forward, every launcher update downloads, verifies, installs, and restarts automatically.

---

## Windows End-to-End Upgrade Verification Protocol (Older Build → Newer Build)

1. Publish an initial Testing Core UI release (e.g. `v2.2.0-testing.core-ui.1`) via GitHub Actions `workflow_dispatch` (`publish_channel=testing-core-ui`, `release_tag=v2.2.0-testing.core-ui.1`) or tag push.
2. Perform the one-time per-user installation on Windows from `v2.2.0-testing.core-ui.1`, select **Testing — SoulspireXI Core UI & Gamepad** + **Staging Server**, and verify normal launch.
3. Publish a newer Testing Core UI release (e.g. `v2.2.0-testing.core-ui.2`).
4. Start the installed `v2.2.0-testing.core-ui.1` launcher on Windows without downloading anything manually:
   - Confirm status transitions: `Checking` → `Downloading (%)` → `Verifying SHA-256` → `Installing via SoulspireUpdater` → `Restarting` → `Update completed (v2.2.0-testing.core-ui.2)`.
   - Confirm `%LOCALAPPDATA%\SoulspireXI\Launcher\releases\2.2.0-testing.core-ui.2\SoulspireLauncher.exe`, `rollback\SoulspireLauncher.prev.exe`, and `logs\updater.log` exist.
   - Confirm Update Channel (`Testing Core UI`), Server Environment (`Staging`), Ashita path, and game manifest sync are preserved.
   - Test **Setup & Diagnostics → Rollback to 2.2.0-testing.core-ui.1** and verify clean rollback + restart.

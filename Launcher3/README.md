# SoulspireXI Launcher 3.0 Testing candidate

This branch leaves 2.x, the signed feeds, the release key and both game manifests in place. It targets Windows x64 with Microsoft Edge WebView2 Runtime. The updater bundles .NET 8 x64. No shared .NET runtime is required. Do not install the development ZIP over a live launcher pair.

## Cinematic playback on Windows

The launcher window uses software video decoding. With hardware decoding, WebView2 can fail on the first VP9 frame and leave only the poster visible. GPU compositing stays enabled. The setting belongs to this window and does not change game or system settings.

For a packaged build, open the launcher with Windows animations enabled. Confirm the three spires fracture in sequence, the button changes to **Replay cinematic** after about 21 seconds, and replay and pause both work. With reduced motion enabled, expect the still background and no playback button.

## Build and test

### FFXI setup

On a clean Windows PC, choose **Set up**, select the game region and review the linked Square Enix agreement. **Agree & install** starts the resumable download, verifies each part, unpacks the FXPK archive under the current user's local app data using Windows LZMS and checks the full SHA-256 and installer publisher. When Windows asks, approve the Square Enix installer and finish both the viewer and game. The launcher then rescans the regional installation, saves the profile path and region and syncs the signed SoulspireXI files. Sign in with a SoulspireXI account or choose **Create a SoulspireXI account**.

* Already installed? Choose **FFXI setup** and **Set up SoulspireXI** to use the registered client. Folder controls, registry repair, the earlier five-part installer and PlayOnline remain under troubleshooting. If the regional file list returns HTTP 403, 404 or 410, guided setup automatically uses the verified five-part download. Keep the default extraction folder when prompted. The earlier extractor can still require Windows approval. A failed integrity check never triggers a fallback. The older archive digests are based on [Crystal Launcher 1.2.9](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/installer.rs).
* Setup and Play compare the game's and viewer's applied patch.ver records with their regional Square Enix services in parallel. The check uses no credentials and modifies no retail files. A mismatch is advisory. Use PlayOnline to apply retail patches. A timeout or invalid record means the version could not be confirmed. The check does not validate every file or block a private-server login.
* Interoperability references include [Crystal's official archive format notes](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/adf24ec09f9f4851deaf7c12a25d71793e3725fa/crates/core/src/installer/fxpk_tar.rs), [version checks](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/patch.rs) and [POLP framing](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/updater/polp.rs). No game archives are distributed with the launcher.
* **Repair registration** requests elevation and confirms the old and new machine-wide paths. It only writes 0001 and 1000 after checking the game files and Square Enix signatures. It refuses to displace a different working installation.

Run `dotnet run --project checks -c Release -- --retail-checks` for offline checks. Set `SOULSPIRE_CHECK_RETAIL_REGISTRY=1` for the disposable HKCU test, `SOULSPIRE_PROBE_RETAIL=1` for HTTP metadata probes, or `SOULSPIRE_CHECK_INSTALLED_US=1` for a read-only check of an installed US client.

### Building the launcher

Use PowerShell 7, Node/npm, the .NET 8 SDK, Rust stable MSVC and Visual Studio C++ Build Tools. From this directory run the following commands.

```powershell
./build.ps1
cargo +stable-x86_64-pc-windows-msvc test --locked --release
dotnet run --project checks -c Release -- <extracted-testing-55-folder> publish
./checks/smoke.ps1
```

The last two checks contact the official Testing channel. The smoke test downloads the current native payload into a new temporary directory, prints its path and retains it for inspection. It never logs in. The existing build workflow routes this feature branch and the matching 3.x Testing version through the new build, then uses the existing package metadata and ECDSA verification steps. A feature push does not publish a Release. The local ZIP has no publisher signature.

## Components

* Tauri 2 hosts a framework-free TypeScript interface. Rust isolates account profiles, checks the exact companion binary before starting it, serializes work, streams progress, handles pause/resume, unlocks Windows DPAPI credentials and starts the verified VanaCore executable with a private stdin pipe.
* SoulspireUpdater is a short-lived, compressed, self-contained .NET 8 executable. It retains the release-pair transaction protocol and shares the existing trust, VanaStore integration, configuration and installation discovery code. Its worker accepts one JSON request on stdin. It exits when the operation finishes. No local server or resident helper runs.
* The signed channel approval binds the exact manifest, immutable payload path and VanaCore archive. The included runtime inventory was derived from the hash-verified .36 archive. Subsequent approved archives supply their own inventories after SHA-256 verification. The launcher's allowlist excludes optional addons, alternate clients and player config. It reuses matching files from the native installation or old staging area.
* Native addons, store policy, registry data and Pivot overlays are checked individually. Direct upstream VanaStore files use the existing pins. Repair stages changes and restores replaced files on commit errors. Interrupted operations can retry using complete verified cache entries. Pause holds a running transfer. An incomplete file restarts on retry.
* The existing local model builder runs only when its input fingerprint changes. It uses a separately downloaded SHA-256-pinned 10,926,675-byte CPython 3.13.9 embeddable archive from python.org. Its generated game data and archive stay with the native game profile. Preview 6 plays the approved Crystal Transfer cut of the Silent Sundering once as a silent, local launcher background. It never blocks normal launcher controls, respects Windows reduced motion, and uses a local still if playback is unavailable. The header button can pause or replay it. The original source art and Windows app icon remain unchanged. This artwork is not a VanaCore game update and makes no in-game changes. There is no remote promotional campaign feed in this build.

## Upgrade recovery

On normal startup the launcher loads the Default profile, confirms local UI initialization and checks the selected channel once before refreshing server status. The automatic check requires both the signed hosted feed and its matching signed release approval. It never falls back to an unpublished GitHub build. If the check times out, the installed launcher remains usable. A newer eligible version downloads automatically, verifies the ZIP and both executables and starts the verified updater to replace the pair and restart.

Post-update, failure and rollback restarts skip the automatic check. After rollback, the same target and older releases stay on hold until a newer release appears or the user explicitly retries in Settings. Registry repair, FFXI download and game updates remain separate actions.

The staged 3.x updater checks for an installed machine or user WebView2 runtime and its browser executable before changing the pair. If absent, it leaves both files in place, tries to reopen the verified installed pair with `--update-failed` and displays a Windows warning. It does not install prerequisites. After a swap, a process creation failure or abnormal exit within 30 seconds triggers rollback only while that same release is still awaiting verification. A normal close or slow startup does not trigger rollback. Later UI initialization errors offer recovery through a native dialog and the hash-checked archived updater.

For the local transaction checks without feed access, run `dotnet run --project checks -c Release -- <extracted-testing-55-folder> publish --offline`. The checks run the published worker with an empty .NET search root, simulate missing WebView2 and a failed startup, then exercise the real file transaction, interruption recovery and hash checks in a temporary directory. They do not start the game or confirm the WebView2 UI opened.

## Migration and limits

The first launch copies the 2.x roaming settings to the Default account under the SoulspireXI Launcher3 profile directory. The old settings remain available to 2.x. Use FFXI setup to prepare the retail installation and Settings to select the parent of the native folder. SoulspireXI and VanaCore install alongside FFXI.

Only the approved native Production game path is enabled. Stable currently offers no approved native client. Classic Ashita, the compatibility engine, their plugins and standalone legacy addons remain accessible through the previous launcher. Staging relay and custom targets, per-user shortcut installation and diagnostic export have no equivalent controls here. Settings also provides a manual update check. Status reports lobby/search reachability, without a player count. Profile import and verified launcher rollback are separate from gameplay certification.

Keep .55 available. Before distribution, validate the signed candidate through the installed .55 update action, recovery after process interruption, runtime prerequisites on clean Windows and a real authenticated game session. The integration checks exercise the release transaction directly and cannot establish those results.

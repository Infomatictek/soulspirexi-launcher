# SoulspireXI Launcher 3.0 Testing candidate

This branch leaves 2.x, the signed feeds, the release key and both game manifests in place. It targets Windows x64 with Microsoft Edge WebView2 Runtime. The updater bundles .NET 8 x64. No shared .NET runtime is required. Do not install the development ZIP over a live launcher pair.

## Windows setup for players

Download **SoulspireSetup.exe** from the [SoulspireXI website](https://soulspirexi.com/) and run it. It includes .NET 8. If Microsoft Edge WebView2 is missing, choose **Yes** to let setup download and install it from Microsoft. Windows may ask for approval. If you decline or the connection fails, run setup again.

Setup checks the signed Testing feed and its release approval, verifies both executable hashes, installs the pair under `%LOCALAPPDATA%\SoulspireXI\Launcher3` and opens the launcher. Use **SoulspireXI Launcher (Testing)** in the Start menu next time. The Stable launcher and its shortcut stay separate. Setup requires internet access and does not install the game.

Build the website download with `dotnet publish setup -c Release -o publish/setup` from this directory. Only distribute the single `SoulspireSetup.exe` from a reviewed build. It discovers the release at run time. The website setup executable is separate from the signed launcher ZIP.

Run `dotnet run --project checks -c Release -- --startup-checks` for offline consent, redirect, signature, corrupt package, first install and repeat install checks. Add a separate `--onboarding-live` run to download the current Microsoft bootstrapper and install the approved pair in a disposable directory without running either download. On clean Windows x64 without shared .NET or WebView2, test declining and retrying, then check that setup opens the launcher and a second launch skips the prompt. Also test a per-user WebView2 install, a failed connection and a blocked installer.

## Cinematic playback on Windows

The launcher window uses software video decoding. With hardware decoding, WebView2 can fail on the first VP9 frame and leave only the poster visible. GPU compositing stays enabled. The setting belongs to this window and does not change game or system settings.

The launcher follows Windows animation preferences on first use. **Play cinematic** overrides reduced motion for this launcher and loops the video. **Pause cinematic** returns to the poster. Both choices persist on this PC. To restore automatic behavior, select **Settings → Launcher background → Follow Windows** and save. Check playback across the 21-second loop and after reopening. If decoding fails, the poster and retry control remain available.

## Build and test

### Controller settings

Open **Settings → Controller settings** to see the active source. On first Play with no account bindings, the launcher reads FFXI's Windows settings, then looks for missing values in an existing Ashita boot profile and migrated launcher settings. It never writes to the Windows registry for controller setup. Without a saved layout, VanaCore uses its defaults.

* **Import from FFXI** scans again, including Ashita. Review the source, XInput or DirectInput button assignments, vibration and background input. Leave **Disable controller detection** off to play with a controller. Use **Restore defaults** to remove a stale device selection and return to the XInput layout.
* **Save settings** queues edits for the next Play. Closing without saving discards controller edits. Once applied, later in-game changes take priority. Stick axes, the extended map and device selection are preserved when editing individual buttons.
* For an offline check run `dotnet run --project checks -c Release -- --controller-checks`. On Windows, compare a fresh account against FFXI Pad Config, test Confirm and Cancel with an attached controller, then change a setting in `/vana` and relaunch. Check a second account independently.

### FFXI setup

Choose **Set up**, select the game region, review the linked agreement and choose **Agree & install**. The launcher verifies and extracts the download, checks the Square Enix setup publisher, and installs missing PlayOnline Viewer and FFXI components in that order. Windows may request approval for extraction and each MSI. Quiet setup uses Windows Installer with no automatic restart and requests a writable game location under the player's Local AppData. Choose **Use the Square Enix wizard** to see bundled license screens and choose folders. Unknown package layouts use the wizard. After a restart or cancellation, open setup again. Verified downloads are reusable.

* If step 3 opens Windows Installer help and reports **1639**, close the help window, select **Use the Square Enix wizard** and choose **Agree & install** again. Keep the same region to reuse verified downloads. Install PlayOnline Viewer if missing, then FINAL FANTASY XI. When the wizard closes, choose **Check again** if setup hasn't continued.
* With an existing installation, choose **FFXI setup** and **Set up SoulspireXI**. Leave **Keep FFXI and PlayOnline updated** selected to enroll this profile and these registered folders. Clear the checkbox and run setup again to stop automatic patching. Other installations stay unmanaged. Close the game and PlayOnline before patching. If Windows blocks a write, approve the administrator prompt to retry the update in place. Only the updater requests elevation.
* If you decline, Windows cannot start the elevated updater, or it still lacks write access, Soulspire makes a writable copy of both products under `%LOCALAPPDATA%\SoulspireXI\RetailCopies`. Allow space for a second installation and the update. Soulspire switches this profile after patching and verifying the copy. It leaves the original folders and Windows registration in place. **Open PlayOnline** and **Repair registration** are unavailable for copies. To switch back, choose **Check again** to find the registered installation, then **Set up SoulspireXI**.
* Setup and Play compare the applied patch.ver records with the regional services in parallel. A timeout or unreadable version stays unverified. Managed folders receive verified newer releases during setup and before Play. The launcher stages direct replacements for changed files and retains backups in each product's .soulspire-retail/backup folder. Modded files included in an update may be replaced. Interrupted commits are restored on the next managed setup. Each product commits separately. The applied version changes last.
* Patching accepts only release-specific SHA-256 catalog and program digests embedded in the signed updater. US and EU share the W2U service. JP uses W20. New releases require reviewed pins in worker/RetailPins.json. For an unknown release, use the standard PlayOnline option or update the launcher. Never trust the legacy transport checksum alone. The older five-part installer uses digest observations from [Crystal Launcher 1.2.9](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/installer.rs).
* Interoperability references include [Crystal's official archive format notes](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/adf24ec09f9f4851deaf7c12a25d71793e3725fa/crates/core/src/installer/fxpk_tar.rs), [version checks](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/patch.rs) and [POLP framing](https://github.com/Offset437/FFXI-Crystal-Launcher/blob/6087c189d826faa9b98df9049de6e9a5234ae7db/src/updater/polp.rs). No game archives are distributed with the launcher.
* **Repair registration** requests elevation and confirms the old and new machine-wide paths. It only writes 0001 and 1000 after checking the game files and Square Enix signatures. It refuses to displace a different working installation.

Run `dotnet run --project checks -c Release -- --retail-checks` for offline checks. Set `SOULSPIRE_CHECK_RETAIL_REGISTRY=1` for the disposable HKCU test, `SOULSPIRE_PROBE_RETAIL=1` for live version, installer metadata, catalog and in-memory file checks, or `SOULSPIRE_CHECK_INSTALLED_US=1` for a read-only check of an installed US client.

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

## Preview 7 Windows acceptance

Use a disposable Windows snapshot. Check both a fresh account and an older registered client with a known local version. Record the number of Windows approvals, install locations, final patch records, version and first VanaCore login. Verify a second Play downloads nothing. Repeat after declining approval, interrupting a patch and disabling automatic updates. Check that a shared client remains unchanged until enrolled. The offline checks simulate these flows without running MSI packages or changing an installed game.

## Upgrade recovery

On normal startup the launcher loads the Default profile, confirms local UI initialization and checks the selected channel once before refreshing server status. Pressing **Play** checks the selected profile’s launcher channel again before sign-in and retail patching. If an update restarts the launcher, press **Play** again after it opens. The automatic check requires both the signed hosted feed and its matching signed release approval. It never falls back to an unpublished GitHub build. If the check times out, the installed launcher remains usable. A newer eligible version downloads automatically, verifies the ZIP and both executables and starts the verified updater to replace the pair and restart.

Post-update, failure and rollback restarts skip the automatic check. After rollback, the same target and older releases stay on hold until a newer release appears or the user explicitly retries in Settings. Registry repair, FFXI download and game updates remain separate actions.

The staged 3.x updater checks for an installed machine or user WebView2 runtime and its browser executable before changing the pair. When missing, it offers the Microsoft Evergreen installer, checks the publisher and rechecks the runtime. Declining or failing setup leaves both files in place. For direct launches, the native host can use its verified companion to install WebView2 before creating a window. After a swap, a process creation failure or abnormal exit within 30 seconds triggers rollback only while that same release is still awaiting verification. A normal close or slow startup does not trigger rollback. Later UI initialization errors offer recovery through a native dialog and the hash-checked archived updater.

For the local transaction checks without feed access, run `dotnet run --project checks -c Release -- <extracted-testing-55-folder> publish --offline`. The checks run the published worker with an empty .NET search root, simulate missing WebView2 and a failed startup, then exercise the real file transaction, interruption recovery and hash checks in a temporary directory. They do not start the game or confirm the WebView2 UI opened.

## Migration and limits

The first launch copies the 2.x roaming settings to the Default account under the SoulspireXI Launcher3 profile directory. The old settings remain available to 2.x. Use FFXI setup to prepare the retail installation and Settings to select the parent of the native folder. SoulspireXI and VanaCore install alongside FFXI.

Only the approved native Production game path is enabled. Stable currently offers no approved native client. Classic Ashita, the compatibility engine, their plugins and standalone legacy addons remain accessible through the previous launcher. Staging relay and custom targets, per-user shortcut installation and diagnostic export have no equivalent controls here. Settings also provides a manual update check. Status reports lobby/search reachability, without a player count. Profile import and verified launcher rollback are separate from gameplay certification.

Keep .55 available. Before distribution, validate the signed candidate through the installed .55 update action, recovery after process interruption, runtime prerequisites on clean Windows and a real authenticated game session. The integration checks exercise the release transaction directly and cannot establish those results.

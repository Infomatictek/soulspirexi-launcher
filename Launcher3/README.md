# SoulspireXI Launcher 3.0 Testing candidate

This branch leaves 2.x, the signed feeds, the release key and both game manifests in place. It targets Windows x64 with Microsoft Edge WebView2 Runtime. The updater bundles .NET 8 x64. No shared .NET runtime is required. Do not install the development ZIP over a live launcher pair.

## Cinematic playback on Windows

The launcher window uses software video decoding. With hardware decoding, WebView2 can fail on the first VP9 frame and leave only the poster visible. GPU compositing stays enabled. The setting belongs to this window and does not change game or system settings.

For a packaged build, open the launcher with Windows animations enabled. Confirm the three spires fracture in sequence, the button changes to **Replay cinematic** after about 21 seconds, and replay and pause both work. With reduced motion enabled, expect the still background and no playback button.

## Build and test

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
* The existing local model builder runs only when its input fingerprint changes. It uses a separately downloaded SHA-256-pinned 10,926,675-byte CPython 3.13.9 embeddable archive from python.org. Its generated game data and archive stay with the native game profile. Preview 3 plays the approved Crystal Transfer cut of the Silent Sundering once as a silent, local launcher background. It never blocks normal launcher controls, respects Windows reduced motion, and uses a local still if playback is unavailable. The header button can pause or replay it. The original source art and Windows app icon remain unchanged. This artwork is not a VanaCore game update and makes no in-game changes. There is no remote promotional campaign feed in this build.

## Upgrade recovery

The staged 3.x updater checks for an installed machine or user WebView2 runtime and its browser executable before changing the pair. If absent, it leaves both files in place, tries to reopen the verified installed pair with `--update-failed` and displays a Windows warning. It does not install prerequisites. After a swap, a process creation failure or abnormal exit within 30 seconds triggers rollback only while that same release is still awaiting verification. A normal close or slow startup does not trigger rollback. Later UI initialization errors offer recovery through a native dialog and the hash-checked archived updater.

For the local transaction checks without feed access, run `dotnet run --project checks -c Release -- <extracted-testing-55-folder> publish --offline`. The checks run the published worker with an empty .NET search root, simulate missing WebView2 and a failed startup, then exercise the real file transaction, interruption recovery and hash checks in a temporary directory. They do not start the game or confirm the WebView2 UI opened.

## Migration and limits

The first launch copies the 2.x roaming settings to the Default account under the SoulspireXI Launcher3 profile directory. The old settings remain available to 2.x. Use Settings to select a retail FFXI installation and the parent of the native folder. Fresh setup installs SoulspireXI and VanaCore alongside an existing licensed FFXI installation. It does not distribute retail FFXI.

Only the approved native Production game path is enabled. Stable currently offers no approved native client. Classic Ashita, the compatibility engine, their plugins and standalone legacy addons remain accessible through the previous launcher. Staging relay and custom targets, per-user shortcut installation and diagnostic export have no equivalent controls here. Launcher updates are user initiated. Status reports lobby/search reachability, without a player count. Profile import and verified launcher rollback are separate from gameplay certification.

Keep .55 available. Before distribution, validate the signed candidate through the installed .55 update action, recovery after process interruption, runtime prerequisites on clean Windows and a real authenticated game session. The integration checks exercise the release transaction directly and cannot establish those results.

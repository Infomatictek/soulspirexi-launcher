# VanaStore on Testing

The native overlay uses [Carver's VanaStore 0.4.3](https://github.com/CatsAndBoats/cexi-addons/tree/7df93c65f4a009997af356cc4f775927de2a355d/addons/vanacore/vanastore).
The signed Testing policy activates the matching launcher pins. Check / Sync fetches 18 original files directly from GitHub, including all three font licenses. The repository and release mirror carry no upstream Lua or fonts. A first install requires access to raw.githubusercontent.com. The launcher stages and verifies the full set before replacing anything.

VanaCore loads vanastore as a built-in default. Use /store or /vanastore. Addons use the existing catalog and VanaCore package reader, installer and backups. This client uses the upstream Lua SHA-256 fallback and supports addon.json packages. Plain ZIPs are browse-only. The launcher retains native package loads across boot regeneration. Preferences and installation records live in settings/addons/vanastore outside the replaced code directory. An existing store folder goes to backups/addons before replacement.

The Testing policy protects project and bundled names. VanaStoreBundle applies small line edits locally to the exact hashed files to limit the catalog, reject adoption and plugins, and remove the updater and alternate origins. No upstream updater is downloaded. A native addon executes Lua, so install only addons you trust.

For upgrades, review upstream changes and permissions, regenerate pins from Git blobs with LF bytes, review the integration line positions, and change the policy revision and its digest together. Test a fresh sync, tampered files, controller, catalog and boot preservation before signing a new Testing launcher. Keep the previous signed generation and launcher available.

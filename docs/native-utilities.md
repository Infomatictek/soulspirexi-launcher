# Optional VanaCore utilities

Use Testing content 2.2.3-testing.66 with the matching Launcher 3 updater build (3.0.0-testing.11) or a compatible successor. Sync, launch Native and open **/vana > Addons**. Each utility starts off. Switch on just the ones you want. With VanaCore's default boot following enabled, the launcher keeps that selection on the next launch. Closing a panel can leave its add-on running. Use the Addons switch to stop it.

| Add-on | Use |
|---|---|
| soulspire_check | Use /check for an extra chat line with level, relative evasion and defense. |
| soulspire_levels | Round level badges beside monster names. /moblevels labels adds grades and /moblevels legend explains the colors. |
| soulspire_guide | Target an enemy and use /check. /md toggles a movable panel with distance, claim and scouting information. |
| soulspire_status | Target a monster for a floating HP bar, effect names and server timers. /ke hides or shows it. |
| soulspire_meter | /metrics toggles the party damage panel. /metrics reset starts over. |
| soulspire_loadouts | /og opens saved armor sets and stat suggestions. Action and stance swaps are off until /og auto on. |

Each add-on includes more help in its own folder. Core stays loaded when you turn any or all of them off. Existing Soul, talent, CrystalSocket and job displays stay in Core. FPS, screenshots, timestamps and Pivot use VanaCore's built-in controls.

## Implementation and limits

The behavior references were the Classic launcher's option labels, commands and release notes, the Gear Manager user guide and the project's client migration audit. The implementations use VanaCore events, game data, settings and drawing APIs and the server's packet contracts. No Classic add-on source, Classic item tables, mob databases, icons or fonts are packaged in these six folders. Old command names are compatibility shortcuts. Avoid enabling other packages that bind the same commands.

Monster utilities share the visibility helper in Soulspire Core. Badges and status bars attach to the name in the world with depth testing enabled. They hide when the camera cannot confirm line of sight, as do the guide panel and additional check information. A missing camera or collision map disables these displays. Standard game chat stays unchanged.

Check, Guide, Status and Levels each require the matching server visibility update. Each works with the other three turned off. The camera is checked every frame for overlays. F11 and hidden nameplates suppress them. The Hide monsters’ names graphics setting refreshes every 0.2 seconds. If the camera can see around a corner but the player cannot, allow up to the next server update for the display to clear.

Every two seconds the server sends visible monsters within 50 yalms in groups of 30, nearest first. The first group gets automatic badges. A selected enemy in any later group still gets a badge and target details. It sends one empty list when sight of the last monster is lost. SSML v1 shares the status carrier. An impossible-to-gauge monster can appear in Guide and Status without the server sending its level or grade. Ordinary /check messages cannot restore a withdrawn badge.

The guide can display a normal check without the server supplement. SSFG v1 adds range, aggression, linking and weakness hints on a successful monster check. The status overlay uses live snapshots and Core's custom status names, with text labels instead of imported art. The meter is a direct damage estimate. Loadouts use local stat estimates and exact item matches. With auto enabled, Loadouts queues armor before the original action and restores after a response or timeout. Weapons and appearance are untouched. See each package's README for coverage.

For rollback, switch off the utilities and revert to the previous signed Testing pair and content. The server supplement has no database or player-state migration and can be removed independently. Preserve player settings.

## Rebuild the armor data

Run python3 scripts/build-loadout-stats.py /path/to/LandSandBoat/server with the pinned Git object available. The script extracts numeric properties for supported profiles without executing upstream scripts. Regenerate Testing manifest hashes after changing packaged files. The minimal native.41 distribution lacks the optional VanaCore equipment catalog, so Loadouts ships its own server-derived data. Keep the source acknowledgment and GPL license with it.

For a gameplay check, compare a long cast with auto off and on. Verify the server receives exactly one action, the intended armor precedes it, midcast follows the start message, and a completed or interrupted action restores the expected set. Repeat with a missing item, locked slot, slow updates and a weapon skill. Confirm weapons and ammo stay unchanged. Record any lost or repeated action as a failure.

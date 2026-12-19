# White Mage auditions in VanaCore Testing

With the game closed, sync Testing content 2.2.3-testing.76 or later. Start VanaCore and stand idle outside combat with Freecam closed. Enter `/whmtest` for the list and `/whmtest chime` for the first motion. Names and numbers both work. Each command auditions one local motion and sound. It does not send an action or consume TP. Other players cannot see the preview.

| # | Skill | # | Skill |
| --- | --- | --- | --- |
| 1 | Chime | 9 | Matins |
| 2 | Reliquary | 10 | High Mass |
| 3 | Siege Psalm | 11 | Lux Bolt |
| 4 | High Noon | 12 | Tithe Shot |
| 5 | Vespers | 13 | Triptych |
| 6 | Rebuke | 14 | Glass Drill |
| 7 | Keystone | 15 | Sundial |
| 8 | White Ash | 16 | Sunspot |

Try a party target with `/whmtest chime solace` and `/whmtest chime misery`. Solace marks the recipient. Misery adds a second barrier on the caster. With no party target the preview uses yourself. The normal Chime command reads the local stance. Other variants use a fixed demonstration. Weapon silhouettes, impact and barriers are local drawings. Ranged hits aim at a point in front of the player.

Use `/whmtest stop` or move to cancel motion. A short WAV already playing can finish. Report the command, race, camera angle, equipment and observed behavior through the usual Testing feedback channel. Check whether the right hand grips the club, the left arm carries the shield and each sound lines up with the impact. Note any loudness fatigue or missing sounds. No automatic telemetry is enabled.

## Release checks

The Testing manifest supplies seven original motion banks, seven pose tables, a clip catalog, sixteen procedural WAVs, one preview module and the updated Testing core. Both Tarutaru selections use the same rig. The only overlay paths added are motion placeholders in ROM/68 with file numbers 77–80 and 83–85. The source build checks for empty 48-byte motion directories with unique file IDs 32105–32108 and 32111–32113. Recheck those reservations for retail version changes. Do not replace occupied slots. No Bell Ringing override or file table is included.

Use the manifest verifiers, Python discovery, `luajit tests/whm_preview.lua` and `dotnet run --project Launcher3/checks/Checks.csproj -c Release -- --whm-sync .` from the repository root. The sync check verifies the destination paths and bytes using the native resolver. It does not exercise delivery signatures or in-game playback. Keep the release marked unverified until human checks are complete.

For rollback, restore the previous signed Testing generation through the channel publisher. Revert the preview entries and hooks in the next manifest. The preview never edits retail files, the Pivot order, player settings or server state.

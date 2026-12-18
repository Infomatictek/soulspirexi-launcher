# Retail compatibility in Launcher 3

Testing uses the existing signed approval and exact manifest byte digest. Add a
`retailCompatibility` array to the final channel manifest before signing it.
Publish exactly one current profile per region (US, EU and JP). An older
install can upgrade using the signed target alone. The transaction verifies
the destination before committing. Retired versions cannot launch, even
after restoring a backup. Re-enable updates in FFXI setup to resume Play.
An older feed without rows deliberately holds Play and game updates. Deploying
this worker alone would block existing players. Stable still needs its own
approved native release.

Each schema 1 row carries `region`, `version`, `adapter`, the native
`packageSha256`, matching `registryHash` and `identityHash`, FFXiMain
`sha256`, `size`, numeric PE `timestamp` and `imageSize`, the approved
`pins` object from RetailPins.json and the `resources` dictionary. Use
uppercase SHA-256 for game assets. The three required resource keys are
FTABLE.DAT, VTABLE.DAT and ROM/118/111.DAT. Refresh release approval after
any change. Never put the retail files themselves into the release.

Automatic retail patching keeps the existing installation-specific opt-in.
If the remote game has no approved profile but the installed one verifies,
it stays in place. Each game, viewer and managed native transaction has
its own lock, staging area, journal and changed-file backup. Play checks
for interrupted updates and verifies the selected profile again after sync.
Use Restore in FFXI setup to recover the last journaled game version. This
pauses automatic patching. A mismatch stops recovery and preserves the
journal for repair. A separate PlayOnline installation and updates made
outside the launcher have their own recovery requirements.

## Checks

Run `Checks.exe --retail-checks` for fixtures. Run `Checks.exe --retail-replay
BACKUP_GAME_FOLDER CURRENT_GAME_FOLDER` with a matching authorized US pair
to rehearse the transition in a temporary tree. Both input paths are read-only.

The private coordinator invokes `Checks.exe --retail-lab probe US GAME OUTPUT`
for discovery. Its final two optional arguments are the reviewed catalog file
and uppercase digest from the clean launcher checkout. Apply and rollback
are limited to a marked isolated copy separate from the registered game.
Never point these operations at an active profile. The lab is excluded from
the player-facing update path.

## Testing launcher release

Run `Checks.exe --testing-profile channels/testing/manifest.json` against
the proposed feed. Every CI run checks the profile data and registry identity.
Launcher 3 Windows builds also use the worker's Play and updater selection
paths for all three regions and compares the program inventory to the
embedded catalogs. On the Windows QA client, append the installed region
and game directory to verify the PE headers, program files and resources
on disk. Record which installation was exercised. Matching catalogs do
not establish a live test in another region.

For a launcher update retaining the same native client, registry and
payload, also verify the signed CI package, startup, upgrade, recovery,
current client login, hooks, menu navigation and clean shutdown. Compare
the published manifest and approval signatures and exact file hashes
before activating the launcher. Keep the preceding generation available
for rollback and require the Testing owner's approval for the launcher.

The gameplay matrix, controller coverage and visual certification keep
their own results. This check grants no gameplay or Stable certification.

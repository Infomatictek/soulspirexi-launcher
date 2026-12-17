# Channeler and Soul Echo checks on the Testing client

## Names in macros and the battle log

Use the full name from the Magic menu. Put names with spaces in double quotes. On a character who has learned these spells, try each line separately.

```text
/ma "Martyr" <me>
/magic "Bishop" <me>
/ma "Accelerate" <me>
/ma "Arcane Torrent" <t>
```

The first two commands summon the same Echoes as their menu entries. Check their roles in the party list. The summoned character's personal name can differ from the Echo name. Existing macros using the retail names still work. The game continues to check learned spells, recasts, party size, targets and zone restrictions.

At level 10, check Accelerate, Conduit Bolt, Arcane Torrent and Aether Siphon. Arcane Cascade unlocks at level 20. The English battle log should show the active Soul's spell in your casting messages. For example, Accelerate still grants the **Haste** status. Other casters, status effects, damage and player chat should keep their original text.

## Visual check

Use the Testing Core with the matching VanaCore pose library, Direct3D 11 or 12 and a nonzero `[graphics] soulspire.torrent` opacity. Try the eight character models sequentially. Check the reach, sustained stance and release from the side and from behind. The two points of light should meet between the caster's palms. Check a nearby observer with a different model. Changing the selected target should leave the beam on the original target. Movement or a competing action must release the pose.

For a local pose check without combat, use an isolated QA copy of Core. Load `tests/qa_torrent_preview.lua` with `dofile` just before the final module return in the QA copy of `soulspire_core.lua`. Reload Core and run `/qatorrent` on an idle character looking into open space. Capture a screenshot during the hold, then verify the character returns to idle after six seconds. Check the three motion samples in the VanaCore log. The preview renders a local target and sends no actions to the game server. Remove the test include and reload Core after testing. The preview is excluded from both channel manifests.

Keep preview screenshots separate from real combat evidence. Record the model, motion, renderer, view and any obstruction. A blocked view needs another capture before judging palm alignment.

# Soulspire Armor Loadouts

Open /og or /ogear. Use /og save travel to remember worn armor for this character, job and Soul. Use /og equip travel to request the same pieces from inventory and wardrobes. A missing piece or different augment cancels the request. Empty slots stay as they are unless another piece covers them. For example, equipping a cloak may clear the head slot. Weapons, ranged weapons and ammo are never requested. Use /og delete travel to forget the set.

## Find a set

Run /og build melee and compare the worn and suggested scores. Try defense, healing, magic, precast, weaponskill or ranged in place of melee. Use /og savebuild engaged to store the suggestion or /og apply to wear it. Use /og upgrades melee to include storage in a read-only comparison. Move any suggested pieces yourself, then rebuild.

Scores estimate the selected stats across the set, including equipped weapons. The search keeps up to 64 combinations per slot, favors worn pieces on ties and can miss better combinations. It counts supported augments, tiered set bonuses, selected active conditions and limits on fast cast, cure potency and damage reduction. The defense score gives five points per percentage point of physical or magical reduction, each capped at 50% including general damage reduction. Gear haste can still add points beyond 25%. Scores use server units and exclude unmodeled effects, buffs, scripts and encounter mechanics. Rebuild after changing gear or buffs.

## Switch automatically

Save sets named idle, engaged or resting for stance changes. Save precast, midcast, weaponskill, ability or ranged for actions. Append an underscore and the numeric action ID for a specific override. For example, /og save midcast_12 takes priority over midcast for spell 12.

Use /og auto on to opt in for this session. An action needing a change queues the armor first, then the original player request once. A matching spell start triggers midcast. Completion, interruption, a recognized rejection or a timeout requests the current stance set, falling back to previous armor for touched slots. Overlapping actions pass through without another swap. Very short casts, client queue limits, latency, slot locks and other packet handlers can prevent a change or action. Avoid running another gear manager at the same time. Check equipment if you get a warning. The add-on never retries a player action.

Use /og dress or /og auto off to take control immediately. Manual game gear changes, zoning, changing job, level or Soul, and unloading stop automation. Stopping cancels pending restoration. Equip a saved set manually if needed.

## Data

The armor.json file contains numeric properties derived from [LandSandBoat's server data](https://github.com/LandSandBoat/server/tree/091e7409d1c9d702f366dc374115f939393c46ab) under [GPL v3](https://www.gnu.org/licenses/gpl-3.0.html). VanaCore includes the license in licenses/LICENSE-GPLv3.md. The launcher repository includes the generator in scripts/build-loadout-stats.py. No Classic add-on data or code is needed.

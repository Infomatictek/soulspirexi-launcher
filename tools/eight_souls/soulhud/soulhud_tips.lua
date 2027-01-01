--[[
* SoulspireXI Soul HUD - player-facing tooltip text (66 implemented Souls).
*
* Plain-English mechanic explanations (no raw formulas). Every tooltip is structured as
*   Core Loop (Build -> Spend)  /  How It Scales  /  Right Now (live, resolved here from the 0x1FC kv map)
*   / Next Threshold.
* The server never sends computed text: the resolved numbers below are derived from `kv` quietly in Lua and
* only the clean outcome is shown.
*
* Public API
*   tips.soul(entry, ctx)               -> { weapon = '...', lines = { ... } }   Soul header / medallion / pill
*   tips.element(soulKey, which, ctx)   -> lines | nil     which = 'pips' | 'bar'  (all 66 wired Souls)
*   tips.buff(b, now, fmtTime)          -> title, lines                              ox_buffs status icons
* A `line` is { head = 'Title', text = '...', color = {r,g,b}|nil } or { sep = true }.
* ctx = { kv = {}, lvl = number, boost = { stacks, remSec, at } | nil }
--]]

local M = {}

local GOLD  = { 232, 200, 110 }
local GREEN = { 120, 220, 150 }
local DIM   = { 184, 168, 156 }
local WARN  = { 238, 85, 68 }

-- ---------------------------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------------------------
local function num(kv, key)
    return tonumber(kv and kv[key]) or 0
end

local function str(kv, key)
    return tostring((kv and kv[key]) or '')
end

local function first(kv, ...)
    for i = 1, select('#', ...) do
        local v = tonumber(kv and kv[select(i, ...)])
        if v ~= nil then return v end
    end
    return 0
end

-- Level breakpoints used across the Soul kits: Lv10 / 30 / 50 / 70+.
local function tier(lvl, a, b, c, d)
    lvl = tonumber(lvl) or 0
    if lvl >= 70 then return d end
    if lvl >= 50 then return c end
    if lvl >= 30 then return b end
    return a
end

local function secs(n)
    n = math.max(0, math.ceil(tonumber(n) or 0))
    if n >= 60 then return ('%d:%02d'):format(math.floor(n / 60), n % 60) end
    return ('%ds'):format(n)
end

local function plural(n, one, many)
    return (n == 1) and one or many
end

local function L(head, text, color) return { head = head, text = text, color = color } end
local SEP = { sep = true }

-- ---------------------------------------------------------------------------------------------
-- role identity
-- ---------------------------------------------------------------------------------------------
local ROLE_NAME = { tank = 'Tank', healer = 'Healer', support = 'Support', damage = 'Damage' }

local ROLE_PLAY = {
    tank    = 'Stands in front, holds enemy attention and soaks hits so the party does not have to.',
    healer  = 'Keeps the party alive while still fighting, instead of standing back and only casting.',
    support = 'Strengthens the party and weakens enemies, so everyone else hits harder and lasts longer.',
    damage  = 'Deal damage while watching your target and resources.',
}

local ROLE_SCALE = {
    tank    = 'Barriers and mends scale off your Max HP and VIT, and you hold threat through Enmity rather than raw weapon damage.',
    healer  = 'Healing scales off your healing potency and Max HP, and melee or weaponskill tempo is converted into party healing.',
    support = 'Power scales with your level and support stats (potency and duration). You boost the party rather than deal damage.',
    damage  = 'Use your equipped weapon and available skills together.',
}

-- ---------------------------------------------------------------------------------------------
-- Soul header data (signature weapon + how it plays). Souls not listed fall back to their role text.
-- ---------------------------------------------------------------------------------------------
local SOULS = {
    blackbelt = {
        w = 'Hand-to-hand or bare fists',
        p = 'Switch disciplines with Footwork. Iron Palm uses critical hits, Dancing Crane uses kicks and Flowing River links three skill families.',
        scale = 'Every damaging hand-to-hand weapon skill returns 75 extra TP once. Footwear sets kick damage and delay in Crane.',
    },
    scarletweaver = {
        w = 'One-handed sword',
        p = 'Pair two elemental hits on the same foe. Use Arcane Focus to choose which fusion your next sword technique changes.',
        scale = 'Up to three fusions share the board across all targets. Sword controls can work at zero TP.',
    },
    royaltactician = {
        w = 'Any legal melee weapon',
        p = 'Bind a rescue spell before combat, lend an early ability use or suspend part of a hit with Temporal Stasis.',
        scale = 'More bindings and longer loan windows unlock as you level. Healing clears suspended damage before restoring HP.',
    },
    trickster = {
        w = 'Dagger with optional second dagger',
        p = 'Steal up to three stats and Momentum. Land dagger skills to sabotage enemy actions.',
        scale = 'Nearby allies share each stolen benefit. Grand Heist shortens the wait between sabotage triggers.',
    },
    bandit = {
        w = 'Dual daggers',
        p = 'Watch for openings on the current foe. Match an opening to a dagger skill to deepen the corresponding injury.',
        scale = 'Each of four injuries can reach rank three. Twelve ranks arm Fatal Flaw for your next attack skill.',
    },
    phantom = {
        w = 'Dagger, crossbow and bolts',
        p = 'Your crossbow fires during melee. Put ordinary bolts in Ammo. Sub can be empty or hold a status bolt.',
        scale = 'Slip strengthens after enemy hits. A real melee evade clears it and earns threat and TP at most once every two seconds.',
    },
    templar = {
        w = 'Club and shield',
        p = 'Use Consecrate or a damaging club skill to choose your sanctuary. Your shield heals a nearby ally on its own combat timer.',
        scale = 'Nearby party injuries kindle Eternal Light. It strengthens healing and reduces spell costs without being spent.',
    },
    oathbreaker = {
        w = 'Great sword with empty off hand',
        p = 'Trade armor bonuses for offense. Condemn one foe and answer its attacks with a great sword strike.',
        scale = 'Steel and Light share one accuracy check. When the enemy injures your party, Indictment adds Light to your next damaging sword action.',
    },
    commander      = { w = '12 weapon types', p = 'Weapon bonuses apply automatically. Carry a shield to boost a sword or swap it for a dagger to gain more TP per hit. Land hits to keep your party command active.',
        scale = "All 12 weapon types have an A+ skill cap. Martial Focus boosts your weapon bonuses for 3 minutes. Call to Arms lets you maintain two commands." },
    berserker      = { w = 'Dual Great Axes', p = 'Additional melee swings deal damage without granting TP. Time Savage Cleave around incoming damage and healing.',
        scale = "Extra Double Attack swings add damage without TP. Bloodlust Surge asks you to manage Savage Cleave recoil." },
    spartan        = { w = 'Polearm and shield', p = 'Build Grit through combat. Time Brace against incoming attacks and use Provoke to recover threat.',
        scale = "Spend Grit before a special attack. Entrench improves shield absorption and reduces Grit costs." },
    gladiator      = { w = 'Polearm and shield', p = 'Build Grit through combat. Time Brace against incoming attacks and use Provoke to recover threat.' },
    sensei         = { w = 'Staff', p = "Guard with a staff and draw enemies away from your allies.",
        scale = "A guard gives you five seconds to respond to that enemy. Willow Snap keeps the opening." },
    chiweaver      = { w = 'Bare fists only', p = "Fight barehanded at range and heal allies around you.",
        scale = "Healing Ripple cleanses one, two or three ailments at 25, 50 or 80 Chi." },
    bishop         = { w = 'Club and shield', p = 'Use Afflatus Solace for ranged attacks or Afflatus Misery for melee. Switch outside enmity on a shared ten-minute timer.', scale = 'Healing Magic skill, MND and Cure Potency strengthen your wards and automatic Light attacks.' },
    valkyrie       = { w = 'Polearm', p = 'Choose a Covenant and keep fighting. Press Absolve to draw ailments and bless nearby allies.', scale = 'Use Blood Offering or Soul Transfer to restore party MP. Purification releases the oldest Sin.' },
    necromancer    = { w = 'Scythe', p = 'Raise a single tank or lead a group of undead against one enemy. Give orders through the Magic menu.',
        scale = "Your lead determines the available orders. Losing the lead releases its followers." },
    crimsonduelist = { w = '1H Sword, empty off-hand', p = 'Pull with Briar Mantle. Use Malice to punish attacks on allies. Gain 1 MP every 3s engaged and 4% max MP per parry (minimum 2).',
        scale = "Each Thorn Charge boosts retaliation. Spend charges on Crimson Bloom before the next buildup." },
    aegistemplar   = { w = 'Club + Shield', p = 'Silver Aegis guardian. Intercepts damage for nearby allies and builds Zeal from blocks to power holy auras.' },
    defender       = { w = 'Club + Shield', p = 'Silver Aegis guardian. Intercepts damage for nearby allies and builds Zeal from blocks to power holy auras.',
        scale = "Build five Zeal through blocks and interceptions. Spend them on an empowered club skill, Flash or Shield Bash." },
    dreadnought    = { w = 'Scythe', p = 'Sanguine Draw raises Blood-Pool. Absorb physical hits with Dread Spikes and magic with Ashen Veil.',
        scale = "Each Blood Tithe increases the Dread Spikes barrier. Three stacks protect 40% of your Max HP." },
    adventurer     = { w = 'Dual Dagger / Sword', p = 'Wandering troubadour. Dual-wield melee that builds Cadence, follows weaponskills with Sonic strikes and hastes the party with Encore.',
        scale = "Up to five Cadence stacks increase critical rate. Spend them with a dagger or sword skill for an extra hit and Encore." },
    musician       = { w = 'Instrument + songs', p = 'Lyrical mage. Turns Threnodies, Requiems and Elegies into fast elemental nukes that can Magic Burst.',
        scale = "Offensive songs build up to three Resonance stacks. Each adds magic attack until you spend them." },
    minstrel       = { w = 'Instrument + songs', p = 'Use Dissonant Chord every 15s. Sing defensively to block incoming hits with any support job.',
        scale = "Minne improves physical protection, Paeon adds Regen and Scherzo recovers part of the damage above its threshold." },
    alphawarden    = { w = '1H Axe + Guardian Beast', p = 'Tank bonded to a guardian beast. Splits damage with your pet, mirrors heals to it, and uses reworked Ready skills for threat.',
        scale = "Keep the Guardian healthy. Check its HP and the Soul Link indicator before taking a heavy hit." },
    huntsman       = { w = 'Axe + dagger / ranged', p = 'Fight in melee beside a Tusker. Only a Saurian enables ranged attacks and party support.',
        scale = "Land four melee hits on your marked target to prepare an axe skill. Switch to a Saurian for ranged support." },
    flintlock      = { w = 'Gun', p = 'Apply Powder Mark with Quick Draw. Detonate it within 10s with a Marksmanship weapon skill.',
        scale = "Red Powder can recover HP. Ranged weapon skills spend bullets. Check the shared shot timer before marking again." },
    gambler        = { w = 'Gun', p = 'Pure support Corsair. Rolls are made safer, Lucky and XI rolls overdrive, and Quick Draw tightens party ability cooldowns.',
        scale = "Watch the roll total and Double-Up window. Lucky and XI rolls trigger Overdrive." },
    buccaneer      = { w = '1H Sword + Gun', p = 'Pure tank Corsair. Single-target pistol shots hold threat and charge Grapeshot, which Quick Draw turns into a Stoneskin barrier.',
        scale = "Pistol shots build Grapeshot. Use Quick Draw and track the remaining Salt Spray barrier." },
    vampire        = { w = 'Dagger / Throwing', p = 'Blood-dancer healer. Turns the damage you deal into party lifesteal and barriers, and detonates Finishing Moves on weaponskills. Zero MP.',
        scale = "Steps build Finishing Moves. Spend them on a weapon skill for party healing or use a Waltz for immediate help." },
    bladewheel     = { w = 'Chakram (throwing)', p = 'Ranged dancer. Throws your chakram automatically up to 20 yalms and lets Steps, Flourishes and Sambas work at range.',
        scale = "Build Finishing Moves with Steps while attacking automatically. Crimson Samba returns HP against living targets." },
    miragesentinel = { w = 'Dual Daggers', p = 'Acrobatic frontline dancer. Steps and Dagger weaponskills build Finishing Moves that Flourishes turn into barriers, with Fan Dance cutting damage.',
        scale = "Steps build Finishing Moves. Time your Flourishes against incoming attacks and check Aegis Waltz before the next hit." },
    wyvernheart    = { w = 'Polearm + Wyvern', p = 'Dragoon healer. Polearm weaponskills, Jumps and Spirit Link build Wyrmscale that fuels party heals, while your wyvern patches up whoever is lowest.',
        scale = "Only Restoring Breath spends Wyrmscale. Three stacks add Stoneskin. Wyrmblood Pulse preserves the stacks." },
    verdant        = { w = 'Club / Staff + Luopan', p = 'Nature healer. Your Luopan pulses heals, MP and Barkskin every few seconds, and weaponskills trigger an extra surge.',
        scale = "Your Luopan sustains nearby allies. Renewal heals and cleanses within 20 yalms. Canopy protects against incoming hits." },
    magus          = { w = 'Dual-wield (Sword / Club)', p = 'Blue-magic healer. Healing spells splash to the party, dual-wield hits build Azure Catalyst, and linked blades siphon HP and MP to allies.',
        scale = "The fifth hit automatically releases a Mending Wave. The party recovers HP and you regain MP." },
    azurebastion   = { w = 'Dual-wield (Sword / Club)', p = 'Monster-forged frontliner. Physical Blue Magic builds Chitin Carapace for mitigation while holding threat and weaving barriers.',
        scale = "Physical Blue Magic builds Carapace. Watch your stacks and the remaining protection on Diamond Shell." },
    kurogane       = { w = 'Dual Katanas', p = 'Shadow-clone commander. Summon up to 5 offensive shadows with Shadow Squadron: Ichi/Ni, let 2 distinct clones land hits to build Feint, then sequence varied squad commands through Feint -> Switch -> Cascade for coordinated physical bursts.',
        scale = "Use Ichi or Ni to summon clones, then alternate commands while the opening lasts." },
    kagemusha      = { w = 'Dual Katanas', p = 'Shadow tank. Broken Utsusemi shadows turn into Kawarimi Ash, which Katana weaponskills spend to restore shadows and HP.',
        scale = "Losing shadows builds Ash. Spend it on a katana skill to recover HP and restore shadows." },
    ronin          = { w = 'Great Katana', p = 'Masterless tank. Mind\'s Eye counters incoming swings, and Mushin defers part of each hit into a Stagger pool you purify with Tachi skills.',
        scale = "Stagger delays a share of incoming damage. Track the remaining payments when timing your next defense." },
    imperialarcher = { w = 'Bow + Great Katana', p = 'Skirmisher. Shoots from range when out of melee and chains Tachi and Archery weaponskills together.',
        scale = "Alternate bow and great katana skills. Drawn Oisoya primes a bow attack and Cosmic Brand primes a blade attack." },
    warlord        = { w = 'Great Katana', p = 'Battlefield supporter. Channels Ashura stacks and Onimaru skillchains into party-wide TP, HP and MP surges while sundering enemy armor.',
        scale = "Build up to three Ashura stacks for accuracy, Regain, Subtle Blow and weapon skill damage." },
    celestial      = { w = 'Staff / Club + Avatar', p = 'Summoner healer. Keep your avatar alive to sustain Sanctuary. Use Blood Pact: Ward to trigger Starlight Mend.',
        scale = "With a living avatar, Sanctuary reaches 20 yalms from you. Use Ward or an eligible staff or club skill to trigger Starlight Mend." },
    animist        = { w = 'Hand-to-Hand + Automaton', p = 'Martial automaton healer. Use Light for healing, Water for party enhancements and Dark to restore automaton MP.',
        scale = "Spend up to three Aether Cells on Overhaul. It heals allies below 85% HP and cleanses even those above it." },
    vanguard       = { w = 'Hand-to-Hand + Valoredge', p = 'Automaton tank. Your Valoredge puppet draws threat on single targets and shares damage with you through Clockwork Bulwark.',
        scale = "Maintain maneuvers on Valoredge. Hand-to-hand skills heal the automaton and give you Alloy Plating." },
    pugilist       = { w = 'Hand-to-Hand + Automaton', p = 'Tandem striker. Hand-to-hand weaponskills open a window where you and your automaton hit together.',
        scale = "Time the automaton response during the Tandem opening from your hand-to-hand skill." },
    inquisitor     = { w = 'Rune sword / Great Sword', p = 'Ward tank. Carries three runes that are never lost to your abilities, ripostes when you parry and switches between physical and elemental stances.',
        scale = "Use Iron Battuta for physical attacks and Runic Aegis for magic. Convergence combines both and heals per active rune." },
    spellblade     = { w = 'Great Sword', p = 'Elemental spellweaver. Rune Edge strikes build Conduction and MP, which prime Runic Bolt and Runic Sever for faster, cheaper, harder spells. Damage only.',
        scale = "Runic Bolt and Runic Sever spend Conduction for faster, cheaper, stronger casts." },
    lifebinder     = { w = 'Rune sword', p = 'Rune healer. Vivacious Pulse becomes a short-cooldown party heal, with runes driving Regen, Refresh, Stoneskin and cleanses.',
        scale = "Runes shape your party healing. The shared ward caps at 15% damage reduction and +35 magic evasion." },
    medic          = { w = 'Staff / Light Arts + Eos', p = 'Light Arts scholar. Calls the Eos faerie, sublimates safely, and auto-applies Accession to Cure and Regen spells.',
        scale = "Light Arts supports Eos and party recovery. Check her HP and Sublimation before spending stored MP." },
    sage           = { w = 'Staff / Dark Arts + Titania', p = 'Dark Arts scholar. Calls the Titania faerie, keeps Ebullience up and hits harder with Helix and elemental magic.',
        scale = "Dark Arts powers your black magic. Ebullience applies to black magic and Titania follows your offensive target." },
}

SOULS.gladiator = SOULS.spartan
SOULS.aegistemplar = SOULS.defender

-- A sword Dervish sends the prepared Flourish even when no pair is open.
-- Dagger clients have neither this key nor the sword menu.
local swordDervish = {
    w = 'Two curved swords',
    p = 'Use Fan Dance and land two different Steps. Your second Step prepares a defensive Flourish.',
    scale = 'Heel Stamp or Veil Turn prepares Deflecting Flourish. Silken Sway or Mirage Slide prepares Whirling Flourish.',
}
local function resolveSoul(entry, ctx)
    local d = SOULS[entry.key]
    if entry.key == 'miragesentinel' and ctx and ctx.kv and ctx.kv.prepared ~= nil then d = swordDervish end
    local role = entry.role
    local p = d and d.p or ROLE_PLAY[role]
    local scale = d and d.scale or ROLE_SCALE[role]
    return d and d.w or nil, p, scale
end

function M.soul(entry, ctx)
    local weapon, play, scale = resolveSoul(entry, ctx)
    local lines = {
        L('How It Plays', play),
        L('How It Scales', scale),
    }
    local lvl = tonumber(ctx and ctx.lvl) or 0
    if lvl > 0 and lvl < 10 then
        lines[#lines + 1] = L('Locked', 'Soul abilities unlock at level 10.', WARN)
    end
    return { weapon = weapon, lines = lines, role = ROLE_NAME[entry.role] }
end

-- ---------------------------------------------------------------------------------------------
-- Gauge / pip tooltips for all 66 wired Souls
-- ---------------------------------------------------------------------------------------------
local E = {}

E.blackbelt = {
    pips = {
        core = 'Palm spends Pressure Point on a damaging skill. Crane spends Heavy Impact on a Kick attempt. River links different skill families.',
        scale = 'A Palm opening lasts eight seconds. Follow-Through primes a Crane kick for ten seconds. River links last on the same engaged target.',
        live = function(c)
            local style = str(c.kv, 'style')
            if style == 'Dancing Crane' then return str(c.kv, 'profile') .. ' footwear sets delay to ' .. num(c.kv, 'delay') .. '.' end
            if style == 'Flowing River' then return ('Pattern %d of four. %d enhanced rounds left.'):format(num(c.kv, 'pattern'), num(c.kv, 'full')) end
            return num(c.kv, 'point') > 0 and 'Pressure Point is open.' or 'A precision critical can open Pressure Point.'
        end,
    },
    bar = {
        core = 'Bank 1,000 TP for a weapon skill. Switching disciplines preserves TP and starts a fresh attack interval.',
        scale = 'Martial Flow returns 75 extra TP once when the skill deals damage.',
        live = function(c) return ('You have %d TP.'):format(num(c.kv, 'tp')) end,
        nxt = function(c)
            if num(c.kv, 'step') == 1 then return 'Use Combo before the next round or let Third Step steady your next opening punch.' end
            if num(c.kv, 'heavy') > 0 then return 'A Kick skill can spend Heavy Impact for 20% more damage.' end
        end,
    },
}

E.scarletweaver = {
    pips = {
        core = 'Pair two spells on one target. The outlined fusion is selected. The overlapping pages dim once a fusion cannot be copied.',
        scale = 'The three slots are shared across all enemies. A fusion stays on the enemy that received it.',
        live = function(c) return ('%d of three ongoing slots occupied.'):format(num(c.kv, 'count')) end,
        nxt = function(c)
            if num(c.kv, 'count') == 3 then return 'Use Rupture to collect a remaining payout and free a slot.' end
            return 'Reverberation can copy an eligible active fusion when there is space.'
        end,
    },
    bar = {
        core = 'A landed elemental spell leaves a memory for 60 combat seconds. A second element or the same element completes the pair.',
        scale = 'Refract reserves two imprints in order. Each contributes its remaining share once.',
        live = function(c)
            local memory, second = str(c.kv, 'memory'), str(c.kv, 'memory2')
            if memory == '' then return 'This target has no remembered element.' end
            if second ~= '' then return memory .. ' first, then ' .. second .. '.' end
            return memory .. ' remains for ' .. secs(num(c.kv, 'memory_time')) .. ' of combat.'
        end,
    },
}

E.royaltactician = {
    pips = {
        core = 'Each row belongs to one ally. II means preparation clocks are paused. A plus marks a second charge. Hover for the binding names.',
        scale = 'Borrowed Time lets an eligible ability fire early. The old cooldown, new cooldown and any surcharge become the new wait.',
        live = function(c) return ('%d nearby allies tracked, including you.'):format(num(c.kv, 'count')) end,
        nxt = function(c)
            if num(c.kv, 'bind_cd') > 0 then return 'All bindings share another ' .. secs(num(c.kv, 'bind_cd')) .. ' of cooldown.' end
            return 'Prepare a response within the binding limits for your level.'
        end,
    },
    bar = {
        core = 'Stasis stores part of the damage up to a fixed HP cap. Recovery pays this balance before it raises HP.',
        scale = 'The remaining balance returns over five payments three seconds apart. These can kill. Repayment and Verdict continue while preparation clocks pause.',
        live = function(c)
            local owed = 0
            for i = 1, math.min(6, num(c.kv, 'count')) do owed = owed + num(c.kv, 'ally' .. i .. '_debt') end
            return owed > 0 and (owed .. ' HP remains across the party.') or 'No unpaid HP in range.'
        end,
    },
}

E.trickster = {
    pips = {
        core = 'Steal Strength, Protection, Precision, Fortune or Resolve. A fourth distinct theft replaces the oldest. Momentum has its own timer.',
        scale = 'One pool is divided among eligible allies. The counters show the TP, HP and MP actually shared.',
        live = function(c) return ('%d TP, %d HP and %d MP shared.'):format(num(c.kv, 'tp_shared'), num(c.kv, 'hp_shared'), num(c.kv, 'mp_shared')) end,
    },
    bar = {
        core = 'Momentum slows this enemy and grants nearby allies support Haste. A dagger skill can also plant one of two sabotage marks.',
        scale = 'A theft lasts 90 seconds and a sabotage mark lasts 120. Grand Heist cuts the delay between sabotage triggers by one quarter.',
        live = function(c) return num(c.kv, 'steal6') > 0 and 'Momentum is active.' or 'No Momentum on this foe.' end,
    },
}

E.bandit = {
    pips = {
        core = 'Rend exploits a landed enemy hit. Cheap Shot exploits a missed attack or an evade. Splinter exploits spell completion, block, guard or parry. Aggravate exploits a TP move.',
        scale = 'Distinct openings can coexist. The oldest matching one pays first. A complete miss keeps the preparation.',
        live = function(c) return num(c.kv, 'fatal_flaw') == 1 and 'Fatal Flaw is armed.' or 'Watch for the next opening on this enemy.' end,
    },
    bar = {
        core = 'Laceration, Fracture, Debilitation and Trauma each contribute up to three real ranks.',
        scale = 'No Mercy uses the combined ranks without removing them. Coup de Grace values every present injury at rank three for that calculation.',
        live = function(c) return ('%d of 12 true injury ranks.'):format(num(c.kv, 'severity')) end,
    },
}

E.phantom = {
    pips = {
        core = 'Each dagger round fires a bolt for free. Bolt weapon skills spend one ordinary bolt from Ammo. Swap coatings in Sub without losing TP.',
        scale = 'Slip builds after hits and lasts 15 seconds. A true melee evade clears all stacks and can earn TP and threat.',
        live = function(c)
            if num(c.kv, 'gear') == 0 then return 'Equip a dagger, crossbow and ordinary bolts in Ammo. Leave Sub empty or use a status bolt.' end
            return ('%s coating. Double-Cross chance %d%%.'):format(str(c.kv, 'coating'), num(c.kv, 'double_cross'))
        end,
    },
    bar = {
        core = 'Pilfer pockets a defense. Fence puts that defense into play. One trick can remain in reserve while another is active.',
        scale = 'A completed enemy spell, TP move or eligible buff opens Hot Pocket for six seconds. Pilfer inside that window to improve the trick.',
        live = function(c)
            local mug = num(c.kv, 'mug')
            if mug > 0 then return 'Mug effect lasts another ' .. secs(mug) .. '.' end
            return num(c.kv, 'hot_pocket') > 0 and 'Hot Pocket is open.' or 'Wait for a hostile action to open Hot Pocket.'
        end,
    },
}

E.templar = {
    pips = {
        core = 'Grace heals, Resolve reduces damage, Purity resists and clears ailments, and Deliverance boosts direct cures on injured allies.',
        scale = 'A buckler chooses a full pulse first, round shields transfer excess healing, kites help injured allies and towers protect after healing.',
        live = function(c)
            local shield = str(c.kv, 'shield')
            if shield == '' or shield == 'none' then return 'Equip a club and shield to resume healing.' end
            local name = str(c.kv, 'beacon_name')
            return name ~= '' and ('The next pulse is reserved for ' .. name .. '.') or 'The shield selects an injured ally within 16 yalms.'
        end,
    },
    bar = {
        core = 'Eternal Light rises from real enemy damage to nearby allies. The gauge always shows your earned amount.',
        scale = 'At 100 Light, ordinary healing gains 40% and spell costs fall by 25%. Benediction grants temporary full Light and all four sanctuaries.',
        live = function(c) return ('%d earned Light. %d effective Light.'):format(num(c.kv, 'light'), first(c.kv, 'effective_light', 'light')) end,
        nxt = function(c)
            local hold = num(c.kv, 'hold')
            if hold > 0 then return 'Natural Light starts fading in ' .. secs(hold) .. ' without fresh damage.' end
        end,
    },
}

E.oathbreaker = {
    pips = {
        core = 'An enemy you are fighting can trigger Indictment by hurting you or a nearby ally. A stronger charge survives a weaker hit.',
        scale = 'The next damaging sword action against that enemy spends the charge. Reckoning doubles its bonus. Vengeance scales it with TP.',
        live = function(c)
            local amount = num(c.kv, 'indict')
            return amount > 0 and ('A %d%% Indictment is armed.'):format(amount) or 'No stored retaliation.'
        end,
    },
    bar = {
        core = 'Indictment lasts 30 seconds on this foe. A fresh hit renews the delay. Switching targets loses the charge.',
        scale = 'Normal hits charge 100%, criticals 150%, damaging spells 175% and TP moves 200%. One action can supply only one charge.',
        live = function(c) return ('Last sword action dealt %d steel and %d Light damage.'):format(num(c.kv, 'steel'), num(c.kv, 'holy')) end,
    },
}

local warriorSkills = {
    [1] = 'Hand-to-Hand ignores some Defense with a fist weapon',
    [2] = 'Dagger earns more TP per melee hit',
    [3] = 'Sword gives melee weapon skills extra effective TP',
    [4] = 'Great Sword raises maximum melee damage',
    [5] = 'Axe increases Double Attack chance',
    [6] = 'Great Axe raises Attack',
    [7] = 'Scythe raises minimum melee damage',
    [8] = 'Polearm raises the melee hit rate cap',
    [11] = 'Club turns part of normal melee damage into magic damage',
    [12] = 'Staff boosts Skillchains you close in melee',
    [25] = 'Bow boosts shot damage',
    [26] = 'Marksmanship speeds up crossbow shots only',
}
local function masterySlot(kv, key)
    return warriorSkills[num(kv,key)] or 'no mastery'
end
local supportFamilies = { 'attack', 'ranged attack', 'magic attack', 'accuracy', 'ranged accuracy', 'magic accuracy',
    'attack speed', 'cast speed', 'TP gain', 'protection', 'debuff suppression', 'Defiance' }
local function componentNames(mask)
    local labels = {}
    for index, label in ipairs(supportFamilies) do
        if math.floor(mask / 2 ^ (index - 1)) % 2 == 1 then labels[#labels + 1] = label end
    end
    return #labels > 0 and table.concat(labels, ', ') or 'none'
end
E.commander = {
    pips={core='Issue a battlefield command. Land attacks to keep it active.',live=function(c)
        return ('Second command %ds. Main - %s. Off hand - %s. Ranged - %s. Active: %s. Suppressed: %s.'):format(
            num(c.kv,'shout2_rem'),masterySlot(c.kv,'main_skill'),masterySlot(c.kv,'sub_skill'),masterySlot(c.kv,'ranged_skill'),
            componentNames(num(c.kv,'eff')),componentNames(num(c.kv,'sup')))
    end},
    bar={core='Use Tactical Breach after opening a skillchain for an ally.',live=function(c)
        local chain = ({[0]='no eligible opening',[1]='Breach eligible',[2]='Hold eligible'})[num(c.kv,'sc')]
        return ('Shared shout %s. %s. Breach %ds. Martial Focus %ds. Call to Arms %ds. Defiance %s.'):format(
            num(c.kv,'rc')>0 and 'recovering' or 'ready',chain or 'no eligible opening',num(c.kv,'breach_rem'),
            num(c.kv,'focus_rem'),num(c.kv,'arms_rem'),num(c.kv,'defiance')>0 and 'active' or 'inactive')
    end},
}
E.berserker = {
    pips={core='Additional Double Attack swings deal damage without generating TP.',live=function(c) return ('Momentum %d. Due bonus %.1f%% (peak missing HP %.1f%%). Avatar %ds. Frenzy %ds. Pursuit %ds.'):format(num(c.kv,'momentum'),num(c.kv,'due_bonus_bp')/100,num(c.kv,'due_missing')/100,num(c.kv,'avatar_rem'),num(c.kv,'frenzy_rem'),num(c.kv,'pursuit_rem')) end},
    bar={core='Savage Cleave causes nonlethal recoil.',live=function(c) return ('Last recoil %d HP of %d. Cleave %s.'):format(num(c.kv,'recoil_actual'),num(c.kv,'recoil'),num(c.kv,'cleave_ready')>0 and 'ready' or 'recovering') end},
}
E.spartan = {
    pips={core='Equip a polearm and shield to build combat Grit.',live=function(c) return ('Physical guard %d. Magical guard %d.'):format(num(c.kv,'physical_guard'),num(c.kv,'magical_guard')) end},
    bar={core='Time Brace before a damaging spell or enemy special attack.',live=function(c) return ('Brace %s. Aspis strike %s. Aspis block %s. With Your Shield %ds. Terror %ds.'):format(num(c.kv,'brace_rem')>3 and 'perfect window' or 'normal',num(c.kv,'aspis_hit')>0 and 'armed' or 'idle',num(c.kv,'aspis_block')>0 and 'armed' or 'idle',num(c.kv,'shield_rem'),num(c.kv,'terror_rem')) end},
}
E.gladiator = E.spartan

E.sensei = {
    pips = { core = "Open with Roaring Challenge. Spend TP on Master's Rebuke to hold hate.", scale = "Roaring Challenge costs no TP and returns after 15 seconds. It also challenges nearby foes already fighting your party within eight yalms of you.", live = function(c)
            if not c.kv.opening then return end
            if num(c.kv, 'staff') == 0 then return 'Equip a staff to challenge enemies.' end
            if num(c.kv, 'holding') == 2 then
                if num(c.kv, 'blast_ready') == 1 then return 'Use Roaring Challenge now to regain hate.' end
                return "Roaring Challenge is recharging. Use Master's Rebuke at 1,000 TP."
            end
            if num(c.kv, 'holding') == 1 then return 'Your target is attacking you.' end
        end,},
    bar = { core = "Guard opens a five-second opportunity against that foe. Willow Snap keeps it. Split Reed protects against the next matching hit.", scale = "Master's Rebuke draws extra hate during a Physical or Mental Opening. A new Guard replaces the previous Opening." },
}


E.chiweaver = {
    pips = { core = "Shifting Tides cycles Equilibrium, Yin and Yang. Spend Chi with Healing Ripple.", scale = "Healing Ripple heals within 20 yalms of you. At 25, 50 or 80 Chi it can cleanse one, two or three ailments.", },
    bar = { core = "Use Lotus Palm for immediate healing. Stay within 16 yalms of your allies for weapon skill pulses.", scale = "Yin favors healing. Yang favors damage. Quiet Current costs 12 Chi to restore an ally's MP." },
}

E.valkyrie = {
    pips = {
        core = 'Pick one Covenant for nearby allies. Use it again to end it. Life spends HP for MP.',
        scale = 'Stay within 16 yalms. Excess party HP, MP and TP fill your reserves automatically.',
    },
    bar = {
        core = 'Only your actions take Sins. Absolve draws one ailment per marked ally. Mass Absolution can take several.',
        scale = 'Carry 3 Sins at level 10, 5 at 40 and 7 at 70. Duplicates share a penalty. Hover a name to see every ailment and blessing.',
        live = function(c) return ('%d of %d Sin slots used.'):format(num(c.kv, 'sins'), num(c.kv, 'families')) end,
        nxt = function(c) return 'Active Sin debuffs and Ally Blessings appear below. Purification releases the oldest Sin.' end,
    },
}

local grace = {
    core = 'Build Sacred Grace with Banish I-III, Holy, Sanctuary Pulse or a damaging Bishop club skill with a shield. Each gain refreshes 30s. Ordinary Cure leaves Grace unchanged.',
    scale = 'At 3, Curaga I-IV, Esuna or Auspice spends all stacks for 10s of party Regen within 16 yalms. Banish and Holy restore 6% Max MP (minimum 20 MP). Bishop club skills that deal damage restore 6%.',
    live = function(c)
        local n = num(c.kv, 'grace')
        local remaining = num(c.kv, 'grace_rem')
        local stance = ({ [1] = 'Solace', [2] = 'Misery' })[num(c.kv, 'solace')] or 'No stance'
        return ('%d/3 Sacred Grace%s. %s.'):format(n, remaining > 0 and ' for ' .. secs(remaining) or '', stance)
    end,
    nxt = function(c)
        local n = num(c.kv, 'grace')
        if n >= 3 then return 'Cast Curaga I-IV, Esuna or Auspice now to trigger party Regen.' end
        return ('Gain %d more. Cast Banish or Holy between heals, use Sanctuary Pulse or land a Bishop club skill.'):format(3 - n)
    end,
}
local veil = {
    core = 'Divine Veil spreads a single-target Cure to nearby allies. Erase or Esuna consumes it to cleanse nearby allies instead.',
    scale = 'The ability gives 10s of Stoneskin, 12% damage reduction and +30 magic evasion. Benediction gives 15s of Veil.',
    live = function(c) return 'Veil remaining: ' .. secs(num(c.kv, 'veil_rem')) end,
    nxt = function() return 'Cast Cure for HP or Erase or Esuna to cleanse within 16 yalms.' end,
}
local bishopWard = {
    core = 'Vigil Ward protects one ally. Chapel Ward protects the party within 16 yalms. Ordinary Cure does not create a ward.',
    scale = 'Healing Magic skill, MND and Cure Potency strengthen wards. Each absorbs up to 35% of target Max HP for up to 20 seconds.',
    live = function(c) return 'Ward remaining: ' .. secs(num(c.kv, 'ward_rem')) end,
    nxt = function() return 'Refresh protection before the next heavy hit. Check the Grace counter for your next cast.' end,
}
E.bishop = { pips = grace, bar = grace }

E.necromancer = {
    pips = {
        core  = 'Choose a lead before battle. Wight, Bhoot, Vampire and Dullahan tank alone. Lich, Gravehound, Draugar and Corse can lead a Legion.',
        scale = 'Muster Dead opens the follower list outside battle. Bind one different undead at level 20 and a second at 40. Each member deals less damage in a group.',
        live  = function(c)
            if num(c.kv, 'thrall_id') <= 0 then return 'Raise Wight to tank or Lich to fight behind another tank.' end
            if str(c.kv, 'orders') == 'muster' then return 'Bind a follower or cast Muster Dead again to return to commands.' end
            if str(c.kv, 'sq') ~= '' then return 'LIC is Lich, COR is Corse, HND is Gravehound and DRA is Draugar. Each number shows that follower’s HP.' end
            return 'The Magic menu shows the commands for your lead.'
        end,
        nxt   = function(c)
            if str(c.kv, 'orders') == 'manual' then return 'Cast Grave Orders to resume Assist.' end
            if str(c.kv, 'sq') ~= '' then return 'Use Legion Assault on the lead’s enemy when your followers are in range.' end
            return 'Assist follows your battle target. Heel recalls your undead and switches to Manual.'
        end,
    },
    bar = {
        core  = 'Tracks lead HP. A Lich or Corse also shows MP. Reanimate can restore a naturally fallen lead.',
        scale = 'Only the lead grants commands. Losing the lead releases every follower.',
        live  = function(c)
            if num(c.kv, 'thrall_id') <= 0 then return 'No undead lead is active.' end
            return ('Lead HP is %d%%.'):format(num(c.kv, 'thrall_hpp'))
        end,
        nxt   = function(c)
            if num(c.kv, 'reanimate_ready') > 0 then return 'Cast Reanimate before the timer runs out.' end
            if num(c.kv, 'thrall_id') <= 0 then return 'Use a Raise spell before the pull.' end
            return 'Use a scythe weapon skill or Life Funnel to sustain your lead. Replace fallen followers between fights.'
        end,
    },
}

E.crimsonduelist = {
    pips = {
        core  = 'Parry or cast an enfeeble during Crimson Flow for 1 Thorn Charge. Breaking Roseguard or Stoneskin grants 2. Each adds 5% retaliation damage, up to 5. Spend them on Crimson Bloom at Lv. 40 to build Thorn Ward.',
        scale = 'No cures or Regen. Sword and empty off hand. Gain 1 MP every 3s while engaged. Crimson Riposte counters, builds threat and restores 4% max MP per parry (minimum 2).',
        live  = function(c)
            local h = math.floor(num(c.kv, 'hexes'))
            local f = num(c.kv, 'fencer') > 0
            if not f then return 'Equip a 1H Sword with an empty off-hand to activate Crimson Fencer Mastery.' end
            return ('%d/5 enfeebles on target: target deals -%d%% damage and you gain +%d%% bonus Parry Rate.'):format(h, h * 5, h * 3)
        end,
        nxt   = function(c)
            if num(c.kv, 'fencer') <= 0 then return 'Unequip your off-hand and wield a 1H Sword.' end
            local h = math.floor(num(c.kv, 'hexes'))
            if h < 5 then return ('Land %d more enfeeble(s) (or press Hex Volley) to reach the -25%% damage cap.'):format(5 - h) end
            return 'Target is fully hexed (-25% damage dealt). Use Roseguard on the attacker before heavy hits.'
        end,
    },
    bar = {
        core  = 'Tracks Crimson Flow (one instant, free hex within 6s of a damaging sword technique), Crimson Fleche (+35% Parry window), or your remaining Roseguard, Thorn Ward or Stoneskin barrier.',
        scale = 'Thorncall reclaims hate. Briar Stitch extends your hexes. Twist the Thorn strengthens penalties once. Rosewall and Iron Rose share the 25% max HP Thorn Ward cap.',
        live  = function(c)
            local fl = num(c.kv, 'flow_rem')
            if fl > 0 then return ('Crimson Flow active for %s: your next Thorn spell is instant and costs 0 MP!'):format(secs(fl)) end
            local fc = num(c.kv, 'fleche_rem')
            if fc > 0 then return ('Crimson Fleche active for %s (+35%% Parry Rate; next WS/Enfeeble raises a full Stoneskin).'):format(secs(fc)) end
            if num(c.kv, 'rose') + num(c.kv, 'ward') > 0 then
                return ('Roseguard %d / Thorn Ward %d / Stoneskin %d'):format(num(c.kv, 'rose'), num(c.kv, 'ward'), num(c.kv, 'stoneskin'))
            end
            local ss = math.floor(num(c.kv, 'stoneskin'))
            if ss > 0 then return ('Stoneskin barrier absorbing up to %d damage.'):format(ss) end
            return 'No active Crimson Flow or Stoneskin barrier.'
        end,
        nxt   = function(c)
            if num(c.kv, 'flow_rem') > 0 then return 'Target a foe with any Thorn spell now for an instant 0-MP cast.' end
            return 'Land a Sword weaponskill to trigger Crimson Flow, or press Crimson Fleche.'
        end,
    },
}

E.aegistemplar = {
    pips = {
        core  = 'Blocks, Divine Intercept and Dawn Toll build Zeal. Judgment Gavel grants three. Five Zeal empowers the next successful club skill, Flash, Shield Bash or Judgment Gavel.',
        scale = 'Dawn Toll grants two Zeal at 2000 TP. At five Zeal, The Last Amen releases a stronger Holy Nova.',
        live  = function(c)
            local remaining = num(c.kv, 'debt_rem')
            if remaining > 0 then return ('Debt Repaid has a third hit for %s.'):format(secs(remaining)) end
            return ('%d/5 Zeal.'):format(num(c.kv, 'zeal'))
        end,
        nxt   = function(c)
            local z = num(c.kv, 'zeal')
            if z >= 5 then return 'Use Flash for Holy Nova or Sanctuary Bell at level 60 to heal and guard nearby allies.' end
            return ('%d more Zeal to reach Holy Nova.'):format(5 - z)
        end,
    },
    bar = {
        core  = 'Keep a club and shield equipped. Stay above 35% HP and within 10 yalms to intercept damage for allies.',
        scale = 'Vow of Shelter doubles the next interception for one ally. Beacon of Dawn takes hate and heals the nearby ally under attack.',
        live  = function(c)
            local cr = num(c.kv, 'consec_rem')
            if cr > 0 then return ('Aegis Consecration active for %s. Vesper Seal can guard the party.'):format(secs(cr)) end
            local rr = num(c.kv, 'retrib_rem')
            if rr > 0 then return ('Holy Retribution protects allies for %s.'):format(secs(rr)) end
            local zr = num(c.kv, 'zeal_rem')
            if zr > 0 then return ('Zeal lasts %s.'):format(secs(zr)) end
            return 'No active Consecration or Retribution window.'
        end,
        nxt = function() return 'Use Aegis Consecration before party damage. Follow an interception with Debt Repaid.' end,
    },
}
E.defender = E.aegistemplar


E.dreadnought = {
    pips = {
        core  = 'Grave Call, Crimson Harvest and Abyssal Cleave build Blood Tithe. Spend it on Dread Spikes or protect your party with Black Citadel.',
        scale = 'Scythe attacks spend Blood Reap for extra healing. Blood Covenant trades HP for a barrier and keeps Blood Reap ready.',
        live  = function(c)
            local t = math.floor(num(c.kv, 'tithe'))
            local reap = num(c.kv, 'reap_rem')
            local s = ('%d/3 Blood Tithe: Dread Spikes will shield %d%% of your Max HP.'):format(t, 25 + 5 * t)
            if reap > 0 then s = s .. (' Blood Reap is active for %s.'):format(secs(reap)) end
            return s
        end,
        nxt   = function(c)
            local t = math.floor(num(c.kv, 'tithe'))
            if t >= 3 then return 'Cast Dread Spikes for a full barrier or land Red Reckoning at level 75 for a barrier and Blood-Pool.' end
            return ('Gain %d more Blood Tithe. Crimson Harvest adds two at 2000 TP.'):format(3 - t)
        end,
    },
    bar = {
        core  = 'Tracks magic protection from Ashen Veil, physical protection from Dread Spikes and other defensive timers.',
        scale = 'Shields and drains scale off your Max HP and VIT, and each physical hit absorbed by Dread Spikes adds volatile threat.',
        live  = function(c)
            local veil = num(c.kv, 'veil_hp')
            if veil > 0 then
                return ('Ashen Veil absorbs %d magic damage for %s. Dread Spikes has %d HP.'):format(veil, secs(num(c.kv, 'veil_rem')), num(c.kv, 'spikes_hp'))
            end
            local spite = num(c.kv, 'spite_rem')
            if spite > 0 then
                return ('Spiteful Reaping ready for %s. Stored %d damage.'):format(secs(spite), num(c.kv, 'spite_hp'))
            end
            local sp = math.floor(num(c.kv, 'spikes_hp'))
            if sp > 0 then return ('Dread Spikes has %d HP of physical absorption remaining.'):format(sp) end
            local b = math.max(num(c.kv, 'bastion_rem'), num(c.kv, 'carapace_rem'))
            if b > 0 then return ('Defensive ward active for %s.'):format(secs(b)) end
            local r = num(c.kv, 'reap_rem')
            if r > 0 then return ('Blood Reap window open for %s: land a Scythe weaponskill for bonus drain healing.'):format(secs(r)) end
            return 'No active Dread Spikes shield.'
        end,
        nxt   = function(c)
            if num(c.kv, 'spite_rem') > 0 then return 'Land Spiteful Reaping before the counter expires.' end
            if num(c.kv, 'spikes_hp') <= 0 then return 'Raise Dread Spikes, or use Blood Covenant if healthy.' end
            return 'Use Scythe weaponskills while Blood Reap is active to refill your HP.'
        end,
    },
}

local BST_BEAST_INFO = {
    [1] = 'CourierCarrie (Armored Crab)',
    [2] = 'PanzerGalahad (Rhinoceros Beetle)',
    [3] = 'CrudeRaphie (Plated Tortoise)',
    [4] = 'SaberSiravarde (Sabertooth Tiger)',
}

E.alphawarden = {
    pips = {
        core  = 'Build: summon one of your 4 whitelisted Guardian Beasts (zero jug items consumed) and wield a 1H Axe. Spend: Symbiotic Soul-Link splits 50% of all damage you take onto your beast (mitigated by its -30% DT), and 100% of pet threat funnels onto you.',
        scale = 'Soul-Link stays active as long as your Guardian Beast is at 15% HP or higher. Cures and Regen on you mirror 60% (+100% overheal) to your beast.',
        live  = function(c)
            local idx = math.max(1, math.min(4, math.floor(first(c.kv, 'beast_idx') > 0 and first(c.kv, 'beast_idx') or 1)))
            local alive = num(c.kv, 'pet_alive') > 0
            local link = num(c.kv, 'soullink') > 0
            if not alive then return ('Selected Guardian #%d: %s (currently unsummoned).'):format(idx, BST_BEAST_INFO[idx]) end
            return ('%s active. Symbiotic Soul-Link (50%% damage split): %s.'):format(
                BST_BEAST_INFO[idx], link and 'ONLINE' or 'PAUSED (pet below 15% HP)')
        end,
        nxt   = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'Press Call Beast or Bestial Loyalty to summon your Guardian Beast.' end
            if num(c.kv, 'soullink') <= 0 then return 'Use Reward or land a 1H Axe weaponskill (heals pet 15-25%) to bring your pet above 15% HP.' end
            return 'Weave 1H Axe weaponskills and Ready skills (funnel threat + grant you +100 TP).'
        end,
    },
    bar = {
        core  = 'Tracks your Guardian Beast\'s HP%. 1H Axe weaponskills heal your beast for 15-25% Max HP, and Reward / Soul Bond keep it healthy.',
        scale = 'Your Guardian Beast spawns at 100% of your level with +14-26% Max HP, -30% damage taken and 100% immunity to mob AoE/conal collateral.',
        live  = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'No Guardian Beast active.' end
            return ('Guardian Beast is at %d%% HP.'):format(math.floor(num(c.kv, 'pet_hpp')))
        end,
        nxt   = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'Summon your Guardian Beast to enable 50% Soul-Link mitigation.' end
            return 'Keep your beast above 15% HP so Symbiotic Soul-Link never drops.'
        end,
    },
}

E.adventurer = {
    pips = {
        core  = 'Build: dual-wield Dagger or Sword melee hits build Adventurer\'s Cadence (up to 5 stacks, +2% Crit Rate per stack). Spend: any Dagger or Sword weaponskill consumes all Cadence for a bonus Light/Sonic strike and grants Troubadour\'s Encore (+15% Haste, +10% Crit, +12% WSD).',
        scale = 'Sonic follow-up damage and Lunge & Flourish scale with your CHR, DEX and up to 4 active buff songs (+8-10% per song).',
        live  = function(c)
            local cad = math.floor(num(c.kv, 'cadence'))
            local songs = math.floor(num(c.kv, 'songs'))
            return ('%d/5 Cadence (+%d%% Crit Rate) with %d active buff %s (+%d%% Sonic bonus).'):format(
                cad, cad * 2, songs, plural(songs, 'song', 'songs'), songs * 8)
        end,
        nxt   = function(c)
            local cad = math.floor(num(c.kv, 'cadence'))
            if cad >= 5 then return 'Cadence is full! Fire a Dagger or Sword weaponskill to detonate Sonic damage and trigger Encore.' end
            return ('Land %d more melee hit(s) to reach 5 Cadence.'):format(5 - cad)
        end,
    },
    bar = {
        core  = "A Cadence spend grants 12s of Encore (+15% Haste). Troubadour's Encore grants 15s (+20% Haste) and five Cadence for 25s.",
        scale = 'Keeps your melee tempo fast so you rebuild 5 Cadence before the next weaponskill.',
        live  = function(c)
            local e = num(c.kv, 'encore_rem')
            if e > 0 then return ('Encore is active for %s.'):format(secs(e)) end
            local r = num(c.kv, 'cadence_rem')
            if r > 0 then return ('Cadence stacks last %s.'):format(secs(r)) end
            return 'No active Encore or Cadence timer.'
        end,
        nxt   = function(c)
            if num(c.kv, 'encore_rem') > 0 then return 'Keep swinging during Encore to rapidly refill Cadence.' end
            return 'Spend Cadence with a Dagger/Sword weaponskill or press Troubadour\'s Encore.'
        end,
    },
}

E.musician = {
    pips = {
        core  = 'Build: casting Threnodies, Requiems and Elegies deals direct elemental magic damage (capable of Magic Bursting) and builds Musician\'s Resonance (up to 3 stacks, +5 MAB per stack). Spend: Grand Finale consumes Resonance for heavy nuke damage.',
        scale = 'Song nukes scale with your Level, CHR, Singing + Instrument skill and Magic Attack Bonus, and songs cannot be interrupted by melee hits.',
        live  = function(c)
            local r = math.floor(num(c.kv, 'resonance'))
            return ('%d/3 Resonance (+%d Magic Attack Bonus).'):format(r, r * 5)
        end,
        nxt   = function(c)
            local r = math.floor(num(c.kv, 'resonance'))
            if r >= 3 then return 'Resonance is full! Cast Grand Finale or Magic Burst an elemental Threnody.' end
            return ('Cast %d more offensive song(s) (Threnody/Requiem/Elegy) to reach 3 Resonance.'):format(3 - r)
        end,
    },
    bar = {
        core  = 'Lyrical Overdrive boosts your song nuke damage by +30% and Magic Burst multiplier by +25%.',
        scale = 'Works alongside your 3 Resonance stacks for peak Magic Burst windows.',
        live  = function(c)
            local o = num(c.kv, 'overdrive_rem')
            if o > 0 then return ('Lyrical Overdrive active for %s (+30%% song damage, +25%% Magic Burst bonus)!'):format(secs(o)) end
            local r = num(c.kv, 'resonance_rem')
            if r > 0 then return ('Resonance stacks last %s.'):format(secs(r)) end
            return 'Lyrical Overdrive is currently idle.'
        end,
        nxt   = function(c)
            if num(c.kv, 'overdrive_rem') > 0 then return 'Chain elemental Threnodies and Grand Finale while Overdrive is active.' end
            return 'Activate Lyrical Overdrive when a Skillchain Magic Burst window opens.'
        end,
    },
}

local resonanceTips = {
    pips = {
        core  = 'Notes last up to 90s and each blocks one physical hit. Sing Minne for three Notes, Paeon for two or Mambo for four. Songs refill up to their limit.',
        scale = 'All ranks share each song family’s refill timer. Keep Dissonant Chord on its 15s rhythm. Support jobs are optional.',
        live  = function(c)
            local v = c.kv
            if num(v, 'shadows') > 0 then return 'Utsusemi is active. Notes cannot refill until the shadows are gone.' end
            local mambo = num(v, 'mambo') > 0 and secs(num(v, 'mam_cd')) or 'Lv. 13'
            return ('%d/4 Notes. Refill timers for Minne %s, Paeon %s, Mambo %s.'):format(
                num(v, 'notes'), secs(num(v, 'min_cd')), secs(num(v, 'pae_cd')), mambo)
        end,
        nxt   = function(c)
            if num(c.kv, 'shadows') > 0 then return 'Keep Dissonant Chord on schedule.' end
            if num(c.kv, 'notes') <= 1 then return 'Prepare a refill. Paeon is the fastest cast.' end
            return 'Start a refill as you approach the last Note. Save Iron Aria for bursts.'
        end,
    },
    bar = {
        core  = 'Captive Audience softens physical hits for six seconds after your last Note breaks. Refilling Notes ends it.',
        scale = 'Iron Aria reduces physical and magical damage and reflects Light damage on hits that get through.',
        live  = function(c)
            return ('Captive Audience %s. Iron Aria %s.'):format(secs(num(c.kv, 'guard_rem')), secs(num(c.kv, 'iron_aria_rem')))
        end,
        nxt   = function(c)
            if num(c.kv, 'guard_rem') > 0 then return 'Use this window to finish a defensive song.' end
            return 'Use Iron Aria before a flurry or a heavy spell.'
        end,
    },
}

E.minstrel = {
    pips = {
        core  = 'Build: maintain Minne (-6% extra Physical Damage Taken), Paeon (+3/5/8/12 extra Regen) and Scherzo (returns 45% of only the damage above 35% Max HP) without needing to spam-recast buff songs. Spend: cast Lullaby, Elegy, Requiem and Finale for heavy pre-nerf tank threat.',
        scale = 'Defensive song auras stay active as long as the buff song is on you, leaving your cast bar free for high-enmity offensive songs and Dissonant Chord.',
        live  = function(c)
            local m = num(c.kv, 'minne') > 0
            local p = num(c.kv, 'paeon') > 0
            local s = num(c.kv, 'scherzo') > 0
            local h = (m and 1 or 0) + (p and 1 or 0) + (s and 1 or 0)
            return ('%d/3 tank hymns active: Minne=%s, Paeon=%s, Scherzo=%s.'):format(
                h, m and 'ON (-6% PDT)' or 'off', p and 'ON (+Regen)' or 'off', s and 'ON (anti-tankbuster)' or 'off')
        end,
        nxt   = function(c)
            if num(c.kv, 'minne') <= 0 then return 'Sing Knight\'s Minne for -6% bonus Physical Damage Taken.' end
            if num(c.kv, 'paeon') <= 0 then return 'Sing Army\'s Paeon for bonus passive Regen.' end
            if num(c.kv, 'scherzo') <= 0 then return 'Sing Sentinel\'s Scherzo when available to cushion tankbusters.' end
            return 'All 3 defensive hymns active — hold hate with Lullaby, Elegy and Requiem.'
        end,
    },
    bar = {
        core  = 'Iron Aria wraps you in a sonic ward that reduces damage taken and reflects Light damage + threat back at every attacker.',
        scale = 'Reflected damage scales with your VIT and CHR.',
        live  = function(c)
            local a = num(c.kv, 'iron_aria_rem')
            if a > 0 then return ('Iron Aria is reflecting Light damage and threat for %s.'):format(secs(a)) end
            return 'Iron Aria is not currently active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'iron_aria_rem') > 0 then return 'Stay in front while attackers take reflected Light damage.' end
            return 'Press Iron Aria before a multi-hit flurry or tankbuster.'
        end,
    },
}

local function fangboundPet(c)
    local id = math.floor(num(c.kv, 'pet_id'))
    return id >= 1 and id <= 4 and id or 0
end

E.huntsman = {
    pips = {
        core  = "Hunter's Mark tracks one foe. Land four melee hits with axe and dagger, then land an axe weapon skill to guard its next damaging TP move.",
        scale = "Hunter's Whistle switches automatic TP moves between Focus and Sweep. Sweep hits nearby foes fighting your party within 5 yalms of the beast.",
        live  = function(c)
            local pid = fangboundPet(c)
            if pid == 0 then return "No beast summoned. Last Trail gives you your fallen beast's enmity." end
            if pid == 3 then return 'Cehuetzi at 75. Polar Roar draws hate, Brain Freeze lowers accuracy and Glacial Tomb slows. Last Trail passes hate to you on death.' end
            if pid == 4 then return 'Gabbrath at 75. Searing Serration lowers defense, Tyrannical Blow hits hard and Pyroclastic Surge lowers evasion. Last Trail passes hate to you on death.' end
            local role = (pid == 1 or pid == 3) and 'Tusker holds hate. Stay in melee.' or 'Saurian boosts nearby allies. Use bow or crossbow.'
            return role .. ' Last Trail passes its hate to you if it falls.'
        end,
        nxt   = function(c)
            local pid = fangboundPet(c)
            if pid == 2 or pid == 4 then return 'Use Pack Supper or Pack Lunch for extra healing.' end
            if num(c.kv, 'ward') == 1 then return 'Read the Quarry reduces damage to you and your Tusker by 40% on the next TP move from your mark.' end
            if num(c.kv, 'read') >= 4 then return 'Land an axe weapon skill on your mark to prepare Read the Quarry.' end
            if pid == 0 then return 'Call Wild Raaz or Cehuetzi when ready. Use Field Dressing and Trail Ration while waiting.' end
            return "Use Hunter's Mark, then stay on your quarry. Tusk Escort reinforces hate and Trail Ration heals your Tusker."
        end,
    },
    bar = {
        core  = 'Watch beast HP. Land techniques to heal your beast and grant it TP.',
        scale = 'Cures on you also help your Tusker. Cover Trail sends half the hate from an ally\'s next eligible cure to your Tusker. It covers all of Curaga.',
        live  = function(c)
            if fangboundPet(c) == 0 then
                local status = {}
                if num(c.kv, 'instinct') == 1 then status[#status+1] = 'Survival Instinct' end
                if num(c.kv, 'stand') == 1 then status[#status+1] = 'Last Stand' end
                if num(c.kv, 'dodges') > 0 then status[#status+1] = ('Reflexes x%d'):format(num(c.kv, 'dodges')) end
                if #status == 0 then return 'No companion out.' end
                return 'No companion out. ' .. table.concat(status, ', ')
            end
            return ('Companion is at %d%% HP.'):format(math.floor(num(c.kv, 'pet_hpp')))
        end,
        nxt   = function(c)
            if fangboundPet(c) == 0 then return 'Summon a Tusker when ready. Until then, axe skills can heal, shield and cleanse you.' end
            return 'Use Rimetusk Gore with a Tusker or Saurian Rend with a Saurian.'
        end,
    },
}

E.ronin = {
    pips = {
        core  = 'Build: Third Eye and Meditate charge Mind\'s Eye. Spend: each charge counters one melee swing or single-target enemy skill, gaining TP and heavy Enmity.',
        scale = 'You hold threat through counters and Enmity, not weapon damage. Needs a Great Katana equipped.',
        live  = function(c)
            local m = math.floor(num(c.kv, 'minds_eye'))
            if m <= 0 then return 'No Mind\'s Eye charges. Use Third Eye.' end
            return ('%d %s ready: the next %d %s will be countered.'):format(m, plural(m, 'charge', 'charges'), m, plural(m, 'attack', 'attacks'))
        end,
        nxt   = function(c)
            local m = math.floor(num(c.kv, 'minds_eye'))
            if m >= 3 then return 'Mind\'s Eye is full.' end
            return ('Third Eye or Meditate can add %d more %s.'):format(3 - m, plural(3 - m, 'charge', 'charges'))
        end,
    },
    bar = {
        core  = 'Mushin defers part of every hit you take into a Stagger pool that bleeds over time. Tachi weaponskills, Blade Bash and Meditate purify it.',
        scale = 'The pool is a share of the damage you are hit for, so tougher hits defer more. Purifying removes it before it lands.',
        live  = function(c)
            local pool = math.floor(num(c.kv, 'stagger_pool'))
            local ticks = math.floor(num(c.kv, 'stagger_ticks'))
            if pool <= 0 then return 'Steady: no damage is being deferred.' end
            return ('%d damage is deferred and will land over %d %s.'):format(pool, ticks, plural(ticks, 'tick', 'ticks'))
        end,
        nxt   = function(c)
            if num(c.kv, 'stagger_pool') > 0 then return 'Use a Tachi weaponskill, Blade Bash or Meditate to purify it.' end
            return 'Nothing to purify.'
        end,
    },
}

E.imperialarcher = {
    pips = {
        core  = 'Build: Tachi weaponskills grant Drawn Oisoya (empowers your next Archery weaponskill and refunds +125 TP); Archery weaponskills grant Cosmic Brand (empowers your next Tachi weaponskill and Skillchain damage); Oisoya Shot primes both at once.',
        scale = 'Raises Archery to A+ rank and spends arrows only on bow weapon skills, auto-shoots with your Bow up to 20y outside melee range, and removes point-blank Bow penalties.',
        live  = function(c)
            local o = num(c.kv, 'oisoya_rem')
            local b = num(c.kv, 'cosmic_rem')
            if o > 0 and b > 0 then return ('Both Drawn Oisoya (%s) and Cosmic Brand (%s) are primed!'):format(secs(o), secs(b)) end
            if o > 0 then return ('Drawn Oisoya primed for %s: your next Archery weaponskill hits harder and refunds +125 TP.'):format(secs(o)) end
            if b > 0 then return ('Cosmic Brand primed for %s: your next Tachi weaponskill and Skillchain hit harder.'):format(secs(b)) end
            return 'Neither Drawn Oisoya nor Cosmic Brand is currently primed.'
        end,
        nxt   = function(c)
            if num(c.kv, 'oisoya_rem') > 0 then return 'Fire an Archery weaponskill (Sidewinder, Arching Arrow, Namas Arrow) to cash in Drawn Oisoya.' end
            if num(c.kv, 'cosmic_rem') > 0 then return 'Land a Tachi weaponskill to cash in Cosmic Brand.' end
            return 'Use Oisoya Shot (25s CD) or land a Tachi/Archery weaponskill to start the chain.'
        end,
    },
    bar = {
        core  = 'Tracks the remaining window on Drawn Oisoya (15s), Cosmic Brand (15s) or Hasso.',
        scale = 'Alternating Tachi <-> Archery weaponskills keeps both buffs rolling and chains self-Skillchains with Konzen-ittai and Oisoya Shot.',
        live  = function(c)
            local o = num(c.kv, 'oisoya_rem')
            local b = num(c.kv, 'cosmic_rem')
            if o >= b and o > 0 then return ('Drawn Oisoya window open for %s.'):format(secs(o)) end
            if b > 0 then return ('Cosmic Brand window open for %s.'):format(secs(b)) end
            local h = num(c.kv, 'hasso_rem')
            if h > 0 then return ('Hasso active for %s (works with both Bow and Great Katana).'):format(secs(h)) end
            return 'No active Oisoya or Cosmic Brand timer.'
        end,
        nxt   = function()
            return 'Keep Hasso up and alternate Blade and Bow weaponskills.'
        end,
    },
}

E.warlord = {
    pips = {
        core  = 'Build: Tachi weaponskills, Onimaru Tithe and Meikyo Shisui build Ashura\'s Edge (up to 3 stacks, 20s). Spend: Ashura\'s Edge radiates a 15y party aura (+10/16/24% Subtle Blow, +6/10/15% WSD, +8/14/20 Acc/MAcc, +8/12/16 Regain), and at 3 stacks your swings restore +15 HP & +5 MP to the party.',
        scale = 'Closing a Skillchain triggers Onimaru Blood-Quench (+20-35% SC damage and restores 10% Max HP, 8% Max MP & +250 TP to the party within 15y).',
        live  = function(c)
            local a = math.floor(num(c.kv, 'ashura'))
            if a <= 0 then return 'No Ashura\'s Edge stacks. Use a Tachi weaponskill or Onimaru Tithe.' end
            local sb = (a == 3 and 24) or (a == 2 and 16) or 10
            local wsd = (a == 3 and 15) or (a == 2 and 10) or 6
            return ('%d/3 Ashura\'s Edge: party gains +%d%% Subtle Blow and +%d%% WSD.%s'):format(
                a, sb, wsd, a >= 3 and ' Melee swings are siphoning HP & MP to the party!' or '')
        end,
        nxt   = function(c)
            local a = math.floor(num(c.kv, 'ashura'))
            if a >= 3 then return 'Ashura\'s Edge is maxed! Keep swinging and close Skillchains for Onimaru Blood-Quench.' end
            return ('%d more stack(s) unlocks the 3-stack party HP/MP siphon.'):format(3 - a)
        end,
    },
    bar = {
        core  = 'Hagakure (20s CD) sheathes your blade into Noto stance (15s), turning your next Tachi into an Iaijutsu Draw-Slash (+35-100% Crit, +250-600 TP Bonus, Save TP, Chainbound) that sunders enemy armor (-15% DEF, -10% MDEF, -25 EVA).',
        scale = 'Onimaru Tithe (25s CD) surges the party with +350 TP, +12% WSD and +15% Lifesteal while filling Ashura\'s Edge to 3.',
        live  = function(c)
            local n = num(c.kv, 'noto_rem')
            if n > 0 then return ('Noto Iaijutsu stance primed for %s: your next Tachi will Draw-Slash and sunder armor!'):format(secs(n)) end
            local a = num(c.kv, 'ashura_rem')
            if a > 0 then return ('Ashura\'s Edge party aura lasts %s.'):format(secs(a)) end
            return 'Noto and Ashura\'s Edge are currently idle.'
        end,
        nxt   = function(c)
            if num(c.kv, 'noto_rem') > 0 then return 'Unleash a Tachi weaponskill now to trigger the Iaijutsu Draw-Slash.' end
            return 'Press Hagakure (20s CD) before your next Tachi, or Onimaru Tithe to surge party TP.'
        end,
    },
}

E.kurogane = {
    pips = {
        core  = 'Shinobi — Shadow Commander. Cast Shadow Squadron: Ichi (Lv10, 2 clones) or Ni (Lv30, 3 clones) while engaged to field up to 5 offensive shadows (25-30s lifetime, up to 170 HP at Lv75).',
        scale = '2 distinct living clones landing real hits within 6s build Feint Ready (20s). Sequence different squad commands (False Assault, Mirror Step, Crosscut, Shadow Pin, Thunder Relay, Final Mirage, Shadow Legion, Phantom Assault) through Feint -> Switch -> Cascade.',
        live  = function(c)
            local n   = math.floor(num(c.kv, 'clones'))
            local eng = math.floor(num(c.kv, 'engaged'))
            local ph  = math.floor(num(c.kv, 'phase'))
            local pr  = math.ceil(num(c.kv, 'phase_rem'))
            local fh  = math.floor(num(c.kv, 'feint_hits'))
            local op  = math.ceil(num(c.kv, 'opening_rem'))
            local lc  = type(c.kv.last_cmd) == 'string' and c.kv.last_cmd or ''
            local phaseNames = { [0] = 'Building (' .. fh .. '/2 hits)', [1] = 'Feint Ready (' .. pr .. 's)', [2] = 'Switch Ready (' .. pr .. 's)', [3] = 'Cascade Ready (' .. pr .. 's)' }
            local phStr = phaseNames[ph] or 'Building'
            if lc ~= '' and ph >= 2 then phStr = phStr .. ' [avoid repeating ' .. lc .. ']' end
            if op > 0 then phStr = phStr .. ' | Opening ' .. op .. 's' end
            return ('%d/5 Shadows (%d engaged) | Phase: %s'):format(n, eng, phStr)
        end,
        nxt   = function(c)
            local n  = math.floor(num(c.kv, 'clones'))
            local ph = math.floor(num(c.kv, 'phase'))
            local lc = type(c.kv.last_cmd) == 'string' and c.kv.last_cmd or ''
            if n == 0 then return 'Engage your target and cast Shadow Squadron: Ichi (or Ni at Lv30) to summon clones.' end
            if ph == 3 then
                return lc ~= '' and ('Cascade Ready! Use any squad command other than %s (or Final Mirage at Lv70) to unleash Cascade!'):format(lc)
                    or 'Cascade Ready! Execute a qualifying squad command for a coordinated Cascade strike!'
            end
            if ph == 2 then
                return lc ~= '' and ('Switch Ready! Use a different squad command than %s to advance to Cascade Ready.'):format(lc)
                    or 'Switch Ready! Use a different squad command to advance to Cascade Ready.'
            end
            if ph == 1 then return 'Feint Ready! Cast False Assault, Mirror Step, Crosscut, or another squad command to advance to Switch.' end
            if n < 2 then return 'Summon at least 2 clones so two distinct shadows can land hits within 6s to build Feint.' end
            return 'Let 2 distinct living clones land hits within 6s to build Feint Ready.'
        end,
    },
    bar = {
        core  = 'Displays time remaining on your active tactical phase (Feint / Switch / Cascade, 20s window), or Phantom Assault (8s) / oldest shadow expiry when building.',
        scale = 'Shadow Pin (Lv30) extends active phase time by +4s (cap 20s). Phase resets on target change, disengage, death, zoning, Soul change, or loss of all clones.',
        live  = function(c)
            local ph = math.floor(num(c.kv, 'phase'))
            local pr = num(c.kv, 'phase_rem')
            if ph == 3 and pr > 0 then return ('Cascade Ready for %s: next different command triggers Cascade strike!'):format(secs(pr)) end
            if ph == 2 and pr > 0 then return ('Switch Ready for %s: use a different command to unlock Cascade.'):format(secs(pr)) end
            if ph == 1 and pr > 0 then return ('Feint Ready for %s: use any squad command to advance to Switch.'):format(secs(pr)) end
            local pa = num(c.kv, 'phantom_rem')
            if pa > 0 then return ('Phantom Assault active for %s: living shadows strike 33%% faster.'):format(secs(pa)) end
            local ex = num(c.kv, 'clone_exp')
            if ex > 0 then return ('Building Feint (%d/2 hits). Next shadow expires in %s.'):format(math.floor(num(c.kv, 'feint_hits')), secs(ex)) end
            return 'No active shadows.'
        end,
        nxt   = function(c)
            local ph = math.floor(num(c.kv, 'phase'))
            if ph == 3 then return 'Trigger Cascade before the phase timer expires!' end
            if ph == 2 then return 'Use a different squad command before Switch expires.' end
            if ph == 1 then return 'Use False Assault to set Opening or Crosscut/Mirror Step to advance to Switch.' end
            if num(c.kv, 'clone_exp') > 0 and num(c.kv, 'clone_exp') <= 6 then return 'Refresh Shadow Squadron to keep clone uptime steady.' end
            return 'Summon shadows with Shadow Squadron: Ichi/Ni while engaged.'
        end,
    },
}

E.kagemusha = {
    pips = {
        core  = 'Build: whenever an Utsusemi shadow breaks (or you cast Ninjutsu / Smoke Lotus) you gain Kawarimi Ash (up to 4) and blind the attacker with Shadow Smoke. Spend: Katana weaponskills spend 3 Ash to restore +1 shadow and heal 8-14% Max HP.',
        scale = 'Healing is a share of your Max HP, and your protection comes from keeping shadows up (Ichi gives 3, Ni gives 4, Kage Bunshin adds +3 up to 5). Zero ninja tools needed.',
        live  = function(c)
            local a = math.floor(num(c.kv, 'ash'))
            local sh = math.floor(num(c.kv, 'shadows'))
            if a >= 3 then
                return ('%d/4 Ash (%d active %s): a Katana weaponskill now restores +1 shadow and heals %d%% of your Max HP.'):format(
                    a, sh, plural(sh, 'shadow', 'shadows'), tier(c.lvl, 8, 10, 12, 14))
            end
            return ('%d/4 Ash (%d active %s): need 3 Ash to trigger the weaponskill heal-and-shadow.'):format(
                a, sh, plural(sh, 'shadow', 'shadows'))
        end,
        nxt   = function(c)
            local a = math.floor(num(c.kv, 'ash'))
            if a >= 3 then return 'Spend 3 Ash on your next Katana weaponskill.' end
            return ('%d more Ash unlocks the shadow-and-heal on your Katana weaponskill.'):format(3 - a)
        end,
    },
    bar = {
        core  = 'Tracks Migawari Intercept (Mijin Gakure, 120s CD: 12s ward that negates any hit >30% Max HP, heals 25% HP and spawns 4 shadows) or your Kawarimi Ash timer.',
        scale = 'At 0 shadows while Yonin is up, you automatically gain -18% damage taken and +15% Parry Rate.',
        live  = function(c)
            local m = num(c.kv, 'migawari_rem')
            if m > 0 then return ('Migawari Intercept active for %s: the next tankbuster (>30%% Max HP) is completely negated!'):format(secs(m)) end
            local r = num(c.kv, 'ash_rem')
            if r > 0 then return ('Your Kawarimi Ash fades in %s.'):format(secs(r)) end
            return 'No Ash banked.'
        end,
        nxt   = function(c)
            if num(c.kv, 'migawari_rem') > 0 then return 'Hold the boss — Migawari will catch the next heavy hit.' end
            if num(c.kv, 'ash_rem') > 0 then return 'Use a Katana weaponskill before Ash fades.' end
            return 'Keep Utsusemi shadows and Yonin active.'
        end,
    },
}

E.wyvernheart = {
    pips = {
        core  = 'Polearm skills, Jumps and Spirit Link build up to three Wyrmscale. Restoring Breath spends them. Wyrmblood Pulse cleanses and resets Jump and High Jump without spending stacks.',
        scale = 'Healing is a share of your Max HP, boosted by VIT/MND, not weapon damage. Your wyvern separately tops up the lowest-HP ally on every Polearm weaponskill.',
        live  = function(c)
            local n = math.floor(num(c.kv, 'wyrmscale'))
            local wHpp = math.floor(num(c.kv, 'wyvern_hpp'))
            local wTxt = wHpp > 0 and (' Wyvern is at %d%% HP.'):format(wHpp) or ' No wyvern active. Check Call Wyvern.'
            return ('%d/3 Wyrmscale: Restoring Breath heals the party for about %d%% of your Max HP%s.%s'):format(
                n, 14 + 6 * n, n >= 3 and ' + Stoneskin' or '', wTxt)
        end,
        nxt   = function(c)
            local n = math.floor(num(c.kv, 'wyrmscale'))
            if n >= 3 then return 'Wyrmscale is full. Spend it with Restoring Breath for the Stoneskin bonus.' end
            return ('Reach 3 Wyrmscale (%d more via Jump, Spirit Link or Polearm WS) for the Stoneskin bonus.'):format(3 - n)
        end,
    },
    bar = {
        core  = 'Dragonscale Sanctuary grants 15% Stoneskin, 12% damage reduction and +30 magic evasion for 15s.',
        scale = 'While Wyrmscale is banked, the bar tracks its 30s expiry timer.',
        live  = function(c)
            local s = num(c.kv, 'sanct_rem')
            if s > 0 then return ('Dragonscale Sanctuary active for %s (-12%% damage taken, +30 magic evasion).'):format(secs(s)) end
            local r = num(c.kv, 'wyrmscale_rem')
            if r > 0 then return ('Wyrmscale stacks fade in %s.'):format(secs(r)) end
            return 'No active Sanctuary or Wyrmscale timer.'
        end,
        nxt   = function(c)
            if num(c.kv, 'wyrmscale') >= 3 then return 'Trigger Restoring Breath before Wyrmscale expires.' end
            return 'Weave Jump (mends 2 allies), High Jump (party cleanse + Stoneskin) and Polearm WSs.'
        end,
    },
}

E.celestial = {
    pips = {
        core  = 'Build: keep any Avatar summoned (0 perpetuation cost) to project a 20y Celestial Sanctuary aura around you (Regen, +4-10/t Refresh, -10% DT). Spend: Blood Pact: Ward (flat 12s CD; 6s in Apogee; 5s in Astral Flow) and Staff/Club weaponskills trigger Starlight Mend (15% Max HP party heal + 50% Avatar heal).',
        scale = 'Elemental Siphon (300s base recast) restores 45% Max MP without dismissing your Avatar and pulses a 20% party heal.',
        live  = function(c)
            if num(c.kv, 'avatar') <= 0 then return 'No Avatar summoned. Summon an Avatar to activate the 20y Celestial Sanctuary aura around you.' end
            return ('Avatar active (%d%% HP): projecting Celestial Sanctuary (Regen + Refresh + -10%% DT) to all allies within 20y.'):format(
                math.floor(num(c.kv, 'avatar_hpp')))
        end,
        nxt   = function(c)
            if num(c.kv, 'avatar') <= 0 then return 'Summon an Avatar immediately (perpetuation cost is -100%).' end
            return 'Use Blood Pact: Ward every 12s and weave Staff/Club weaponskills for Starlight Mend pulses.'
        end,
    },
    bar = {
        core  = 'Celestial Convergence (25s CD) grants the party -15% damage taken, +30 Magic Evasion and +10% Max MP restored on every Ward or weaponskill for 12s.',
        scale = 'When Convergence is idle, the bar monitors your Avatar conduit\'s HP%.',
        live  = function(c)
            local cv = num(c.kv, 'conv_rem')
            if cv > 0 then return ('Celestial Convergence active for %s (-15%% party DT, +30 MEVA, +10%% MP per Ward/WS).'):format(secs(cv)) end
            if num(c.kv, 'avatar') > 0 then return ('Avatar Conduit HP: %d%%.'):format(math.floor(num(c.kv, 'avatar_hpp'))) end
            return 'No Avatar active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'conv_rem') > 0 then return 'Cast a Blood Pact: Ward or Staff/Club WS during Convergence to restore +10% party MP.' end
            return 'Use Astral Benediction (32% AoE heal + 3-cleanse + Reraise III) or Celestial Convergence as needed.'
        end,
    },
}

E.magus = {
    pips = {
        core  = 'The fifth qualifying hit or an eligible sword or club skill releases Azure Mending Wave immediately and clears Catalyst.',
        scale = 'You heal through melee tempo: the wave scales with your Max HP and healing potency, and you draw little threat.',
        live  = function(c)
            local n = math.floor(first(c.kv, 'catalyst', 'catalyst_stacks'))
            local pct = tier(c.lvl, 12, 16, 20, 24)
            local s = ('%d/5 Catalyst: the next Mending Wave heals the party for about %d%% of your Max HP and restores 6%% of your own Max MP.'):format(n, pct)
            if n >= 5 then return 'Mending Wave releases immediately and clears Catalyst.' end
            return s
        end,
        nxt   = function(c)
            local n = math.floor(first(c.kv, 'catalyst', 'catalyst_stacks'))
            if n >= 5 then return 'The fifth hit releases the wave and resets Catalyst.' end
            return ('%d more dual-wield %s will release a Mending Wave.'):format(5 - n, plural(5 - n, 'hit', 'hits'))
        end,
    },
    bar = {
        core  = 'Osmotic Conduit links your blades to the party so your swings feed them HP and MP.',
        scale = 'Each swing restores 3% of each nearby recipient\'s Max HP and 2% of their Max MP.',
        live  = function(c)
            local r = num(c.kv, 'conduit_rem')
            if r > 0 then return ('Conduit is up for %s: each swing siphons HP and MP to the party and you take less magic damage.'):format(secs(r)) end
            return 'Conduit is not active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'conduit_rem') > 0 then return 'Keep attacking while it lasts.' end
            return 'Use Osmotic Conduit when the party needs sustain.'
        end,
    },
}

E.azurebastion = {
    pips = {
        core  = 'Build: physical Blue Magic such as Head Butt and Sudden Lunge grants Chitin Carapace. Spend: the stacks harden you passively, and at 3 or more your defensive spells get stronger.',
        scale = 'Protection scales off Max HP and VIT, and the physical spells you build with also generate heavy threat.',
        live  = function(c)
            local n = math.floor(first(c.kv, 'carapace', 'chitin_stacks'))
            if n <= 0 then return 'No Carapace. Cast a physical Blue Magic spell to start.' end
            local s = ('%d Carapace: about %d%% more defense and %d%% less damage taken.'):format(n, 4 * n, 3 * n)
            if n >= 3 then s = s .. ' Your defensive spells are also stronger.' end
            return s
        end,
        nxt   = function(c)
            local n = math.floor(first(c.kv, 'carapace', 'chitin_stacks'))
            if n >= 5 then return 'Carapace is full. Keep casting to hold it before it fades.' end
            if n < 3 then return ('Reach 3 Carapace (%d more) to power up your defensive spells.'):format(3 - n) end
            return 'Each extra stack adds more defense and damage reduction, up to 5.'
        end,
    },
    bar = {
        core  = 'Diamond Shell is a protective ward you keep up while tanking.',
        scale = 'It leans on your Max HP and defense to keep damage off you.',
        live  = function(c)
            local r = num(c.kv, 'shell_rem')
            if r > 0 then return ('Diamond Shell is protecting you for %s.'):format(secs(r)) end
            return 'Diamond Shell is not active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'shell_rem') > 0 then return 'Refresh it before it ends if the fight continues.' end
            return 'Recast it before a big hit comes.'
        end,
    },
}

E.flintlock = {
    pips = {
        core  = 'Build: Phantom Roll chambers Deadeye (+15/20/25/30% WSD & +15% Ranged Crit DMG for 30s), Quick Draw plants a Powder Mark (10s) on your target, and Hair Trigger adds +30% Snapshot & +25% WSD. Spend: any Marksmanship weaponskill detonates Powder Mark for bonus elemental damage and refunds +150 TP.',
        scale = 'Pure damage Gun Corsair with Card recycle and HP recovery from Red Powder. Only ranged weapon skills spend bullets. Broadside Salvo (22s CD) deals 2.0-3.2x ranged damage, grants +250 TP and refunds +1 Quick Draw charge.',
        live  = function(c)
            local ch = num(c.kv, 'chamber_rem')
            local wsd = math.floor(num(c.kv, 'chamber_wsd'))
            local mk = num(c.kv, 'mark_rem')
            local hr = num(c.kv, 'hair_rem')
            return ('Deadeye Chamber: %s | Hair Trigger: %s | Target Powder Mark: %s.'):format(
                ch > 0 and ('+' .. wsd .. '% WSD (' .. secs(ch) .. ')') or 'off',
                hr > 0 and secs(hr) or 'off',
                mk > 0 and secs(mk) or 'none')
        end,
        nxt   = function(c)
            if num(c.kv, 'chamber_rem') <= 0 then return 'Press Phantom Roll (15s CD) to load Deadeye Chamber (+15-30% WSD).' end
            if num(c.kv, 'mark_rem') <= 0 then return 'Fire an Elemental Shot (Quick Draw) to plant a Powder Mark before your weaponskill.' end
            return 'Target is marked! Fire a Marksmanship weaponskill now to detonate Powder Mark (+150 TP refund).'
        end,
    },
    bar = {
        core  = 'Tracks your active Powder Mark window (10s), Hair Trigger window (10s) or Deadeye Chamber duration (30s).',
        scale = 'Detonating Powder Mark with a Marksmanship weaponskill deals bonus Fire damage based on your Gun DMG + AGI and refunds +150 TP.',
        live  = function(c)
            local mk = num(c.kv, 'mark_rem')
            if mk > 0 then return ('Powder Mark on target for %s — detonate it with a Gun weaponskill!'):format(secs(mk)) end
            local hr = num(c.kv, 'hair_rem')
            if hr > 0 then return ('Hair Trigger active for %s (+30%% Snapshot, +25%% WSD).'):format(secs(hr)) end
            local ch = num(c.kv, 'chamber_rem')
            if ch > 0 then return ('Deadeye Chamber active for %s (+%d%% WSD).'):format(secs(ch), math.floor(num(c.kv, 'chamber_wsd'))) end
            return 'No active Chamber or Powder Mark timer.'
        end,
        nxt   = function(c)
            if num(c.kv, 'mark_rem') > 0 then return 'Use Slug Shot, Leaden Salute or Wildfire before the 10s mark fades.' end
            return 'Keep Deadeye Chamber up and weave Broadside Salvo -> Quick Draw -> Gun WS.'
        end,
    },
}

E.gambler = {
    pips = {
        core  = 'Build: each Phantom Roll you land fills a roll slot (up to 3 at once). Spend: rolls run until they expire, and Lucky or XI rolls trigger Overdrive.',
        scale = 'Roll strength scales with your level, CHR and AGI. It is pure support, so you boost the party instead of dealing damage.',
        live  = function(c)
            local r = math.floor(num(c.kv, 'rolls'))
            local s = ('%d/3 rolls active.'):format(r)
            if num(c.kv, 'overdrive') > 0 then
                s = s .. ' Overdrive is on, so your rolls are working at 150% strength.'
            end
            return s
        end,
        nxt   = function(c)
            local r = math.floor(num(c.kv, 'rolls'))
            if r >= 3 then return 'All three roll slots are in use. Keep them refreshed.' end
            return ('Roll again to fill another slot (%d open).'):format(3 - r)
        end,
    },
    bar = {
        core  = 'Double-Up lets you push a roll for a better result. Pushing too far can bust it, which costs House Debt.',
        scale = 'The roll total decides how strong the buff is. Safe Standing keeps rolls of 8 and 9 from being wasted.',
        live  = function(c)
            local debt = num(c.kv, 'debt_rem')
            if debt > 0 then return ('House Debt for %s: the house is collecting for your last gamble.'):format(secs(debt)) end
            local du = num(c.kv, 'du_rem')
            local tot = math.floor(num(c.kv, 'roll_tot'))
            if du > 0 then return ('Double-Up window open for %s (roll total %d).'):format(secs(du), tot) end
            local adv = num(c.kv, 'adv_rem')
            if adv > 0 then return ('House Advantage for %s. Your next roll or Double-Up is XI.'):format(secs(adv)) end
            return 'No Double-Up window open.'
        end,
        nxt   = function(c)
            if num(c.kv, 'debt_rem') > 0 then return 'Wait it out (or press Fold) before gambling again.' end
            if num(c.kv, 'du_rem') > 0 then return 'Double-Up now, or hold if your total is already good.' end
            return 'Roll to open a Double-Up window.'
        end,
    },
}

E.buccaneer = {
    pips = {
        core  = 'Build: Point-Blank Pistol weaponskills and Grapeshot Broadside add Grapeshot. Spend: Quick Draw consumes it into a Salt Spray Stoneskin barrier.',
        scale = 'The barrier is a share of your Max HP. Single-target pistol shots generate threat through Enmity, not raw damage.',
        live  = function(c)
            local g = math.floor(num(c.kv, 'grapeshot'))
            if g <= 0 then return 'No Grapeshot loaded. Land a Point-Blank Pistol weaponskill to build it.' end
            return ('%d Grapeshot: Quick Draw would raise a barrier of about %d%% of your Max HP.'):format(g, g * 6)
        end,
        nxt   = function(c)
            local g = math.floor(num(c.kv, 'grapeshot'))
            if g >= 3 then return 'Grapeshot is full (18% Max HP barrier). Use Quick Draw.' end
            return ('Each Grapeshot adds 6%% more barrier. %d more fills it.'):format(3 - g)
        end,
    },
    bar = {
        core  = 'Salt Spray is the Stoneskin barrier your Quick Draw raised from Grapeshot.',
        scale = 'Its size comes from your Max HP and how much Grapeshot you spent.',
        live  = function(c)
            local ss = num(c.kv, 'saltspray')
            if ss > 0 then return ('Salt Spray will absorb the next %d damage you take.'):format(math.floor(ss)) end
            return 'No barrier up.'
        end,
        nxt   = function() return 'Build Grapeshot, then Quick Draw to raise a new barrier.' end,
    },
}

E.vanguard = {
    pips = {
        core  = 'Build: deploy your Valoredge Automaton (100% Overload immune) and maintain 3 Maneuvers. Spend: H2H weaponskills heal your Valoredge for 18% HP and grant you a 10% Max HP Alloy Plating Stoneskin; Ventriloquy swaps threat and grants -18% DT.',
        scale = 'Valoredge gains +14-28% HP, +14-32% DEF, -35% damage taken, +60-120 Enmity, 100% AoE/conal immunity, and single-target Strobe / Shield Bash / Cannibal Blade AI.',
        live  = function(c)
            local alive = num(c.kv, 'pet_alive') > 0
            local man = math.floor(num(c.kv, 'maneuvers'))
            if not alive then return 'Valoredge Automaton is offline. Use Activate or Deus Ex Automata.' end
            return ('Valoredge active (%d/3 Maneuvers). Repair (25s CD, 0 oil) heals Valoredge 50%% and you 18%%.'):format(man)
        end,
        nxt   = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'Activate your Valoredge Automaton.' end
            local man = math.floor(num(c.kv, 'maneuvers'))
            if man < 3 then return ('Put up %d more Maneuver(s) (Fire/Earth/Light recommended).'):format(3 - man) end
            return 'Weave H2H weaponskills and Hydraulic Slam (22s CD stun + armor breach).'
        end,
    },
    bar = {
        core  = 'Clockwork Bulwark (35s CD) links you and your Valoredge for 12s, splitting 50% of damage at a 25% discount while granting -15% DT and Knockback Immunity.',
        scale = 'When Bulwark is idle, the bar monitors your Valoredge Automaton\'s HP%.',
        live  = function(c)
            local b = num(c.kv, 'bulwark_rem')
            if b > 0 then return ('Clockwork Bulwark active for %s (50%% damage split, -15%% DT, Knockback Immune).'):format(secs(b)) end
            if num(c.kv, 'pet_alive') > 0 then return ('Valoredge Automaton is at %d%% HP.'):format(math.floor(num(c.kv, 'pet_hpp'))) end
            return 'Valoredge Automaton is not active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'bulwark_rem') <= 0 then return 'Press Clockwork Bulwark before a heavy boss skill.' end
            return 'Use Repair or a Hand-to-Hand weaponskill if Valoredge HP dips.'
        end,
    },
}

E.pugilist = {
    pips = {
        core  = 'Build: fight alongside your Valoredge or Sharpshot Automaton with 3 Maneuvers active (100% Overload immune). Spend: every H2H weaponskill feeds your Automaton +350 TP and opens an 8s Tandem Opening (+25% Automaton WS damage and +3s Skillchain window).',
        scale = 'Pure damage: both you and your Automaton gain +15/22/30/38% Attack & Ranged Attack, +10/15/20/25% Double Attack / Haste, and +8/12/16/20% Crit Rate.',
        live  = function(c)
            local alive = num(c.kv, 'pet_alive') > 0
            local man = math.floor(num(c.kv, 'maneuvers'))
            if not alive then return 'Automaton is offline. Activate your Valoredge or Sharpshot puppet.' end
            return ('Automaton active (%d/3 Maneuvers). Land an H2H weaponskill to feed +350 Pet TP and trigger Tandem Opening.'):format(man)
        end,
        nxt   = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'Activate your Automaton immediately.' end
            return 'Use Tandem Barrage (25s CD: +300 TP to both & -15% target DEF) to chain instant pet weaponskills.'
        end,
    },
    bar = {
        core  = 'Tracks your 8s Tandem Opening window after an H2H weaponskill, your 12s Limiter Release burst window (+22% ATK/RATK, +15% DA), or Automaton HP%.',
        scale = 'Overdrive grants +50 Store TP to your Automaton and 0s Maneuver cooldowns.',
        live  = function(c)
            local op = num(c.kv, 'opening_rem')
            if op > 0 then return ('Tandem Opening active on target for %s (+25%% Automaton WS damage, +3s Skillchain window)!'):format(secs(op)) end
            local lr = num(c.kv, 'limiter_rem')
            if lr > 0 then return ('Limiter Release active for %s (+22%% ATK/RATK, +15%% Double Attack/Rapid Shot).'):format(secs(lr)) end
            if num(c.kv, 'pet_alive') > 0 then return ('Tandem Automaton is at %d%% HP.'):format(math.floor(num(c.kv, 'pet_hpp'))) end
            return 'No active Tandem Opening window.'
        end,
        nxt   = function(c)
            if num(c.kv, 'opening_rem') > 0 then return 'Your Automaton will close the Skillchain with +25% bonus WS damage!' end
            return 'Land a Hand-to-Hand weaponskill to open the next Tandem window.'
        end,
    },
}

E.animist = {
    pips = {
        core  = 'Build up to three Aether Cells with hand-to-hand skills. Overhaul spends them to heal allies and pets below 85% HP, cleanse the group and reset automaton recasts.',
        scale = 'Base healing rises from 8% to 17% of your Max HP. Light triggers healing at 65% HP or less, Water spreads mist within 20 yalms and Dark restores automaton MP.',
        live  = function(c)
            local s = math.floor(first(c.kv, 'soulspark', 'cells'))
            local alive = num(c.kv, 'pet_alive') > 0
            if not alive then return ('%d/3 Soulspark cells banked (Automaton offline).'):format(s) end
            return ('%d/3 Soulspark cells. Medical Automaton is at %d%% HP / %d%% MP.'):format(
                s, math.floor(num(c.kv, 'pet_hpp')), math.floor(num(c.kv, 'pet_mpp')))
        end,
        nxt   = function(c)
            local s = math.floor(first(c.kv, 'soulspark', 'cells'))
            if s >= 3 then return 'Use Aether Overhaul for injured allies or a three-debuff cleanse.' end
            return ('Land %d more H2H weaponskill(s) to reach 3 Soulspark cells.'):format(3 - s)
        end,
    },
    bar = {
        core  = 'Clockwork Aegis gives 18% Stoneskin, 12% damage reduction and +30 magic evasion for 15s. Otherwise the bar shows automaton MP.',
        scale = 'Water Maneuver spreads Regen within 20 yalms every 3s. Dark Maneuver restores automaton MP.',
        live  = function(c)
            local a = num(c.kv, 'aegis_rem')
            if a > 0 then return ('Clockwork Aegis protecting the party for %s (-12%% DT).'):format(secs(a)) end
            if num(c.kv, 'pet_alive') > 0 then
                return ('Medical Automaton: %d%% HP, %d%% MP.'):format(math.floor(num(c.kv, 'pet_hpp')), math.floor(num(c.kv, 'pet_mpp')))
            end
            return 'Medical Automaton is not active.'
        end,
        nxt   = function(c)
            if num(c.kv, 'pet_alive') <= 0 then return 'Activate your Automaton to start backline White Magic and Maneuver pulses.' end
            return 'Use Light for an ally at or below 65% HP, Water for Regen and cleansing, or Dark for automaton MP.'
        end,
    },
}

E.bladewheel = {
    pips = {
        core  = 'Engage and stand still to throw at any distance up to 20 yalms. Movement restarts the delay. Equip a second chakram in Sub to alternate hands. Steps build up to five Finishing Moves for Flourishes.',
        scale = 'Drain, Aspir and Haste Samba proc on ranged Chakram throws, and high-tier Chakram weaponskills grant Chakram Aftermath.',
        live  = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            return ('%d/5 Finishing Moves. Throws are automatic while engaged.'):format(fm)
        end,
        nxt   = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            if fm < 2 then return 'Use Quickstep, Box Step or Stutter Step (up to 20y) to build Finishing Moves.' end
            return 'Spend Finishing Moves on Building/Wild/Climactic Flourish before a Chakram weaponskill.'
        end,
    },
    bar = {
        core  = 'Tracks your active Chakram Aftermath duration from signature Bladewheel Throwing weaponskills.',
        scale = 'Scales with Ranged Accuracy, Ranged Attack, Throwing skill, AGI and CHR.',
        live  = function(c)
            local am = num(c.kv, 'am_rem')
            if am > 0 then return ('Chakram Aftermath active for %s.'):format(secs(am)) end
            return 'No Chakram Aftermath currently active.'
        end,
        nxt   = function()
            return 'Build 1000+ TP with ranged Chakram throws and fire a Throwing weaponskill.'
        end,
    },
}

E.vampire = {
    pips = {
        core  = 'Steps build Finishing Moves for weapon skill heals. Nocturne Feast drains 15% of current enemy HP, capped at 25% of your Max HP with a minimum of 50.',
        scale = 'Crimson Drain Samba passively heals the party within 15y for 18/24/30/36% of all physical damage you deal (doubled during Trance), turning overheal into a 20% Max HP Stoneskin.',
        live  = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            local tr = num(c.kv, 'trance_rem')
            if tr > 0 then return ('Trance active (%s): Waltzes cost 0 TP, FMs are infinite (5/5), and Drain Samba lifesteal is doubled!'):format(secs(tr)) end
            return ('%d/5 Finishing Moves: a Dagger or Throwing weaponskill now heals the party for %d%% Max HP + cleanses.'):format(fm, fm * 6)
        end,
        nxt   = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            if fm >= 5 then return 'Finishing Moves are full (30% party heal ready)! Land a Dagger or Throwing weaponskill.' end
            return ('Use a Step (+2 FM + 10%% party heal) or Nocturne Feast (+5 FM) to fill the gauge.'):format()
        end,
    },
    bar = {
        core  = 'Contradance empowers Curing Waltz I-V or Divine Waltz I-II and triggers Crimson Veil. Sanguine Waltz heals and cleanses independently for 200 TP.',
        scale = 'Zero MP healer: all healing runs on melee damage, TP and Finishing Moves.',
        live  = function(c)
            local s = num(c.kv, 'sanguine_rem')
            if s > 0 then return ('Sanguine Waltz Regen active for %s.'):format(secs(s)) end
            local v = num(c.kv, 'veil_rem')
            if v > 0 then return ('Crimson Veil (-15%% party damage taken) active for %s.'):format(secs(v)) end
            local t = math.max(num(c.kv, 'trance_rem'), num(c.kv, 'contra_rem'))
            if t > 0 then return ('Dance buff window active for %s.'):format(secs(t)) end
            return 'Crimson Drain Samba is active on every melee and ranged hit.'
        end,
        nxt   = function(c)
            if num(c.kv, 'contra_rem') > 0 then return 'Use Curing Waltz I-V or Divine Waltz I-II for Crimson Veil. Sanguine Waltz does not trigger it.' end
            return 'Save Contradance (300s base recast) for heavy damage. Sanguine Waltz and Nocturne Feast work independently.'
        end,
    },
}

local swordTips = {
    pips = {
        core = swordDervish.p, scale = swordDervish.scale,
        live = function(c)
            local pair = num(c.kv, 'prepared')
            if pair == 454 then return 'Deflecting Flourish prepared. Spend 2 moves to guard a special or spell.' end
            if pair == 208 then return 'Whirling Flourish prepared. Spend 3 moves to protect against physical attacks.' end
            return 'No Flourish prepared. Chain two different Steps.'
        end,
        nxt = function(c)
            if num(c.kv, 'fan_act') == 0 then return 'Activate Fan Dance.' end
            return ('%d/5 Finishing Moves. Save enough for the next attack.'):format(num(c.kv, 'fm'))
        end,
    },
    bar = {
        core = 'Aegis Waltz spends 400 TP to raise a barrier.',
        scale = 'The bar shows the damage your remaining barrier can absorb.',
        live = function(c) return ('%d HP remaining.'):format(num(c.kv, 'aegis_hp')) end,
        nxt = function() return 'Keep TP available to renew the barrier before heavy damage.' end,
    },
}

E.miragesentinel = {
    pips = {
        core  = 'Build: Steps and Dagger weaponskills add Finishing Moves. Spend: Flourishes turn them into a Stoneskin barrier and a cleanse.',
        scale = 'Barriers are a share of your Max HP per Finishing Move. Steps draw threat, and VIT/DEX keep you standing.',
        live  = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            if fm <= 0 then return 'No Finishing Moves. Land a Step or a Dagger weaponskill.' end
            return ('%d Finishing %s: a Flourish now would shield about %d%% of your Max HP.'):format(fm, plural(fm, 'Move', 'Moves'), 3 * fm)
        end,
        nxt   = function(c)
            local fm = math.floor(num(c.kv, 'fm'))
            if fm >= 5 then return 'Finishing Moves are full. Spend them with a Flourish.' end
            return ('Each Finishing Move adds 3%% more barrier. %d more fills the gauge.'):format(5 - fm)
        end,
    },
    bar = {
        core  = 'Aegis Waltz is the Stoneskin barrier your Flourishes raised.',
        scale = 'Its size comes from your Max HP and how many Finishing Moves you spent.',
        live  = function(c)
            local hp = num(c.kv, 'aegis_hp')
            if hp > 0 then return ('Aegis Waltz will absorb the next %d damage.'):format(math.floor(hp)) end
            return 'No barrier up.'
        end,
        nxt   = function() return 'Build Finishing Moves, then Flourish to raise a new barrier.' end,
    },
}

E.medic = {
    pips = {
        core  = 'Build: activate Light Arts / Addendum: White (2-hour duration) and summon your Eos faerie companion (Call Eos). Spend: Cure and Regen spells automatically project as 10y party AoE without consuming Strategems, while Sublimation charges MP at 2x speed.',
        scale = 'Eos casts percentage-based Eos Regen (789) and party Cures/cleanses alongside you.',
        live  = function(c)
            local eos = num(c.kv, 'eos') > 0
            local arts = math.floor(num(c.kv, 'arts'))
            local aTxt = (arts == 2 and 'Addendum: White active') or (arts == 1 and 'Light Arts active') or 'No Arts active'
            return ('%s | %s.'):format(eos and ('Eos Companion active (' .. math.floor(num(c.kv, 'eos_hpp')) .. '% HP)') or 'Eos not summoned', aTxt)
        end,
        nxt   = function(c)
            if num(c.kv, 'eos') <= 0 then return 'Use Call Eos to summon your healing faerie companion.' end
            if num(c.kv, 'arts') < 2 then return 'Activate Light Arts and Addendum: White.' end
            return 'Cast Cure or Regen to heal the entire party within 10y automatically.'
        end,
    },
    bar = {
        core  = 'Monitors Eos Faerie HP% (or stored Sublimation MP when Eos is not out).',
        scale = 'Sublimation charges twice as fast on Medic and stores up to 50% of your Max HP as MP.',
        live  = function(c)
            local sub = math.floor(num(c.kv, 'subl_state'))
            local mp = math.floor(num(c.kv, 'subl_mp'))
            local subTxt = (sub == 2 and (' Sublimation Complete (%d MP ready to claim)!'):format(mp))
                or (sub == 1 and (' Sublimation charging (%d MP stored).'):format(mp)) or ''
            if num(c.kv, 'eos') > 0 then
                return ('Eos is at %d%% HP.%s'):format(math.floor(num(c.kv, 'eos_hpp')), subTxt)
            end
            return ('Eos unsummoned.%s'):format(subTxt ~= '' and subTxt or ' Activate Sublimation for fast MP recovery.')
        end,
        nxt   = function(c)
            if math.floor(num(c.kv, 'subl_state')) == 2 then return 'Press Sublimation when you need to claim your stored MP pool.' end
            return 'Keep Sublimation charging and let Eos maintain Eos Regen on the party.'
        end,
    },
}

E.sage = {
    pips = {
        core  = 'Build: activate Dark Arts / Addendum: Black (2-hour duration) and summon your Titania faerie companion (Call Titania). Spend: Ebullience is maintained permanently on every Black Magic nuke (+20%+ damage), Helix spells deal 1.5x damage and last 2 hours, and Elemental Magic bypasses 10% of target Magic Evasion.',
        scale = 'Every offensive spell gains +30 bonus Magic Attack and directs Titania to focus your target with elemental and enfeebling magic.',
        live  = function(c)
            local tit = num(c.kv, 'titania') > 0
            local arts = math.floor(num(c.kv, 'arts'))
            local aTxt = (arts == 2 and 'Addendum: Black + Perpetual Ebullience') or (arts == 1 and 'Dark Arts + Perpetual Ebullience') or 'No Arts active'
            return ('%s | %s.'):format(tit and ('Titania Companion active (' .. math.floor(num(c.kv, 'titania_hpp')) .. '% HP)') or 'Titania not summoned', aTxt)
        end,
        nxt   = function(c)
            if num(c.kv, 'titania') <= 0 then return 'Use Call Titania to summon your offensive faerie companion.' end
            if num(c.kv, 'arts') < 2 then return 'Activate Dark Arts and Addendum: Black.' end
            return 'Land a 1.5x Helix DoT and chain Ebullience-boosted elemental nukes.'
        end,
    },
    bar = {
        core  = 'Monitors your Titania Faerie companion\'s HP%.',
        scale = 'Titania automatically engages whichever enemy you cast offensive or enfeebling magic on.',
        live  = function(c)
            if num(c.kv, 'titania') > 0 then return ('Titania is at %d%% HP.'):format(math.floor(num(c.kv, 'titania_hpp'))) end
            return 'Titania is not currently summoned.'
        end,
        nxt   = function(c)
            if num(c.kv, 'titania') <= 0 then return 'Press Call Titania to deploy your faerie.' end
            return 'Cast a Helix or Elemental nuke to mark your target for Titania.'
        end,
    },
}

E.verdant = {
    pips = {
        core  = 'Build: place a Geocolure Luopan (-50% Luopan HP drain) and maintain an Indicolure aura. Spend: every 3s in combat your Luopan pulses Verdant Bloom (6/8/10/12% Max HP party heal, +15 MP, and Barkskin overheal Stoneskin up to 25% Max HP; doubled during Bolster).',
        scale = 'Casting any Indi, Geo or Cure spell — or landing a Club/Staff weaponskill — triggers Nature\'s Surge (heals Luopan to 100% HP, heals party for 16% Max HP and cleanses 1 debuff).',
        live  = function(c)
            local luo = num(c.kv, 'luopan') > 0
            local bol = num(c.kv, 'bolster_rem') > 0
            if not luo then return 'No Luopan active. Cast a Geo- spell to establish your Living Luopan Sanctuary.' end
            return ('Luopan active (%d%% HP): pulsing Verdant Bloom every 3s%s.'):format(
                math.floor(num(c.kv, 'luopan_hpp')), bol and ' at DOUBLE potency (Bolster)!' or '')
        end,
        nxt   = function(c)
            if num(c.kv, 'luopan') <= 0 then return 'Place a Luopan with any Geo- spell.' end
            return 'Cast Cure/Indi/Geo or use a Club/Staff WS to trigger Nature\'s Surge (refills Luopan to 100% HP + 16% party heal).'
        end,
    },
    bar = {
        core  = 'Canopy of the Ancients (25s CD) grants the party -15% damage taken, Knockback Immunity and an extra 10% Max HP party heal on every spell or weaponskill for 12s.',
        scale = 'When Canopy is idle, the bar monitors your Living Luopan\'s HP%. Life Cycle (600s base recast) costs 0 self-HP, refills the Luopan to 100% and heals the party for 25% Max HP.',
        live  = function(c)
            local cn = num(c.kv, 'canopy_rem')
            if cn > 0 then return ('Canopy of the Ancients active for %s (-15%% party DT, Knockback Immune, +10%% AoE heal per spell/WS).'):format(secs(cn)) end
            if num(c.kv, 'luopan') > 0 then return ('Living Luopan is at %d%% HP.'):format(math.floor(num(c.kv, 'luopan_hpp'))) end
            return 'No Luopan placed.'
        end,
        nxt   = function(c)
            if num(c.kv, 'canopy_rem') > 0 then return 'Cast spells or Club/Staff WSs during Canopy for bonus 10% party heals.' end
            return 'Use Verdant Renewal (20s CD: 30% AoE heal + 3-cleanse + Regen/Refresh) or Life Cycle (600s base recast).'
        end,
    },
}

E.inquisitor = {
    pips = {
        core  = 'Build: harbor 3 Elemental Runes at Lv10+ (Swipe, Lunge, Gambit and Rayke never consume your Runes and add heavy threat). Spend: weave Iron Battuta (Physical Parry stance) and Runic Aegis (Elemental Ward stance), or fuse both with Runic Convergence.',
        scale = 'Parrying triggers Runic Riposte (heals 1.5% Max HP, restores 1% Max MP, grants +50 TP, threat and an elemental counter-slash).',
        live  = function(c)
            local r = math.floor(num(c.kv, 'runes'))
            local st = math.floor(num(c.kv, 'stance'))
            local stTxt = (st == 3 and 'Runic Convergence (Both Stances Fused)')
                or (st == 2 and 'Runic Aegis (-MDT/BDT, +MEVA, Magic Absorb)')
                or (st == 1 and 'Iron Battuta (+Parry, -PDT, +DEF)')
                or 'No Ward Stance'
            return ('%d/3 Runes active. Current stance: %s.'):format(r, stTxt)
        end,
        nxt   = function(c)
            if num(c.kv, 'runes') < 3 then return ('Inscribe %d more Rune(s) to reach 3/3 Runes.'):format(3 - math.floor(num(c.kv, 'runes'))) end
            if num(c.kv, 'stance') <= 0 then return 'Activate Iron Battuta (15s CD) for physical fights or Runic Aegis (15s CD) for magic fights.' end
            return 'Swap stances for Steel Flash (Stoneskin + threat) or Odyllic Pulse (heal + cleanse + threat).'
        end,
    },
    bar = {
        core  = 'Runic Convergence (30s CD) fuses Iron Battuta and Runic Aegis for 10s (-12 to -25% DT, +20 to +50% Parry, +30 to +80 MEVA) and heals 3% Max HP per active Rune.',
        scale = 'Tracks your active Convergence, Iron Battuta or Runic Aegis timer.',
        live  = function(c)
            local cv = num(c.kv, 'converge_rem')
            if cv > 0 then return ('Runic Convergence active for %s (both stances fused)!'):format(secs(cv)) end
            local a = num(c.kv, 'aegis_rem')
            local b = num(c.kv, 'battuta_rem')
            if a >= b and a > 0 then return ('Runic Aegis stance active for %s.'):format(secs(a)) end
            if b > 0 then return ('Iron Battuta stance active for %s.'):format(secs(b)) end
            return 'No active ward stance timer.'
        end,
        nxt   = function(c)
            if num(c.kv, 'converge_rem') <= 0 then return 'Press Runic Convergence (30s CD) before heavy hybrid damage.' end
            return 'Use Swipe, Lunge, Gambit and Rayke freely — Inquisitor never loses Runes!'
        end,
    },
}

E.spellblade = {
    pips = {
        core  = 'Build: Rune Edge strikes on your Great Sword (and Effusion Slash) build Prepared Conduction charges (up to 3) and recover MP. Spend: Runic Bolt and Runic Sever consume the charges to cast faster, cost less MP and hit harder.',
        scale = 'Damage only: your power scales with INT, STR, Great Sword skill, Elemental skill and how many runes you carry (one Rune activation fills all unlocked slots).',
        live  = function(c)
            local p = math.floor(first(c.kv, 'prep_stacks', 'prep'))
            local r = math.floor(num(c.kv, 'runes'))
            if p <= 0 then return ('0/3 Prepared (%d active %s). Land Rune Edge hits or Effusion Slash to build Conduction.'):format(r, plural(r, 'Rune', 'Runes')) end
            return ('%d/3 Prepared (%d %s): Runic Bolt hits +%d%% harder (Sever +%d%%), casts %.1fs faster and costs -%d%% MP.'):format(
                p, r, plural(r, 'Rune', 'Runes'), 10 * p, 12 * p, 0.5 * p, 15 * p)
        end,
        nxt   = function(c)
            if num(c.kv, 'runes') <= 0 then return 'Inscribe a Rune first (one press fills all unlocked Rune slots on Spellblade).' end
            local p = math.floor(first(c.kv, 'prep_stacks', 'prep'))
            if p >= 3 then return 'Prepared is full (3/3). Fire Runic Bolt or Runic Sever!' end
            return ('%d more Prepared charge(s) maximizes your next Runic Bolt or Runic Sever.'):format(3 - p)
        end,
    },
    bar = {
        core  = 'Landing Runic Bolt, Runic Sever or Effusion Slash grants Edgeflare (+25% Rune Edge elemental damage for 12s). Overcharge Runes (30s CD) grants 12s of +MAB, +Attack%, +MB Bonus and 2x Rune Edge damage.',
        scale = 'Creates a tight loop: Melee Rune Edge -> 3 Conduction -> Runic Bolt/Sever -> Edgeflare -> stronger Rune Edge.',
        live  = function(c)
            local oc = num(c.kv, 'overcharge_rem')
            if oc > 0 then return ('Overcharge Runes active for %s (2x Rune Edge damage, +MAB, +Attack%%, +MB Bonus)!'):format(secs(oc)) end
            local ef = num(c.kv, 'edgeflare_rem')
            if ef > 0 then return ('Edgeflare active for %s (+25%% Rune Edge additional damage).'):format(secs(ef)) end
            return 'Edgeflare and Overcharge Runes are currently idle.'
        end,
        nxt   = function(c)
            if num(c.kv, 'edgeflare_rem') <= 0 then return 'Cast Runic Bolt, Runic Sever or Effusion Slash to ignite Edgeflare (+25% Rune Edge).' end
            return 'Keep swinging while Edgeflare is up to build Conduction and MP.'
        end,
    },
}

E.lifebinder = {
    pips = {
        core  = 'Build: harbor 3 Runes at Lv10+ (Lux for +25% heal & Regen, Unda for party cleanse, Tenebrae for MP & party Refresh, Elemental for 25% Stoneskin). Spend: Vivacious Pulse (15s CD) becomes a 12y party AoE heal that triggers every active Rune\'s boon without consuming your Runes.',
        scale = 'Melee hits and weaponskills while holding Runes trigger Runic Lifetap (heals the most injured ally for 2.5-5% HP and restores 1-3% Max MP). Regen I-IV spells project as 10y party AoE with +50% potency and +60s duration.',
        live  = function(c)
            local r = math.floor(num(c.kv, 'runes'))
            if r <= 0 then return 'No Runes inscribed. Inscribe Lux, Unda or Tenebrae to power Vivacious Pulse and Runic Lifetap.' end
            return ('%d/3 Sacred Runes active: melee swings mend the lowest-HP ally and Vivacious Pulse (15s CD) is ready to project Rune boons.'):format(r)
        end,
        nxt   = function(c)
            local r = math.floor(num(c.kv, 'runes'))
            if r < 3 then return ('Inscribe %d more Rune(s) so Vivacious Pulse fires all 3 Rune boons at once.'):format(3 - r) end
            return 'Press Vivacious Pulse every 15s for a party AoE heal + Rune boons.'
        end,
    },
    bar = {
        core  = 'Sanctified Ward grants 15s of Regen and up to 15% damage reduction and +35 magic evasion. Font of Life heals and cleanses one ally within 20 yalms.',
        scale = 'One for All (60s CD) also heals the party for 18% of your Max HP, and Valiance (60s CD) adds +15% Cure Received and Fast Cast.',
        live  = function(c)
            local s = num(c.kv, 'sanct_rem')
            if s > 0 then return ('Sanctified Ward party sanctuary active for %s (Regen, -DT, +MEVA).'):format(secs(s)) end
            local f = num(c.kv, 'font_rem')
            if f > 0 then return ('Font of Life ward active for %s (-DT, +Cure Received).'):format(secs(f)) end
            local v = num(c.kv, 'valiance_rem')
            if v > 0 then return ('Valiance party ward active for %s (+15%% Cure Received & Fast Cast).'):format(secs(v)) end
            return 'Sanctified Ward and Font of Life are ready when their cooldowns allow.'
        end,
        nxt   = function(c)
            if num(c.kv, 'sanct_rem') <= 0 then return 'Use Sanctified Ward (35s CD) or Font of Life (20s CD) when the party takes heavy damage.' end
            return 'Stay in melee with 3 Runes up to feed Runic Lifetap mends and MP.'
        end,
    },
}

-- Use independent counter and timer prompts for each kit. Conditions use the
-- same provider fields as the corresponding layout, including on an idle HUD.
local function prompt(field, idle, active)
    return function(c)
        if field == 'page' then return (c.kv.page or '') ~= '' and active or idle end
        if field == 'torrent' then
            local mode = c.kv.torrent
            return (mode == 'torrent' or mode == 'cascade') and active or idle
        end
        return num(c.kv, field) > 0 and active or idle
    end
end

local function kit(key, weapon, play, scale, counter, timing, timer)
    SOULS[key] = { w = weapon, p = play, scale = scale }
    E[key] = {
        pips = { core = play, scale = scale, nxt = counter },
        bar  = { core = timing, scale = scale, nxt = timer },
    }
end

kit('zealot', "Staff",
    "Fire divine staff shots up to 13 yalms away and spend MP on single-target Light spells.",
    "Damaging Recover shots restore MP. Empower spends MP for stronger shots. Stay within 13 yalms.",
    prompt('empower', "Use Recover to rebuild MP.", "Watch MP and switch back to Recover before running dry."),
    "Consecration boosts the next damaging Penitent spell within 20s.",
    prompt('seal_rem', "Use Consecration before Dawnfire.", "Use Dawnfire while Consecration lasts."))
kit('astromancer', "Staff",
    "Build a chain in one element, then finish it. Magic Bursts advance the chain faster.",
    "A Magic Burst advances the single-target chain by two steps. Area spells leave it alone.",
    prompt('element', "Choose an element and land its opening spell.", "Follow the displayed NEXT spell on the same target."),
    "The chain timer is your remaining opportunity to continue this element.",
    prompt('chain_rem', "Open a new chain when ready.", "Continue before the chain expires."))
kit('channeler', "Staff",
    "Sustain a party buff with Arcane Torrent. React to events affecting your allies and enemies.",
    "Keep Arcane Torrent running. Your chosen current determines how to answer an event.",
    prompt('torrent', "Start Arcane Torrent and choose a current.", "Watch for ally and enemy events while sustaining the current."),
    "A reaction window is separate from the time until you can respond again.",
    prompt('ally_rem', "Watch the next event and check your reaction cooldown.", "Answer the ally event while its window is open."))
kit('reaper', "Scythe",
    "A Scythe executioner who times powerful single-target strikes as enemies recover from their own attacks.",
    "Time your strike just after the enemy attacks. Finality requires a scythe within four yalms.",
    prompt('enemy_rounds', "Stay close and watch the next enemy round.", "Check recovery and the Finality recast before committing."),
    "Recovery is the opening after an attack. Finality has its own cooldown.",
    prompt('recovery', "Wait for the next enemy attack.", "Use Finality during recovery if ready."))
kit('scourge', "Scythe",
    "Choose one curse to dampen a dangerous enemy action, with a short ward against explicit dark immunity.",
    "Match a curse to the action you want to weaken. A new curse replaces the active one.",
    prompt('curse_rem', "Choose a curse for the enemy's most dangerous move.", "Keep this curse or replace it to counter another threat."),
    "Track the curse duration separately from your curse and rite recasts.",
    prompt('curse_rem', "Apply a curse before the next dangerous move.", "Plan the refresh around the enemy's timing."))
kit('untamed', "Axe or great axe",
    "Fight alongside an offensive hare and trade TP as you land attacks against the same enemy.",
    "You and your hare must fight the same quarry to pass TP to each other.",
    prompt('pet', "Call your hare.", "Direct your hare to your current target."),
    "Each direction of TP sharing has its own timer.",
    prompt('shared', "Match targets to start sharing TP.", "Attack together and watch both TP totals."))
kit('beastspeaker', "Axe",
    "Identify your quarry's physical weakness and ask your tracker to open it up for your party's regular attacks.",
    "Read Quarry identifies a physical weakness. Match the exposure to your party's attacks.",
    prompt('pet', "Use Call Tracker.", "Read the target and choose the matching damage type."),
    "Exposure rewards regular attacks of the selected physical type.",
    prompt('exposed', "Expose a weakness after reading the quarry.", "Use matching physical attacks before exposure ends."))
kit('sniper', "Gun or crossbow",
    "A deliberate marksman who commits to one high-precision shot with a gun or crossbow.",
    "Use matching ammunition. Standing still lets Sightline Shot finish its aim.",
    prompt('deep', "Set up a clear shot and hold still.", "Allow extra aim time for Deep Sight."),
    "Sightline Aim counts down to firing. Sightline Shot counts down to reuse.",
    prompt('aim_rem', "When the shot is ready, aim from a safe position.", "Hold still until the shot fires."))
kit('arcanearcher', "Bow, scroll and optional focus",
    "Each landed arrow carries your scroll's magic. Add a focus to help the party with Attunement Arrow and release a second effect when an ally answers.",
    "The scroll selects your arrow element. Your focus changes what allies can trigger.",
    prompt('page', "Equip a scroll and face your target.", "Stand still to fire, then use Attunement Arrow."),
    "A live mark keeps its original element even after you swap scrolls.",
    prompt('mark_rem', "Prepare a focus and mark the target.", "Have an ally answer the live mark to trigger its echo."))
kit('nightblade', "Katana",
    "React to enemy telegraphs with a seal that disrupts one hostile spell or weakens one physical move.",
    "Pick a seal for the hostile spell or physical move being telegraphed.",
    prompt('sealed', "Match the seal to the incoming action.", "Watch for the marked action to resolve."),
    "Seals share a recast. The enemy tell is a separate window.",
    prompt('seal_cd', "Save your seal for a dangerous tell.", "Wait for the shared recast before sealing again."))
kit('lancer', "Polearm",
    "A polearm specialist whose long, clear launch lanes give stronger vault strikes and a jump follow-through.",
    "A longer clear launch lane strengthens Spineshatter Vault.",
    prompt('lane', "Line up a safe approach to your foe.", "Check the lane length before vaulting."),
    "A successful vault opens a short opportunity for Piercing Jump.",
    prompt('followup', "Set up the next vault when ready.", "Use Piercing Jump before the follow-up window closes."))
kit('skyborn', "Polearm",
    "A polearm tank who opens with an enmity challenge and times a short guard without leaving melee.",
    "Use Grounding Cry to draw attacks. Time Skyward Guard just before impact.",
    prompt('guard_ms', "Watch for an incoming hit before guarding.", "Hold the enemy's attention through impact."),
    "Track the brief guard separately from its recast. At level 30 an interception can grant a ward.",
    prompt('ward_ms', "Prepare to intercept the next dangerous hit.", "Watch the remaining ward before using your next defense."))
kit('primalist', "Staff or club",
    "Commit an avatar's element to a single target and exploit the enemy's weakest elemental resistance.",
    "Match the avatar aspect to the target's weakest element and budget MP for pacts.",
    prompt('match', "Check the target's elemental resistance.", "Use your matching avatar against this target."),
    "Your challenge offers a limited opportunity on one foe.",
    prompt('window', "Challenge the selected enemy.", "Use a matching pact before the window closes."))
kit('herald', "Staff or club",
    "Invite a party to follow your avatar's element. Each member has a separate opportunity to strengthen one matching hit.",
    "Each ally can claim one matching hit during an Accord.",
    prompt('ready', "Invite allies to follow the avatar element.", "Check which allies still have a claim."),
    "The timer is shared but each claim is spent individually.",
    prompt('window', "Start an Accord when allies are ready.", "Have unclaimed allies land the matching hit now."))
kit('warmage', "Sword or club",
    "Read one enemy and select the monster technique that best answers its defenses.",
    "Match a monster technique to the weakness of the assessed enemy.",
    prompt('match', "Assess your target.", "Use a technique in the displayed category."),
    "The assessment window applies to a single foe.",
    prompt('window', "Wait for Assess to be ready.", "Exploit the weakness before switching targets."))
kit('archivist', "Staff or club",
    "Observe one enemy, record an exact hostile action, and prepare a specific countermeasure for an ally.",
    "Record an enemy action and file a countermeasure for the ally who needs it.",
    prompt('entries', "Observe an enemy to record its action.", "Choose the matching record and an ally."),
    "Only the recorded event can consume a prepared countermeasure.",
    prompt('page_rem', "File a record before the enemy repeats its move.", "Keep the protected ally in position for the repeat."))
kit('diviner', "Club or staff",
    "Use your position and a fixed anchor to create a lane of physical and magical accuracy for your party.",
    "Stand at least three yalms from your anchor on the same floor. Allies in the lane gain accuracy.",
    prompt('live', "Place an anchor and check the distance and floor.", "Adjust your position to cover more allies."),
    "The meridian lasts while its timer runs. Movement changes coverage.",
    prompt('duration', "Place a new anchor when ready.", "Watch coverage as allies move."))
kit('terramancer', "Club or staff",
    "Predict a claimed quarry's position and erupt a single-target fault beneath it.",
    "Place a fault where your claimed enemy will be at detonation.",
    prompt('inside', "Predict where the quarry will stop.", "Keep the quarry inside the fault."),
    "The fuse counts down to the eruption. It is separate from your next placement.",
    prompt('fuse', "Choose a target and place the next fault.", "Hold the enemy in the area until eruption."))

local KEY_GEM = { pips = true, bar = true }

local function build(def, which, ctx)
    local d = def[which]
    if not d then return nil end
    local lines = {
        L('Core Loop', d.core),
        L('How It Scales', d.scale),
        SEP,
    }
    local okL, live
    if d.live then okL, live = pcall(d.live, ctx) end
    local okN, nxt = pcall(d.nxt, ctx)
    if okL and live then lines[#lines + 1] = L('Right Now', live, GOLD) end
    if okN and nxt and nxt ~= '' then lines[#lines + 1] = L('Next Threshold', nxt, GREEN) end
    return lines
end

function M.element(soulKey, which, ctx)
    local def = E[soulKey]
    if not KEY_GEM[which] then return nil end
    if not def then return nil end
    if not def[which] then which = def.pips and 'pips' or 'bar' end
    ctx = ctx or {}
    ctx.kv = ctx.kv or {}
    if soulKey == 'minstrel' and ctx.kv.notes ~= nil then def = resonanceTips end
    if soulKey == 'miragesentinel' and ctx.kv.prepared ~= nil then def = swordTips end
    if soulKey == 'bishop' and which == 'bar' then
        if num(ctx.kv, 'veil_rem') > 0 then def = { bar = veil }
        elseif num(ctx.kv, 'ward_rem') > 0 then def = { bar = bishopWard } end
    end
    return build(def, which, ctx)
end

function M.isWired(soulKey)
    return E[soulKey] ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- ox_buffs status icons
-- ---------------------------------------------------------------------------------------------
function M.buff(b, now, fmtTime)
    local e = b.entry
    local title = e and e.name or ('Effect #' .. tostring(b.iconId))
    local lines = {}
    local rem = b.expiresAt and math.max(0, b.expiresAt - now) or nil
    lines[#lines + 1] = { text = rem and ('Remaining: ' .. fmtTime(rem)) or 'Lasts until removed', color = DIM }
    if e and e.tooltip and e.tooltip ~= '' then
        lines[#lines + 1] = { text = e.tooltip }
    else
        lines[#lines + 1] = { text = 'A custom SoulspireXI effect is active.' }
    end
    if e then
        local who
        if e.isDebuff then who = 'Harmful effect.' elseif e.isShared then who = 'Shared with your party.' else who = 'Affects you.' end
        lines[#lines + 1] = { text = who, color = e.isDebuff and WARN or DIM }
    end
    return title, lines
end

return M

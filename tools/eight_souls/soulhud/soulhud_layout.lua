--[[
* SoulspireXI Soul HUD - bespoke mechanics per Soul (~40 implemented Souls).
*
* build(soulKey, kv, def, rt, role) -> { pips = {...}|nil, bar = {...}|nil }
*   pips = { label, cur, max, gem = 'gold|crimson|azure|emerald|violet', glow = bool,
*            right = 'custom right text'|nil, badge = bool (stance/mode pill) }
*   bar  = { key, label, cur, max|nil(peak-tracked), countdown = bool, fmt = 'sec|num|frac|pct',
*            notches = n, warn = bool, idle = 'text', right = 'custom value text'|nil }
* Souls without a BESPOKE entry (~26 unbuilt Souls) return `{}` so they render only the
* Soul Crystal medallion + compact Soul header pill.
--]]

local M = {}

local ROLE_GEM = { tank = 'azure', healer = 'emerald', support = 'violet', damage = 'crimson' }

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

local function pips(label, cur, max, gem, glow, right)
    return {
        label = label,
        cur   = math.max(0, math.min(max, math.floor((tonumber(cur) or 0) + 0.5))),
        max   = max,
        gem   = gem,
        glow  = glow == true,
        right = right,
    }
end

local function badge(label, right, glow)
    return {
        badge = true,
        label = label,
        right = right or '',
        cur   = glow and 1 or 0,
        max   = 1,
        glow  = glow == true,
    }
end

local function timerBar(key, label, remaining, idle, maxDur)
    return {
        key       = key,
        label     = label,
        cur       = remaining,
        max       = maxDur,
        countdown = true,
        fmt       = 'sec',
        idle      = idle or 'Idle',
    }
end

local WAR_STANCE_NAMES = {
    [0] = 'NO STANCE',
    [1] = 'BERSERK',
    [2] = 'DEFENDER',
    [3] = 'AGGRESSOR',
    [4] = 'RETALIATE',
    [5] = 'RESTRAINT',
}

local BST_BEAST_NAMES = {
    [1] = 'CARRIE',
    [2] = 'GALAHAD',
    [3] = 'RAPHIE',
    [4] = 'SIRAVARDE',
}

local PUP_HEAD_NAMES = {
    [1] = 'HARLEQUIN',
    [2] = 'VALOREDGE',
    [3] = 'SHARPSHOT',
    [4] = 'STORMWAKER',
    [5] = 'SOULSOOTH',
    [6] = 'SPIRITREAV',
}

local BESPOKE = {}

-- Version 1. Positional fields keep OXHD below 224 bytes including the
-- Soul key. A leading dollar marks plain text. Numbers are unsigned base 36.
local fields = {
    scarletweaver = 'count $memory $memory2 memory_time memory_target memory_fixed memory2_fixed'
        .. ' $slot1 slot1_target slot1_next slot1_amount slot1_focus slot1_can_copy'
        .. ' $slot2 slot2_target slot2_next slot2_amount slot2_focus slot2_can_copy'
        .. ' $slot3 slot3_target slot3_next slot3_amount slot3_focus slot3_can_copy',
    trickster = 'heist blame tp_shared hp_shared mp_shared steal1 steal2 steal3 steal4 steal5 steal6'
        .. ' sabotage1 sabotage2 sabotage3 sabotage4 sabotage5 sabotage6 sabotage7 cool1 cool2 cool3 cool4 cool5 cool6 cool7',
    bandit = 'openings laceration fracture debilitation trauma severity fatal_flaw twist dirty ruthless coup',
    phantom = 'gear $coating slip slip_rem $pocket pocket_rem enhanced $trick trick_rem hot_pocket veil shield'
        .. ' evade_cd double_cross mug pilfer_cd mug_cd accomplice_cd',
    templar = 'light effective_light sanctuary hold $shield pulse beacon $beacon_name benediction aegis',
    oathbreaker = 'condemned $condemned_name condemn_rem indict_source $indict_name indict indict_rem steel holy'
        .. ' forsake converted forsake_bonus consecration sanctification communion',
    blackbelt = '$style tp point heavy step pattern sequence boost focus hundred $links $profile full delay',
}
local columns = {}
for key, list in pairs(fields) do
    local defs = {}
    for name in list:gmatch('%S+') do
        local quoted = name:sub(1, 1) == '$'
        defs[#defs + 1] = { key = quoted and name:sub(2) or name, text = quoted }
    end
    columns[key] = defs
end
local bindings = { 'Cure', 'Phalanx', 'Reflect', 'Erase', 'Refresh', 'Haste', 'Ward', 'Quicken', 'Stasis' }
local enhancements = {
    'Haste', 'Refresh', 'Phalanx', 'Regen', 'Protect', 'Shell',
    'Barfire', 'Barblizzard', 'Baraero', 'Barstone', 'Barthunder', 'Barwater',
    'Barsleep', 'Barpoison', 'Barparalyze', 'Barblind', 'Barsilence', 'Barpetrify', 'Barvirus',
}

-- The OXHD bridge delivers the same snapshot every frame until the next
-- server update. Decode it once and never write through to the shared table.
local function arbiterRow(kv, prefix, raw)
    if #raw < 24 then return end
    local function read(a, b) return tonumber(raw:sub(a, b or a), 36) or 0 end
    local mask, names = read(1, 3), {}
    for _, name in ipairs(bindings) do
        local charge = mask % 3
        if charge > 0 then names[#names + 1] = name .. (charge == 2 and ' x2' or '') end
        mask = math.floor(mask / 3)
    end
    kv[prefix] = raw:sub(25)
    kv[prefix .. '_bind'] = table.concat(names, ', ')
    kv[prefix .. '_loan'] = read(4, 5)
    kv[prefix .. '_debt'] = read(6, 9)
    kv[prefix .. '_cap'] = read(10, 13)
    kv[prefix .. '_ticks'] = read(14) % 6
    kv[prefix .. '_paused'] = read(14) >= 6 and 1 or 0
    kv[prefix .. '_active'] = read(15, 16)
    kv[prefix .. '_armed'] = read(17, 18)
    kv[prefix .. '_verdict'] = read(19, 20)
    local nextBuff = enhancements[read(21)]
    kv[prefix .. '_core'] = nextBuff and (nextBuff .. ' ' .. read(22, 24) .. 's') or ''
end

local lastKey, lastPacket, lastValues
local function unpackState(key, packet)
    if key == lastKey and packet == lastPacket then return lastValues end
    local kv = {}
    if type(packet) == 'string' and packet:sub(1, 1) == '1' and #packet <= 224 then
        if key == 'royaltactician' then
            kv.composure = tonumber(packet:sub(2, 4), 36) or 0
            kv.chain = tonumber(packet:sub(5, 5), 36) or 0
            kv.bind_cd = tonumber(packet:sub(6, 6), 36) or 0
            kv.count = math.min(6, tonumber(packet:sub(7, 7), 36) or 0)
            local i = 0
            for line in packet:gmatch(',([^,]+)') do
                if i >= kv.count then break end
                i = i + 1
                arbiterRow(kv, 'ally' .. i, line)
            end
        elseif columns[key] then
            local tokens = (packet .. ','):gmatch('([^,]*),')
            tokens()
            for _, d in ipairs(columns[key]) do
                local token = tokens() or ''
                if d.text then kv[d.key] = token else kv[d.key] = tonumber(token, 36) or 0 end
            end
        end
    end
    lastKey, lastPacket, lastValues = key, packet, kv
    return kv
end

local function clock(n, idle)
    if n <= 0 then return idle or 'Ready' end
    if n >= 60 then return ('%dm%02d'):format(math.floor(n / 60), n % 60) end
    return math.ceil(n) .. 's'
end

local function note(rows, text, right, tone, detail)
    local row = { text = text, right = right, tone = tone, detail = detail }
    rows[#rows + 1] = row
    return row
end

local function meter(key, label, cur, max, notches, right)
    return { key = key, label = label, cur = cur, max = math.max(1, max), fmt = 'num', notches = notches, right = right }
end

local function identifier(kv, label, id)
    local name = str(kv, label)
    if name ~= '' then return name end
    if num(kv, id) > 0 then return '#' .. num(kv, id) end
    return ''
end

-- =============================================================================
-- 1. WAR: commander, berserker, spartan (gladiator)
-- =============================================================================
local commandNames = { [32]='Warcry',[496]='Strike True',[497]='Press the Attack',[498]='Rally',[499]='Defy Adversity',[500]='Fight Through It' }
BESPOKE.commander = function(kv)
    local first=commandNames[num(kv,'shout1')] or 'No command'
    local second=commandNames[num(kv,'shout2')]
    return { pips=badge(first,second or '',second~=nil),
        bar=timerBar('command',first,num(kv,'shout1_rem'),'Ready',60) }
end

BESPOKE.berserker = function(kv)
    local chance=num(kv,'da_chance')
    local overflow=num(kv,'da_overflow')
    return { pips=badge(('Double Attack %d%%'):format(chance),('Overflow +%d'):format(overflow),overflow>0),
        bar=timerBar('surge','Bloodlust Surge',num(kv,'surge_rem'),'Ready',180) }
end

local instincts = { 'Calm', 'Uneasy', 'Threatening', 'Dangerous' }
local pressureTones = { 'dim', 'active', 'threat', 'warn' }
BESPOKE.spartan = function(kv)
    local grit, cost = num(kv,'grit'), tonumber(kv.bg) or 20
    local rem, risk, saved = num(kv,'brace_rem'), num(kv,'bi'), num(kv,'bs')
    local idle = num(kv,'bc') > 0 and 'Recast' or grit < cost and ('Need %d Grit'):format(cost) or 'Ready'
    local label = rem > 0 and num(kv,'bp') == 0 and 'Brace armed' or 'Brace'
    local rows = {}
    if instincts[risk] then
        rows[1] = { text = 'Battle Instinct', right = instincts[risk], tone = pressureTones[risk] }
    end
    local queued = num(kv,'bq')
    if saved > 0 then
        local refund = num(kv,'br')
        local result = ('%d saved'):format(saved)
        if refund > 0 then result = result .. (' +%d Grit'):format(refund) end
        rows[#rows+1] = { text = 'Perfect Brace', right = result, tone = 'active' }
    elseif queued > 0 then
        rows[#rows+1] = { text = queued == 1 and 'Driving Thrust' or 'Sweeping Spear', right = 'Next hit', tone = 'buff' }
    end
    return { pips=badge(('Grit %d/100'):format(grit),('Stored %d'):format(num(kv,'stored')),grit>=cost),
        bar=timerBar('brace',label,rem,idle,5), sight=rows, braceSaved=saved }
end
BESPOKE.gladiator = BESPOKE.spartan

-- =============================================================================
-- 2. MNK: sensei, blackbelt, chiweaver
-- =============================================================================
BESPOKE.sensei = function(kv)
    if kv.opening then
        local opening = num(kv, 'opening')
        local label = opening == 3 and 'Mental' or opening == 2 and 'Physical' or 'Opening'
        local held = num(kv, 'holding')
        local status = num(kv, 'staff') == 0 and 'Equip staff' or held == 1 and 'Holding' or held == 2 and 'Lost hate' or 'Idle'
        local hint = num(kv, 'staff') == 0 and '' or num(kv, 'blast_ready') == 1 and 'Roaring Challenge'
            or held == 2 and "Master's Rebuke" or 'Recast'
        return { pips = badge(status, hint, held == 2),
            bar = timerBar('opening', label, num(kv, 'open_rem'), 'Guard', 5) }
    end
    local staff    = num(kv, 'staff') > 0
    local csRem    = num(kv, 'counter_rem')
    local dodgeRem = num(kv, 'dodge_rem')
    local focusRem = num(kv, 'focus_rem')
    local pcRem    = math.max(num(kv, 'pcounter_rem'), num(kv, 'inner_rem'))
    local stances  = first(kv, 'stances')
    if stances == 0 then
        stances = (csRem > 0 and 1 or 0) + (dodgeRem > 0 and 1 or 0) + (focusRem > 0 and 1 or 0) + (pcRem > 0 and 1 or 0)
    end
    local bar
    if pcRem > 0 then
        bar = timerBar('pc', num(kv, 'inner_rem') > 0 and 'Inner Strength' or 'Perfect Counter', pcRem, 'Idle', 30)
    elseif dodgeRem > 0 or focusRem > 0 then
        bar = timerBar('df', dodgeRem >= focusRem and 'Dodge Riposte' or 'Focus Guard', math.max(dodgeRem, focusRem), 'Idle', 60)
    else
        bar = timerBar('cs', 'Counterstance', csRem, 'Ready', 300)
    end
    return {
        pips = pips('Kata', stances, 4, 'azure', pcRem > 0, staff and 'STAFF ON' or 'NO STAFF'),
        bar  = bar,
    }
end

BESPOKE.blackbelt = function(kv)
    local style, tp = str(kv, 'style'), first(kv, 'tp', 'step_tp')
    local rows, cue, ready = {}, '', false
    if style == 'Dancing Crane' then
        local heavy = num(kv, 'heavy')
        ready = heavy > 0
        cue = ready and ('Impact ' .. clock(heavy)) or 'Follow-Through'
        local feet = str(kv, 'profile')
        note(rows, feet ~= '' and feet or 'Footwear', 'Delay ' .. num(kv, 'delay'), ready and 'active' or nil,
            'Follow-Through primes Heavy Impact for a Kick. A Fist or Impact skill keeps it ready.')
    elseif style == 'Flowing River' then
        ready = num(kv, 'step') > 0
        cue = ready and 'Third Step' or ('Pattern ' .. num(kv, 'pattern') .. '/4')
        local links, full = str(kv, 'links'), num(kv, 'full')
        note(rows, links ~= '' and links or 'Start a sequence', ('%d/3 families'):format(num(kv, 'sequence')), nil,
            'Land a different weapon skill to link its family. Use Fist, Kick and Impact in any order for Perfect Sequence.')
        if full > 0 then note(rows, 'Perfect Sequence', full .. ' rounds', 'buff') end
    else
        local point = num(kv, 'point')
        style, ready = 'Iron Palm', point > 0
        cue = ready and ('Point ' .. clock(point)) or 'Find a point'
        note(rows, 'Pressure Point', ready and 'Spend on a hit' or 'Awaiting a critical', ready and 'active' or 'dim')
    end
    local boost, focus, fists = num(kv, 'boost'), num(kv, 'focus'), num(kv, 'hundred')
    if boost + focus + fists > 0 then
        local active = {}
        if boost > 0 then active[#active + 1] = 'Boost ' .. clock(boost) end
        if focus > 0 then active[#active + 1] = 'Focus ' .. clock(focus) end
        if fists > 0 then active[#active + 1] = 'Fists ' .. clock(fists) end
        note(rows, table.concat(active, '   '), nil, 'buff')
    end
    return {
        pips = badge(style, cue, ready),
        bar = meter('way_tp', 'TP', tp, 3000, 3, tp .. ' / 3000'),
        sight = rows,
    }
end

BESPOKE.chiweaver = function(kv)
    if kv.mode then
        local mode = ({ 'Yang', 'Equilibrium', 'Yin' })[num(kv, 'mode')]
        local chi = num(kv, 'chi_stacks')
        local cleanse = chi >= 80 and 3 or chi >= 50 and 2 or chi >= 25 and 1 or 0
        return { pips = badge(mode, 'Cleanse x' .. cleanse, chi >= 80),
            bar = { key='chi', label='Chi', cur=chi, max=100, fmt='frac', notches=4 } }
    end
    local chi      = first(kv, 'chi_stacks', 'chi')
    local tierPips = (chi >= 100 and 4) or (chi >= 80 and 3) or (chi >= 50 and 2) or (chi >= 25 and 1) or 0
    local hRem     = num(kv, 'harmony_rem')
    local lRem     = num(kv, 'lotus_rem')
    local right    = hRem > 0 and ('HARM ' .. math.ceil(hRem) .. 's')
        or (lRem > 0 and ('LOTUS ' .. math.ceil(lRem) .. 's') or ('CLEANSE x' .. math.min(3, tierPips)))
    return {
        pips = pips('Cleanse', tierPips, 4, 'emerald', chi >= 80, right),
        bar  = { key = 'chi', label = 'Chi Flow', cur = chi, max = 100, fmt = 'frac', idle = '0/100', notches = 4 },
    }
end

-- =============================================================================
-- 3. WHM: bishop
-- =============================================================================
BESPOKE.zealot = function(kv)
    local seal = num(kv, 'seal_rem')
    local recast = num(kv, 'seal_cd')
    local mark = num(kv, 'mark')
    local status = num(kv, 'empower') > 0 and 'EMPOWER' or 'RECOVER'
    if num(kv, 'staff') == 0 then status = 'EQUIP STAFF'
    elseif num(kv, 'stored') > 0 then status = 'SUN STORED'
    elseif num(kv, 'daybreak') > 0 then status = 'DAYBREAK READY'
    elseif mark > 0 then status = 'SUNMARK ' .. mark
    end
    return {
        pips = pips('Consecration', seal > 0 and 1 or 0, 1, 'gold', seal > 0, status),
        bar = seal > 0 and timerBar('seal', 'Consecration', seal, 'Ready', 20)
            or timerBar('seal_cd', 'Consecration Recast', recast, 'Ready', 90),
    }
end

-- Same priority and bit order as the server's Divine Sight snapshot.
local ailments = {
    {'Silence',7}, {'Paralysis',6}, {'Plague',3}, {'Disease',3}, {'Slow',4},
    {'Addle',7}, {'Blind',6}, {'Defense Down',2}, {'VIT Down',2}, {'Poison',5},
    {'Bio',5}, {'Attack Down',1}, {'STR Down',1}, {'Magic Atk Down',7}, {'Weight',4},
}
local otherEffects = {'Doom','Petrification','Curse','Curse II','Bind','Sleep','Sleep II','Magic Def Down'}
local sins = {'Wrath','Pride','Greed','Envy','Gluttony','Sloth','Lust'}
local blessings = {'Attack Up','Defense Up','Refresh','Haste','Regen','Accuracy Up','Fast Cast'}
local blessDetails = {
    '+10% Attack', '+10% Defense', '+3 MP/tick', '+10% Haste',
    '+10 HP/tick', '+15 Accuracy', '+10% Fast Cast',
}
local sinBase = {16, 16, 2, 12, 6, 16, 12}
local sinFmt = {
    '-%d Attack', '-%d Defense', '-%d Refresh', '+%d%% Delay',
    '-%d HP/tick', '-%d Accuracy', '+%d%% WHM MP',
}
local covenants = {'Might','Protection','Wisdom','Life'}

local function sinPenalty(id, relief, stacks)
    local loss = math.ceil(sinBase[id] * (100 - relief) / 100) * (stacks or 1)
    return sinFmt[id]:format(loss)
end

BESPOKE.valkyrie = function(kv)
    local count, limit = num(kv,'sins'), num(kv,'families')
    if limit == 0 then return {} end
    local ready = num(kv,'polearm') == 1
    local relief = num(kv,'relief')
    local lines = {}
    local function line(text, tone, detail)
        lines[#lines+1] = { text=text, tone=tone, detail=detail }
    end
    local hp, mp, tp = str(kv,'bank'):match('^(%d+),(%d+),(%d+)$')
    if hp then line(('Reserves  HP %s%% MP %s%% TP %s%%'):format(hp,mp,tp)) end

    -- Active Sin debuffs on the Intercessor (all families visible, oldest marked).
    local queueIds, order, counts = {}, {}, {}
    for k in str(kv,'queue'):gmatch('[1-7]') do
        local id = tonumber(k)
        queueIds[#queueIds+1] = id
        if not counts[id] then
            counts[id] = 0
            order[#order+1] = id
        end
        counts[id] = counts[id] + 1
    end
    if #queueIds > 0 then
        local oldestId = queueIds[1]
        local qLines = {}
        for i, id in ipairs(queueIds) do
            qLines[#qLines+1] = ('%d. %s (%s)%s'):format(i, sins[id], sinPenalty(id, relief, 1), i == 1 and '  [next]' or '')
        end
        if relief > 0 then qLines[#qLines+1] = ('Burden Bearer relief: -%d%% penalty'):format(relief) end
        line(('Sin Debuffs (%d/%d)  Next: %s'):format(count, limit, sins[oldestId]), 'warn', table.concat(qLines, '\n'))
        for _, id in ipairs(order) do
            local n = counts[id]
            local pen = sinPenalty(id, relief, n)
            local stack = n > 1 and (' x' .. n) or ''
            local det = { sins[id] .. stack .. ': ' .. pen .. (n > 1 and (' (' .. sinPenalty(id, relief, 1) .. ' per stack)') or '') }
            if n > 1 then det[#det+1] = 'Each stack adds its burden penalty until released.' end
            if id == oldestId then det[#det+1] = 'Oldest Sin: released next by Purification, Expiation or Spear of Atonement.' end
            line((id == oldestId and '> ' or '  ') .. sins[id] .. stack .. '   ' .. pen, 'warn', table.concat(det, '\n'))
        end
    end

    -- Active regular ailments/debuffs on the Intercessor itself.
    local selfHex = str(kv,'self')
    if selfHex ~= '' then
        local smask = tonumber(selfHex, 16) or 0
        local selfAll = {}
        for i, a in ipairs(ailments) do
            if math.floor(smask / 2^(i-1)) % 2 == 1 then selfAll[#selfAll+1] = a[1] end
        end
        for i, effect in ipairs(otherEffects) do
            if math.floor(smask / 2^(14+i)) % 2 == 1 then selfAll[#selfAll+1] = effect end
        end
        if #selfAll > 0 then
            local extra = #selfAll > 1 and (' +' .. (#selfAll-1)) or ''
            local det = table.concat(selfAll, ', ') .. '\nActive debuffs on you (cannot Absolve self)'
            line('You (debuff)  ' .. selfAll[1] .. extra, 'warn', det)
        end
    end

    -- Active ally blessings granted by eating their Sin via Absolve / Mass Absolution.
    local blessRows, blessTotal = {}, 0
    for name, pairsStr in str(kv,'bless'):gmatch('([%w_%-]+):([%x]+)') do
        local tags, det = {}, {}
        for idStr, remHex in pairsStr:gmatch('([1-7])(%x%x)') do
            local bId, rem = tonumber(idStr), tonumber(remHex, 16)
            if bId and blessings[bId] and rem and rem > 0 then
                tags[#tags+1] = ('%s %ds'):format(blessings[bId], rem)
                det[#det+1] = ('%s (%s) - %ds  [from %s]'):format(blessings[bId], blessDetails[bId], rem, sins[bId])
                blessTotal = blessTotal + 1
            end
        end
        if #tags > 0 then
            local summary = #tags == 1 and tags[1]
                or (#tags == 2 and (tags[1] .. ', ' .. tags[2]) or (tags[1] .. ' +' .. (#tags - 1)))
            blessRows[#blessRows+1] = { text = '+ ' .. name .. '   ' .. summary, detail = table.concat(det, '\n') }
        end
    end
    if #blessRows > 0 then
        line(('Ally Blessings   %d active'):format(blessTotal), 'buff')
        for _, br in ipairs(blessRows) do
            line(br.text, 'buff', br.detail)
        end
    end

    local draw = num(kv,'draw')
    local hint = not ready and 'Equip polearm' or count >= limit and 'Release a Sin'
        or draw > 0 and ('Absolve draws ' .. draw) or 'Nothing in reach'
    line('Divine Sight     ' .. hint, draw > 0 and 'active' or 'dim')
    for name, bits, pick in str(kv,'sight'):gmatch('([%w_%-]+):(%x%x%x%x%x%x)(%x)') do
        local mask, selected = tonumber(bits,16), tonumber(pick,16)
        local all, details = {}, {}
        for i, a in ipairs(ailments) do
            if math.floor(mask / 2^(i-1)) % 2 == 1 then
                all[#all+1] = a[1]
                details[#details+1] = a[1] .. ' -> ' .. blessings[a[2]] .. ' / ' .. sins[a[2]]
            end
        end
        local eligible = #all > 0
        for i, effect in ipairs(otherEffects) do
            if math.floor(mask / 2^(14+i)) % 2 == 1 then
                all[#all+1] = effect
                details[#details+1] = effect .. ' (cannot absorb)'
            end
        end
        local extra = #all > 1 and (' +' .. (#all-1)) or ''
        local suffix = not eligible and ' (ineligible)' or mask >= 8388608 and ' (far)' or not ready and '' or selected == 0 and ' (no room)' or ''
        local a = ailments[selected]
        line((a and '> ' or '') .. name .. '   ' .. (a and a[1] or all[1] or '') .. extra .. suffix,
            a and 'active' or 'dim', table.concat(details,'\n'))
        if a then line('    Ally: ' .. blessings[a[2]] .. '   You: ' .. sins[a[2]]) end
    end
    return {
        pips = badge('Covenant', ready and (covenants[num(kv,'cov')] or 'None') or 'EQUIP POLEARM', false),
        bar = { key='sins', label='Sins', cur=count, max=limit, fmt='frac', notches=limit, warn=count>=limit },
        sight = lines,
    }
end

BESPOKE.bishop = function(kv)
    local grace   = num(kv, 'grace')
    local solace  = math.floor(num(kv, 'solace'))
    local vRem    = num(kv, 'veil_rem')
    local wRem    = num(kv, 'ward_rem')
    local gRem    = num(kv, 'grace_rem')
    local right   = solace == 1 and 'SOLACE ON' or (solace == 2 and 'MISERY ON' or string.format('GRACE %d/3', grace))
    local bar
    if vRem > 0 then
        bar = timerBar('veil', 'Divine Veil', vRem, 'Idle', math.max(vRem, num(kv, 'veil_dur'), 10))
    elseif wRem > 0 then
        bar = timerBar('ward', 'Ward', wRem, 'Idle', 20)
    else
        bar = timerBar('grace', 'Sacred Grace', gRem, '0/3', 30)
    end
    return {
        pips = pips('Grace', grace, 3, 'emerald', grace >= 3, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 4. BLM: necromancer
-- =============================================================================
BESPOKE.astromancer = function(kv)
    local elements = { 'FIRE', 'ICE', 'WIND', 'EARTH', 'THUNDER', 'WATER' }
    local nextSpellNames = {
        { 'Cinder', 'Ember', 'Wildfire', 'Inferno', 'Solar Flare', 'Supernova' },
        { 'Rime', 'Frostbite', 'Glacier', 'Whiteout', 'Rimefall', 'Zero Point' },
        { 'Gale', 'Squall', 'Cyclone', 'Tempest', 'Skybreak', 'Skyfall' },
        { 'Pebble', 'Tremor', 'Rupture', 'Cataclysm', 'Earthrend', 'Worldsplit' },
        { 'Spark', 'Arc Flash', 'Thunderbolt', 'Supercell', 'Thunderstar', 'Wrathbolt' },
        { 'Ripple', 'Torrent', 'Deluge', 'Tsunami', 'Maelstrom', 'Abyssal Tide' },
    }
    local rbRem     = num(kv, 'rb_rem')
    local rbPen     = num(kv, 'rb_pen')
    local rbTick    = num(kv, 'rb_tick')
    local rbSnap    = num(kv, 'rb_snap')
    local rbGranted = num(kv, 'rb_granted')
    local rbTotal   = num(kv, 'rb_total')
    if rbRem > 0 then
        local pen = rbPen > 0 and rbPen or 150
        local totalMp = rbTotal > 0 and rbTotal or (rbSnap > 0 and math.floor(rbSnap * 50 / 100) or 0)
        local tickText, rightText
        if rbSnap > 0 and (rbSnap * 5) % 100 ~= 0 then
            -- Fractional snapshot (e.g. 870 MaxMP -> 43.5/3s, alternating +43/+44 -> exact 435 MP total)
            local rateFmt = ((rbSnap * 5) % 10 == 0) and string.format('%.1f', rbSnap * 0.05) or string.format('%.2f', rbSnap * 0.05)
            local nextPart = rbTick > 0 and string.format(' · Next +%d', rbTick) or ''
            local progPart = totalMp > 0 and string.format(' (%d/%d)', rbGranted, totalMp) or ''
            tickText  = string.format('MP Recovery +%s / 3s%s%s', rateFmt, nextPart, progPart)
            rightText = rbTick > 0 and string.format('Next +%d (%ds)', rbTick, rbRem) or string.format('+%s / 3s (%ds)', rateFmt, rbRem)
        else
            local exactTick = rbTick > 0 and rbTick or (rbSnap > 0 and math.floor(rbSnap * 5 / 100) or 0)
            local progPart  = totalMp > 0 and string.format(' (%d/%d)', rbGranted, totalMp) or ''
            tickText  = string.format('MP Recovery +%d / 3s%s', exactTick, progPart)
            rightText = string.format('+%d / 3s (%ds)', exactTick, rbRem)
        end
        return {
            pips = badge(string.format('ASTRAL REBIRTH — %ds', rbRem), string.format('Casting Time +%d%%', pen), true),
            bar  = {
                key       = 'rebirth',
                label     = tickText,
                cur       = rbRem,
                max       = 30,
                countdown = true,
                fmt       = 'sec',
                warn      = pen >= 150,
                idle      = 'Ready',
                right     = rightText,
            },
        }
    end

    local elemIdx    = num(kv, 'element')
    local element    = elements[elemIdx]
    local stage      = num(kv, 'stage')
    local cont       = num(kv, 'continuation')
    local level      = num(kv, 'level')
    if level <= 0 then level = 75 end
    local maxStage   = level >= 30 and 5 or 4
    local chainRem   = num(kv, 'chain_rem')
    local recovery   = num(kv, 'recovery_cd')
    local saturation = num(kv, 'sat_rem')
    local aether     = num(kv, 'aether_cd')
    local resolvePct = num(kv, 'resolve_pct')
    local weBonus    = kv and kv.we_bonus ~= nil and tonumber(kv.we_bonus) or nil

    local status
    if cont == 2 then
        if weBonus ~= nil and weBonus >= 0 then
            status = string.format('WORLD ENDER +%d%%', weBonus)
        elseif weBonus ~= nil and weBonus < 0 then
            status = 'WORLD ENDER · NEED 30% MP'
        else
            status = 'WORLD ENDER'
        end
    elseif cont == 1 then
        status = 'STARFALL READY'
    elseif element then
        local names = nextSpellNames[elemIdx]
        local nextIdx = stage + 1
        if nextIdx == 5 and maxStage == 4 then nextIdx = 6 end
        local nextName = names and names[nextIdx] or ''
        status = nextName ~= '' and string.format('%s · NEXT %s', element, nextName) or element
        if chainRem > 0 then
            status = string.format('%s (%ds)', status, chainRem)
        end
    else
        status = 'UNCOMMITTED · MB +2'
    end
    if resolvePct > 0 then
        status = string.format('%s · RES -%d%%', status, resolvePct)
    end
    if saturation > 0 then
        status = string.format('%s · SAT %ds', status, saturation)
    end

    local label    = cont > 0 and 'Continuation' or 'Elemental Stage'
    local cur      = cont > 0 and cont or math.min(stage, maxStage)
    local maxP     = cont > 0 and 2 or maxStage

    local bar
    if cont > 0 and chainRem > 0 then
        bar = timerBar('chain', cont == 2 and 'World Ender Window' or 'Starfall Window', chainRem, 'Idle', 30)
    elseif recovery > 0 then
        bar = timerBar('ancient', 'Finisher Recovery', recovery, 'Ready', 18)
    elseif chainRem > 0 then
        bar = timerBar('chain', 'Chain Timer', chainRem, 'Idle', 30)
    else
        bar = timerBar('aether', 'Aether Draw', aether, 'Ready', 90)
    end

    return {
        pips = pips(label, cur, maxP, cont > 0 and 'amber' or 'azure', cont > 0 or stage >= maxStage, status),
        bar  = bar,
    }
end

BESPOKE.channeler = function(kv)
    local pri      = str(kv, 'primary')
    if pri == '' then pri = 'preservation' end
    local sec      = str(kv, 'secondary')
    local tor      = str(kv, 'torrent')
    local rxCd     = num(kv, 'rx_cd')
    local convRem  = num(kv, 'conv_rem')
    local allyKind = str(kv, 'ally_kind')
    local allyRem  = num(kv, 'ally_rem')
    local enmKind  = str(kv, 'enemy_kind')
    local enmRem   = num(kv, 'enemy_rem')

    local shortCur = { destruction = 'DEST', restoration = 'REST', replenishment = 'REPL', preservation = 'PRES' }
    local curTag = shortCur[pri] or pri:upper()
    if sec ~= '' then
        curTag = curTag .. '/' .. (shortCur[sec] or sec:upper())
    end
    local torTag = (tor == 'cascade' and 'CASC') or (tor == 'torrent' and 'TORR') or 'IDLE'
    if tor == 'cascade' and num(kv, 'echo') > 0 then torTag = 'ECHO' end
    local cdTag  = rxCd > 0 and string.format('CD %ds', rxCd) or 'RX RDY'

    -- Two stable event slots: zero stale display when rem <= 0
    local aTxt = (allyRem > 0 and allyKind ~= '') and string.format('%s %ds', allyKind:upper():sub(1, 5), allyRem) or 'Quiet'
    local eTxt = (enmRem > 0 and enmKind ~= '') and string.format('%s %ds', enmKind:upper():sub(1, 5), enmRem) or 'Quiet'

    local rightText = string.format('A:%s  E:%s  %s', aTxt, eTxt, cdTag)
    local liveCount = ((allyRem > 0 and allyKind ~= '') and 1 or 0) + ((enmRem > 0 and enmKind ~= '') and 1 or 0)
    local headerLabel = torTag=='IDLE' and ('OFF · '..curTag) or (torTag..' · '..curTag)
    local gem = ({destruction='crimson',restoration='emerald',replenishment='violet',preservation='azure'})[pri] or 'violet'

    local bar
    if convRem > 0 then
        bar = timerBar('chn_conv', 'Absolute Convergence', convRem, 'Idle', 30)
    elseif enmRem > 0 and (allyRem <= 0 or enmRem < allyRem) then
        bar = timerBar('chn_enemy', 'Enemy: ' .. enmKind, enmRem, 'Quiet', 8)
    elseif allyRem > 0 then
        bar = timerBar('chn_ally', 'Ally: ' .. allyKind, allyRem, 'Quiet', 8)
    else
        bar = timerBar('chn_rx', 'Reaction Cooldown', rxCd, 'Ready', 5)
    end

    return {
        pips = pips(headerLabel, liveCount, 2, gem, liveCount > 0 or convRem > 0, rightText),
        bar  = bar,
    }
end

BESPOKE.necromancer = function(kv)
    local names = { 'WIGHT', 'LICH', 'CORSE', 'DULLAHAN', 'GRAVEHOUND', 'BHOOT', 'DRAUGAR', 'VAMPIRE' }
    local short = { [2] = 'LIC', [3] = 'COR', [5] = 'HND', [7] = 'DRA' }
    local mode = str(kv, 'thrall_mode'):upper()
    local lead = names[num(kv, 'thrall_id')]
    if mode == 'WARRIOR' then lead = 'DULLAHAN'
    elseif mode == 'MAGE' then lead = 'CORSE'
    elseif mode ~= '' and mode ~= 'NONE' then lead = mode end
    local hp = num(kv, 'thrall_hpp')
    local ready = not lead and num(kv, 'reanimate_ready') > 0
    local rem = num(kv, 'reanimate_rem')
    local orders = str(kv, 'orders'):upper()
    local members = {}
    for id, value in str(kv, 'sq'):gmatch('(%d+):(%d+)') do
        local tag = short[tonumber(id)]
        if tag and #members < 2 then
            members[#members + 1] = ('%s %d%%'):format(tag, math.min(100, tonumber(value)))
        end
    end
    local title = lead or (ready and 'REANIMATE READY' or 'NO UNDEAD')
    local right = ready and ('%ds'):format(rem) or 'RAISE UNDEAD'
    local label = ready and 'Reanimate' or 'Lead HP'
    if lead then
        right = orders ~= '' and orders or 'ACTIVE'
        if lead == 'LICH' or lead == 'CORSE' then
            label = ('HP / MP %d%%'):format(num(kv, 'thrall_mpp'))
        end
        if #members > 0 then
            title = lead .. ' ' .. right
            right = table.concat(members, '  ')
        elseif orders ~= 'MUSTER' and str(kv, 'active_buffs') ~= '' then
            title = lead .. ' ' .. right
            right = str(kv, 'active_buffs')
        end
    end
    return {
        pips = badge(title, right, lead ~= nil or ready),
        bar = {
            key = 'thrall', label = label,
            cur = ready and math.min(100, math.floor(rem * 100 / 120)) or hp,
            max = 100, fmt = 'pct', idle = 'Offline',
            warn = (hp > 0 and hp < 25) or ready,
        },
    }
end

-- =============================================================================
-- 5. RDM: crimsonduelist
-- =============================================================================
BESPOKE.scarletweaver = function(kv)
    local rows, count = {}, math.min(3, num(kv, 'count'))
    local memory, second = str(kv, 'memory'), str(kv, 'memory2')
    local cue = memory ~= '' and memory or 'Cast an element'
    if second ~= '' then cue = cue .. ' + ' .. second end
    for i = 1, count do
        local k = 'slot' .. i
        local wait, amount = num(kv, k .. '_next'), num(kv, k .. '_amount')
        local focus, copy = num(kv, k .. '_focus') == 1, num(kv, k .. '_can_copy') == 1
        local detail = ('Target #%d. %d damage remains in the fusion.'):format(num(kv, k .. '_target'), amount)
            .. '\n' .. (focus and 'Your sword controls this fusion.' or 'Use Arcane Focus to select another fusion.')
            .. '\n' .. (copy and 'Reverberation needs an open slot.' or 'This fusion cannot be copied again.')
        local row = note(rows, str(kv, k), amount .. ' HP   ' .. clock(wait, 'Now'), focus and 'active' or nil, detail)
        row.focus, row.copy = focus, copy
    end
    if second ~= '' then
        note(rows, 'Refract reserves', num(kv, 'memory_fixed') .. ' + ' .. num(kv, 'memory2_fixed') .. ' HP', 'buff',
            memory .. ' and ' .. second .. ' remain in order. Each reserve applies once.')
    end
    return {
        pips = pips('Fusions', count, 3, 'violet', count == 3, cue),
        bar = meter('fusion_memory', second ~= '' and 'Reserved imprints' or 'Spell memory',
            num(kv, 'memory_time'), 60, 0, clock(num(kv, 'memory_time'), 'Empty')),
        sight = rows,
    }
end

BESPOKE.oathbreaker = function(kv)
    local rows, strength = {}, num(kv, 'indict')
    local source = identifier(kv, 'indict_name', 'indict_source')
    local mark, duration = identifier(kv, 'condemned_name', 'condemned'), num(kv, 'condemn_rem')
    local forsake = num(kv, 'forsake')
    if mark ~= '' and duration > 0 then
        note(rows, 'Condemned   ' .. mark, clock(duration), 'active',
            'Final Verdict gains damage against this target and leaves the mark intact.')
    end
    local attack = num(kv, 'converted')
    note(rows, 'DEF to Attack   +' .. attack, forsake > 0 and ('Forsake ' .. clock(forsake)) or 'Armor',
        forsake > 0 and 'warn' or 'dim', 'Only equipped bonuses convert. Forsake adds '
        .. num(kv, 'forsake_bonus') .. '% to the main Light portion of a sword strike.')
    note(rows, 'Steel ' .. num(kv, 'steel'), 'Light ' .. num(kv, 'holy'), nil,
        'The last damaging sword action. Light includes Divine Indictment if the hit spent it.')
    local communion = num(kv, 'communion')
    if communion > 0 or num(kv, 'consecration') + num(kv, 'sanctification') > 0 then
        note(rows, 'Blessings ' .. num(kv, 'consecration') .. ' / ' .. num(kv, 'sanctification'),
            'Communion ' .. clock(communion, 'Off'), 'buff', 'Ranks show Consecration followed by Sanctification.')
    end
    return {
        pips = badge('Indictment', strength > 0 and (strength .. '% ready') or 'Waiting', strength > 0),
        bar = timerBar('indict', source ~= '' and source:sub(1, 19) or 'Retaliation', num(kv, 'indict_rem'), 'No charge', 30),
        sight = rows,
    }
end

BESPOKE.phantom = function(kv)
    local rows, gear = {}, num(kv, 'gear') == 1
    local slip, hot = num(kv, 'slip'), num(kv, 'hot_pocket')
    local stored, active = str(kv, 'pocket'), str(kv, 'trick')
    local coating = str(kv, 'coating')
    if not gear then
        note(rows, 'Dagger + crossbow', 'Check Ammo / Sub', 'warn',
            'Put ordinary bolts in Ammo. Leave Sub empty or equip a status bolt there.')
    end
    if stored ~= '' then
        note(rows, 'Pocket   ' .. stored .. (num(kv, 'enhanced') > 0 and ' +' or ''),
            clock(num(kv, 'pocket_rem'), 'Spent'), 'buff', 'Use Fence before this trick expires.')
    end
    if active ~= '' then
        local shield = num(kv, 'shield')
        note(rows, 'Active   ' .. active, (shield > 0 and shield .. ' HP   ' or '') .. clock(num(kv, 'trick_rem'), 'Spent'), 'active')
    end
    if num(kv, 'veil') > 0 then note(rows, "Viper's Veil", clock(num(kv, 'veil')), 'buff') end
    note(rows, 'Pilfer ' .. clock(num(kv, 'pilfer_cd')), 'Mug ' .. clock(num(kv, 'mug_cd')), hot > 0 and 'active' or nil,
        'A pocketed trick and the current defense have separate timers. Hot Pocket strengthens a timely Pilfer.')
    note(rows, 'Accomplice ' .. clock(num(kv, 'accomplice_cd')), 'Evade ' .. clock(num(kv, 'evade_cd')))
    local bar = hot > 0 and timerBar('hot_pocket', 'Hot Pocket', hot, 'Closed', 6)
        or timerBar('slip', 'Slip', num(kv, 'slip_rem'), 'No stacks', 15)
    return {
        pips = pips('Slip', slip, 3, 'azure', hot > 0, gear and (coating .. '   ' .. num(kv, 'double_cross') .. '% pair') or 'Check loadout'),
        bar = bar, sight = rows,
    }
end

local theftTypes = { 'Strength', 'Protection', 'Precision', 'Fortune', 'Resolve' }
local traps = { 'Rigged Blade', 'Sleight of Hand', 'Underhanded Strike', 'Distracting Flourish',
                'False Promise', 'Double Cross', 'Expose the Fraud' }

BESPOKE.trickster = function(kv)
    local rows, thefts, sabotage = {}, {}, 0
    local momentum, heist = num(kv, 'steal6'), num(kv, 'heist')
    for i, name in ipairs(theftTypes) do
        local remaining = num(kv, 'steal' .. i)
        if remaining > 0 then thefts[#thefts + 1] = name .. ' ' .. clock(remaining) end
    end
    if #thefts > 0 then
        note(rows, table.concat(thefts, '   '), nil, 'buff',
            'The oldest of three thefts expires on a fourth choice. Momentum has its own slot.')
    else
        note(rows, 'Choose a stat to steal', '0 / 3', 'dim')
    end
    for i, name in ipairs(traps) do
        local remaining, cool = num(kv, 'sabotage' .. i), num(kv, 'cool' .. i)
        if remaining > 0 then
            sabotage = sabotage + 1
            local right = (cool > 0 and 'Next ' .. clock(cool) or 'Armed') .. '   ' .. clock(remaining)
            note(rows, name, right, cool > 0 and 'dim' or 'active',
                'The last timer is the mark duration. The trigger must be ready when the enemy acts.').trap = true
        end
    end
    if sabotage == 0 then note(rows, 'Sabotage', '0 / 2', 'dim') end
    note(rows, 'Shared', ('%d TP   %d HP   %d MP'):format(num(kv, 'tp_shared'), num(kv, 'hp_shared'), num(kv, 'mp_shared')))
    local blame = num(kv, 'blame')
    if blame > 0 then note(rows, 'Pass the Blame', clock(blame), 'active') end
    return {
        pips = pips('Thefts', #thefts, 3, 'violet', heist > 0,
            heist > 0 and 'Grand Heist ' .. clock(heist) or (sabotage .. ' / 2 sabotage')),
        bar = timerBar('momentum', 'Momentum', momentum, 'Inactive', 90),
        sight = rows,
    }
end

local woundNames = { 'laceration', 'fracture', 'debilitation', 'trauma' }
local woundTags = { 'Lac', 'Frac', 'Debil', 'Trauma' }
local opportunities = { 'Over', 'Expo', 'Dist', 'Exh', 'Pred', 'Unbal' }
local preparedNames = { 'twist', 'dirty', 'ruthless', 'coup' }
local preparedLabels = { 'Twist', 'Dirty', 'Ruthless', 'Coup' }

BESPOKE.bandit = function(kv)
    local rows, mask = {}, num(kv, 'openings')
    local severity, fatal = num(kv, 'severity'), num(kv, 'fatal_flaw') == 1
    local ranks, windows, prep, count = {}, {}, {}, 0
    for i, field in ipairs(woundNames) do
        local rank = num(kv, field)
        ranks[i] = { label = woundTags[i] .. ' ' .. rank, active = rank > 0, full = rank == 3 }
        prep[i] = { label = preparedLabels[i], active = num(kv, preparedNames[i]) > 0 }
    end
    for i, name in ipairs(opportunities) do
        local active = math.floor(mask / 2 ^ (i - 1)) % 2 == 1
        windows[i] = { label = name, active = active }
        if active then count = count + 1 end
    end
    note(rows, 'Injuries', nil, nil, 'Laceration, Fracture, Debilitation and Trauma each reach rank three.').chips = ranks
    note(rows, 'Openings', nil, nil, 'Overextended feeds Rend. Distracted and Predictable feed Splinter.'
        .. '\nExposed and Unbalanced feed Cheap Shot. Exhausted feeds Aggravate.').chips = windows
    note(rows, 'Prepared actions', nil, nil, 'Twist the Knife, Play Dirty, Ruthless Intent and Coup de Grace wait on this enemy.').chips = prep
    return {
        pips = badge(fatal and 'Fatal Flaw' or 'Openings', count .. ' / 6', fatal),
        bar = meter('severity', 'Injury ranks', severity, 12, 12, severity .. ' / 12'),
        sight = rows,
    }
end

BESPOKE.royaltactician = function(kv)
    local rows, debt, cap, prepared = {}, 0, 0, 0
    for i = 1, math.min(6, num(kv, 'count')) do
        local k = 'ally' .. i
        local name, bound = str(kv, k), str(kv, k .. '_bind')
        local owed, limit, ticks = num(kv, k .. '_debt'), num(kv, k .. '_cap'), num(kv, k .. '_ticks')
        local armed, active, loan = num(kv, k .. '_armed'), num(kv, k .. '_active'), num(kv, k .. '_loan')
        local verdict, paused = num(kv, k .. '_verdict'), num(kv, k .. '_paused') > 0
        debt, cap = debt + owed, cap + limit
        local tags, timers, info = {}, {}, {}
        for item in bound:gmatch('[^,]+') do
            tags[#tags + 1] = item:match('%a%a?%a?') .. (item:find('x2', 1, true) and '+' or '')
            prepared = prepared + 1
        end
        if #tags > 0 then info[#info + 1] = 'Bound ' .. bound end
        if loan > 0 or verdict > 0 then
            timers[#timers + 1] = 'Loan ' .. clock(math.max(loan, verdict))
            info[#info + 1] = 'Early use adds the full next cooldown and any surcharge to the remaining time.'
            if verdict > 0 then info[#info + 1] = 'Extra Verdict loan ends in ' .. clock(verdict) end
        end
        if ticks > 0 then
            timers[#timers + 1] = ('%d HP / %d ticks'):format(owed, ticks)
            info[#info + 1] = ('%d HP remains over %d ticks. Next payment %d HP.'):format(owed, ticks, math.ceil(owed / ticks))
        elseif active > 0 then
            timers[#timers + 1] = owed .. '/' .. limit .. ' ' .. clock(active)
            info[#info + 1] = 'Stasis collects damage for ' .. clock(active) .. '. Healing pays the balance first.'
        elseif armed > 0 then
            timers[#timers + 1] = 'Armed ' .. clock(armed)
            info[#info + 1] = 'Stasis will activate on the next hostile hit.'
        end
        if paused then info[#info + 1] = 'Forethought pauses preparation timers. Repayment and Verdict keep running.' end
        local core = str(kv, k .. '_core')
        if core ~= '' then info[#info + 1] = 'Next enhancement to expire is ' .. core end
        local short = table.concat(tags, ' ', 1, math.min(3, #tags))
        if #tags > 3 then short = short .. ' +' .. (#tags - 3) end
        local title = (paused and 'II ' or '') .. name .. (#tags > 0 and '   ' .. short or '')
        local status = #timers > 0 and table.concat(timers, '   ') or (core ~= '' and core or 'Open')
        note(rows, title, status, ticks > 0 and 'warn' or active > 0 and 'active' or paused and 'dim' or nil,
            #info > 0 and table.concat(info, '\n') or 'No bindings, loans or deferred damage on this ally.')
    end
    local bind = num(kv, 'bind_cd')
    local timing = num(kv, 'chain') > 0 and ('Chain ' .. clock(num(kv, 'chain'))) or ('Bind ' .. clock(bind))
    local bar = cap > 0 and meter('balance', 'Deferred HP', debt, cap, 0, debt .. ' / ' .. cap)
        or timerBar('composure', 'Composure', num(kv, 'composure'), 'Idle', 7200)
    return { pips = badge(prepared .. (prepared == 1 and ' binding' or ' bindings'), timing, debt > 0), bar = bar, sight = rows }
end

BESPOKE.crimsonduelist = function(kv)
    local hexes     = num(kv, 'hexes')
    local fencer    = num(kv, 'fencer') > 0
    local flowRem   = num(kv, 'flow_rem')
    local flecheRem = num(kv, 'fleche_rem')
    local right     = fencer and ('HEX -' .. (hexes * 5) .. '%') or '1H SWORD'
    local bar
    if flowRem > 0 then
        bar = timerBar('flow', 'Crimson Flow', flowRem, 'Idle', 6)
    elseif flecheRem > 0 then
        bar = timerBar('fleche', 'Crimson Fleche', flecheRem, 'Idle', 6)
    elseif num(kv, 'rose') > 0 then
        bar = { key = 'rose', label = 'Roseguard', cur = num(kv, 'rose'), fmt = 'num', idle = 'Idle' }
    elseif num(kv, 'ward') > 0 then
        bar = { key = 'ward', label = 'Thorn Ward', cur = num(kv, 'ward'), fmt = 'num', idle = 'Idle' }
    else
        bar = { key = 'skin', label = 'Stoneskin', cur = num(kv, 'stoneskin'), fmt = 'num', idle = 'Idle' }
    end
    return {
        pips = pips('Thorns', num(kv, 'thorns'), 5, 'crimson', num(kv, 'thorns') >= 5, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 6. PLD: aegistemplar (defender), templar
-- =============================================================================
BESPOKE.aegistemplar = function(kv)
    local zeal  = num(kv, 'zeal')
    local cRem  = num(kv, 'consec_rem')
    local rRem  = num(kv, 'retrib_rem')
    local zRem  = num(kv, 'zeal_rem')
    local debt = num(kv, 'debt_rem')
    local vow = num(kv, 'vow_rem')
    local right = vow > 0 and ('Shelter %ds'):format(vow) or debt > 0 and ('Debt Repaid %ds'):format(debt) or nil
    local bar
    if cRem > 0 then
        bar = timerBar('consec', 'Consecration', cRem, 'Idle', 10)
    elseif rRem > 0 then
        local duration = num(kv, 'retrib_dur')
        bar = timerBar('retrib', 'Holy Retribution', rRem, 'Idle', duration > 0 and duration or nil)
    else
        bar = timerBar('zeal', 'Aegis Zeal', zRem, 'Idle', 30)
    end
    return {
        pips = pips('Zeal', zeal, 5, 'gold', zeal >= 5, right),
        bar  = bar,
    }
end
BESPOKE.defender = BESPOKE.aegistemplar

local sanctuaries = { 'Grace', 'Resolve', 'Purity', 'Deliverance' }

BESPOKE.templar = function(kv)
    local rows, light = {}, num(kv, 'light')
    local mode, shield = sanctuaries[num(kv, 'sanctuary')] or 'Grace', str(kv, 'shield')
    local hold, nextPulse = num(kv, 'hold'), num(kv, 'pulse')
    local beacon = identifier(kv, 'beacon_name', 'beacon')
    local emergency, aegis = num(kv, 'benediction'), num(kv, 'aegis')
    local equipped = shield ~= '' and shield ~= 'none'
    local phase = light >= 75 and 'Divine' or light >= 50 and 'Radiant' or light >= 25 and 'Illuminated' or 'Kindled'
    local cue = equipped and (shield .. (nextPulse > 0 and ' ' .. clock(nextPulse) or '')) or 'Check gear'
    if not equipped then note(rows, 'Equip a club and shield', nil, 'warn') end
    if emergency > 0 then
        note(rows, 'All sanctuaries   100 Light', clock(emergency), 'active',
            'Benediction temporarily gives full Light. The gauge keeps showing how much you earned.')
    end
    if light > 0 then
        note(rows, 'Natural Light', hold > 0 and 'Fades in ' .. clock(hold) or 'Fading 2 / sec', hold > 0 and 'dim' or 'warn')
    end
    if beacon ~= '' then note(rows, 'Beacon', beacon, 'buff', 'Reserves the next shield pulse for this injured ally.') end
    if aegis > 0 then note(rows, "Crusader's Aegis", clock(aegis), 'active') end
    return {
        pips = badge(mode, cue, emergency > 0 or aegis > 0),
        bar = meter('light', phase .. ' Light', light, 100, 4, light .. ' / 100'),
        sight = rows,
    }
end

-- =============================================================================
-- 7. DRK: dreadnought
-- =============================================================================
BESPOKE.reaper = function(kv)
    local recovery = num(kv, 'recovery')
    local rounds = num(kv, 'enemy_rounds')
    local cooldown = num(kv, 'finality_cd')
    local bar = recovery > 0 and timerBar('opening', 'Recovery', recovery, 'Closed', 5)
        or timerBar('finality', 'Finality', cooldown, 'Ready', 16)
    local label = recovery > 0 and (cooldown > 0 and ('FINALITY %ds'):format(math.ceil(cooldown)) or 'FINALITY READY')
        or ('ENEMY ROUNDS %d/6'):format(rounds)
    return { pips = pips('Enemy Rounds', recovery > 0 and 6 or rounds, 6, 'crimson', recovery > 0 and cooldown == 0, label), bar = bar }
end

BESPOKE.scourge = function(kv)
    local names = { 'Withering', 'Ash', 'Famine' }
    local curse = num(kv, 'curse_rem')
    local ward = num(kv, 'ward_rem')
    local cooldown = num(kv, 'curse_cd')
    local rite = num(kv, 'rite_cd')
    local bar = timerBar('curse', 'Curse Recast', cooldown, 'Ready', 12)
    if ward > 0 then
        bar = timerBar('ward', (names[num(kv, 'ward_kind')] or 'Immunity') .. ' Ward', ward, 'Spent', 8)
    elseif curse > 0 then
        bar = timerBar('curse', names[num(kv, 'curse_kind')] or 'Curse', curse, 'Expired', 24)
    end
    local label = (cooldown > 0 and ('CURSE %ds'):format(math.ceil(cooldown)) or 'CURSE READY')
        .. (rite > 0 and ('  RITE %ds'):format(math.ceil(rite)) or '  RITE READY')
    return { pips = pips('Curse', curse > 0 and 1 or 0, 1, 'crimson', ward > 0, label), bar = bar }
end

BESPOKE.dreadnought = function(kv)
    local tithe  = num(kv, 'tithe')
    local reap   = num(kv, 'reap_rem')
    local bRem   = num(kv, 'bastion_rem')
    local cRem   = num(kv, 'carapace_rem')
    local spikes = num(kv, 'spikes_hp')
    local spite  = num(kv, 'spite_rem')
    local right  = spite > 0 and ('SPITE %ds'):format(spite)
        or reap > 0 and ('REAP ' .. math.ceil(reap) .. 's') or ('TITHE %d/3'):format(tithe)
    local bar
    local veil = num(kv, 'veil_hp')
    if veil > 0 then
        bar = { key = 'veil', label = ('Ashen Veil %ds'):format(num(kv, 'veil_rem')), cur = veil, max = math.max(veil, num(kv, 'veil_max')), fmt = 'num', idle = 'Idle' }
    elseif spikes > 0 then
        bar = { key = 'spikes', label = 'Dread Spikes', cur = spikes, max = math.max(spikes, num(kv, 'spikes_max')), fmt = 'num', idle = 'Idle' }
    elseif bRem > 0 or cRem > 0 then
        bar = timerBar('ward', bRem >= cRem and 'Dread Bastion' or 'Blood Carapace', math.max(bRem, cRem), 'Idle', 15)
    else
        bar = timerBar('tithe', reap > 0 and 'Blood Reap' or 'Blood Tithe',
            math.max(reap, num(kv, 'tithe_rem')), 'Idle', 30)
    end
    return {
        pips = pips('Tithe', tithe, 3, 'crimson', tithe >= 3 or reap > 0 or spite > 0, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 8. BST: alphawarden
-- =============================================================================
BESPOKE.alphawarden = function(kv)
    local idx   = math.max(1, math.min(4, math.floor(first(kv, 'beast_idx') > 0 and first(kv, 'beast_idx') or 1)))
    local alive = num(kv, 'pet_alive') > 0
    local hpp   = num(kv, 'pet_hpp')
    local link  = num(kv, 'soullink') > 0 or (alive and hpp >= 15)
    local right = link and 'LINK 50%' or (alive and 'LOW HP' or (BST_BEAST_NAMES[idx] or 'BEAST #1'))
    return {
        pips = pips('Beast', idx, 4, 'azure', link, right),
        bar  = {
            key   = 'pet_hp',
            label = (BST_BEAST_NAMES[idx] or 'Guardian') .. ' HP',
            cur   = alive and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
            warn  = alive and hpp < 25,
        },
    }
end

-- =============================================================================
-- 9. BRD: adventurer, musician, minstrel
-- =============================================================================
BESPOKE.adventurer = function(kv)
    local cad   = num(kv, 'cadence')
    local cRem  = num(kv, 'cadence_rem')
    local eRem  = num(kv, 'encore_rem')
    local songs = num(kv, 'songs')
    local right = ('%d/5 • %dSNG'):format(cad, songs)
    local bar   = eRem > 0
        and timerBar('encore', 'Encore', eRem, 'Idle', math.max(eRem, num(kv, 'encore_dur'), 12))
        or timerBar('cadence', 'Cadence', cRem, 'Idle', math.max(cRem, num(kv, 'cadence_dur'), 20))
    return {
        pips = pips('Cadence', cad, 5, 'crimson', eRem > 0 or cad >= 5, right),
        bar  = bar,
    }
end

BESPOKE.musician = function(kv)
    local res   = num(kv, 'resonance')
    local rRem  = num(kv, 'resonance_rem')
    local oRem  = num(kv, 'overdrive_rem')
    local right = oRem > 0 and 'OVERDRIVE!' or ('RES %d/3'):format(res)
    local bar   = oRem > 0
        and timerBar('overdrive', 'Lyrical Overdrive', oRem, 'Idle', 15)
        or timerBar('res', 'Resonance', rRem, 'Idle', 30)
    return {
        pips = pips('Resonance', res, 3, 'violet', oRem > 0 or res >= 3, right),
        bar  = bar,
    }
end

BESPOKE.minstrel = function(kv)
    if kv and kv.notes ~= nil then
        local notes = num(kv, 'notes')
        local guard = num(kv, 'guard_rem')
        local bar = timerBar('aria', 'Iron Aria', num(kv, 'iron_aria_rem'), 'Idle', 15)
        if guard > 0 then bar = timerBar('guard', 'Captive Audience', guard, 'Idle', 6) end
        local right = 'COVERED'
        if num(kv, 'shadows') > 0 then
            right = 'SHADOWS'
        elseif notes <= 1 then
            if num(kv, 'min_cd') == 0 then right = 'MINNE'
            elseif num(kv, 'pae_cd') == 0 then right = 'PAEON'
            elseif num(kv, 'mam_cd') == 0 and num(kv, 'mambo') > 0 then right = 'MAMBO'
            else right = 'RECHARGING' end
        end
        return { pips = pips('Notes', notes, 4, 'azure', notes == 4, right), bar = bar }
    end
    -- Older servers send only hymn flags.
    local minne   = num(kv, 'minne') > 0
    local paeon   = num(kv, 'paeon') > 0
    local scherzo = num(kv, 'scherzo') > 0
    local hymns   = (minne and 1 or 0) + (paeon and 1 or 0) + (scherzo and 1 or 0)
    local parts   = {}
    if minne then parts[#parts + 1] = 'MIN' end
    if paeon then parts[#parts + 1] = 'PAE' end
    if scherzo then parts[#parts + 1] = 'SCH' end
    local right = #parts > 0 and table.concat(parts, '+') or 'NO HYMNS'
    return {
        pips = pips('Hymns', hymns, 3, 'azure', scherzo, right),
        bar  = timerBar('aria', 'Iron Aria', num(kv, 'iron_aria_rem'), 'Ready', 15),
    }
end

-- =============================================================================
-- 10. RNG: huntsman
-- =============================================================================
local HUNTSMAN_PETS = { 'WILD RAAZ', 'RAPTOR', 'CEHUETZI', 'GABBRATH' }

BESPOKE.sniper = function(kv)
    local aim = num(kv, 'aim_rem')
    local cooldown = num(kv, 'shot_cd')
    local deep = num(kv, 'deep') > 0
    local bar = aim > 0 and timerBar('aim', 'Sightline Aim', aim, 'Fire', deep and 4 or 3)
        or timerBar('shot', 'Sightline Shot', cooldown, 'Ready', 12)
    return {
        pips = pips('Sightline', cooldown == 0 and 1 or 0, 1, 'azure', aim > 0, deep and 'DEEP SIGHT' or 'STEADY SIGHT'),
        bar = bar,
    }
end

BESPOKE.arcanearcher = function(kv)
    local elements = { 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water' }
    local selected = elements[num(kv, 'element')] or 'Fire'
    local marked = elements[num(kv, 'mark_element')]
    local mark = num(kv, 'mark_rem')
    local cooldown = num(kv, 'arrow_cd')
    -- A scroll swap changes the next arrow, not the payoff on a live mark.
    local echo = str(kv, 'echo')
    local markLabel = (marked or 'Elemental') .. (echo ~= '' and ' / ' .. echo or ' Mark')
    local bar = mark > 0 and timerBar('mark', markLabel, mark, 'Expired', 14)
        or timerBar('arrow', 'Attunement Arrow', cooldown, 'Ready', 16)
    local label = selected:upper() .. (cooldown > 0 and ('  ARROW %ds'):format(math.ceil(cooldown)) or '  ARROW READY')
    local page, focus = str(kv, 'page'), str(kv, 'focus')
    local sight
    if page ~= '' then
        local charged = focus == 'Seal' and num(kv, 'seal') == 1
        local detail = 'Each damaging arrow carries this scroll. Equip a focus in Sub to add openings and echoes.'
        if focus == 'Seal' then
            focus = charged and 'Seal ready' or 'Seal empty'
            detail = charged and 'Use a physical Archery skill on the foe that charged the Seal.'
                or 'Land a bow shot to charge the Seal against that foe.'
        elseif focus == 'Lens' then
            detail = 'Shots deal more elemental damage. The mark grants half its damage bonus.'
        elseif focus == 'Fork' then
            detail = 'Shots deal extra elemental damage. The mark keeps its full damage bonus.'
        end
        local proc = str(kv, 'proc')
        local text = page .. ' scroll' .. (focus ~= '' and '  /  ' .. focus or '')
        if proc ~= '' then
            detail = text .. '. ' .. detail
            text = page .. '  /  ' .. proc
        end
        sight = { {
            text = text,
            tone = charged and 'active' or nil,
            detail = detail,
        } }
    end
    return { pips = pips('Attunement', mark > 0 and 1 or 0, 1, 'azure', mark > 0, label), bar = bar, sight = sight }
end

BESPOKE.huntsman = function(kv)
    local pid  = math.floor(num(kv, 'pet_id'))
    local hpp  = num(kv, 'pet_hpp')
    local name = HUNTSMAN_PETS[pid]
    local mode = name ~= nil and (num(kv, 'sweep') == 1 and 'SWEEP' or 'FOCUS') or 'CALL BEAST'
    local label = name or 'NO COMPANION'
    local read = num(kv, 'read')
    local ward = num(kv, 'ward') == 1
    if num(kv, 'quarry') > 0 and pid ~= 2 and pid ~= 4 then
        label = ward and 'GUARD READY' or read >= 4 and 'AXE WS READY' or ('QUARRY %d/4'):format(read)
    end
    if not name then
        if num(kv, 'instinct') == 1 then mode = 'INSTINCT'
        elseif num(kv, 'stand') == 1 then mode = 'LAST STAND'
        elseif num(kv, 'dodges') > 0 then mode = ('REFLEX x%d'):format(num(kv, 'dodges')) end
    end
    return {
        pips = badge(label, mode, name ~= nil or ward or read >= 4 or mode ~= 'CALL BEAST'),
        bar  = {
            key   = 'pet_hp',
            label = name ~= nil and (name .. ' HP') or 'Companion',
            cur   = name ~= nil and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
            warn  = name ~= nil and hpp < 25,
        },
    }
end

-- =============================================================================
-- 11. SAM: ronin, imperialarcher, warlord
-- =============================================================================
BESPOKE.ronin = function(kv)
    local ticks = num(kv, 'stagger_ticks')
    return {
        pips = pips("Mind's Eye", num(kv, 'minds_eye'), 3, 'azure', num(kv, 'seigan') > 0),
        bar  = {
            key     = 'stagger',
            label   = ticks > 0 and ('Stagger  x' .. math.floor(ticks)) or 'Stagger',
            cur     = num(kv, 'stagger_pool'),
            fmt     = 'num',
            idle    = 'Steady',
            notches = ticks > 1 and math.min(10, math.floor(ticks)) or 0,
        },
    }
end

BESPOKE.imperialarcher = function(kv)
    local oRem   = num(kv, 'oisoya_rem')
    local cRem   = num(kv, 'cosmic_rem')
    local primes = (oRem > 0 and 1 or 0) + (cRem > 0 and 1 or 0)
    local right  = (oRem > 0 and cRem > 0 and 'BOW + BLADE')
        or (oRem > 0 and 'OISOYA (BOW)')
        or (cRem > 0 and 'BRAND (TACHI)')
        or 'WEAVE WS'
    local bar
    if oRem >= cRem and oRem > 0 then
        bar = timerBar('oisoya', 'Drawn Oisoya', oRem, 'Idle', 15)
    elseif cRem > 0 then
        bar = timerBar('cosmic', 'Cosmic Brand', cRem, 'Idle', 15)
    else
        bar = timerBar('hasso', 'Hasso Stance', num(kv, 'hasso_rem'), 'Ready', 300)
    end
    return {
        pips = pips('Primes', primes, 2, 'violet', primes > 0, right),
        bar  = bar,
    }
end

BESPOKE.warlord = function(kv)
    local ashura = num(kv, 'ashura')
    local aRem   = num(kv, 'ashura_rem')
    local nRem   = num(kv, 'noto_rem')
    local right  = nRem > 0 and ('NOTO ' .. math.ceil(nRem) .. 's') or ('ASHURA %d/3'):format(ashura)
    local bar    = nRem > 0
        and timerBar('noto', 'Noto Sheathe', nRem, 'Idle', 15)
        or timerBar('ashura', "Ashura's Edge", aRem, 'Idle', 20)
    return {
        pips = pips('Ashura', ashura, 3, 'violet', ashura >= 3 or nRem > 0, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 12. NIN: kurogane (Shinobi), kagemusha
-- =============================================================================
BESPOKE.kurogane = function(kv)
    local clones     = num(kv, 'clones')
    local cloneExp   = num(kv, 'clone_exp')
    local phase      = math.floor(num(kv, 'phase'))
    local phaseRem   = num(kv, 'phase_rem')
    local feintHits  = math.floor(num(kv, 'feint_hits'))
    local openRem    = num(kv, 'opening_rem')
    local lastCmd    = type(kv.last_cmd) == 'string' and kv.last_cmd or ''
    local legionCd   = num(kv, 'legion_cd')
    local phantomRem = num(kv, 'phantom_rem')

    local openTag = openRem > 0 and ' • OPEN' or ''
    local diffTag = (lastCmd ~= '' and (phase == 2 or phase == 3)) and (' (!' .. lastCmd .. ')') or ''

    local right
    if clones <= 0 then
        right = 'SUMMON SQUAD'
    elseif phase == 3 then
        right = 'CASCADE RDY' .. diffTag .. openTag
    elseif phase == 2 then
        right = 'SWITCH RDY' .. diffTag .. openTag
    elseif phase == 1 then
        right = 'FEINT RDY' .. openTag
    elseif openRem > 0 then
        right = ('BUILD %d/2 • OPEN %ds'):format(feintHits, math.ceil(openRem))
    elseif phantomRem > 0 then
        right = ('BUILD %d/2 • PA %ds'):format(feintHits, math.ceil(phantomRem))
    else
        right = ('BUILD %d/2'):format(feintHits)
    end

    local bar
    if phase == 3 and phaseRem > 0 then
        bar = timerBar('cascade', 'Cascade Ready', phaseRem, 'Building', 20)
    elseif phase == 2 and phaseRem > 0 then
        bar = timerBar('switch', 'Switch Ready', phaseRem, 'Building', 20)
    elseif phase == 1 and phaseRem > 0 then
        bar = timerBar('feint', 'Feint Ready', phaseRem, 'Building', 20)
    elseif phantomRem > 0 then
        bar = timerBar('phantom', 'Phantom Assault', phantomRem, 'Idle', 8)
    else
        bar = timerBar('clone', 'Next Shadow', cloneExp, 'No Shadows', 30)
    end

    local glow = (phase >= 1 and clones > 0) or phantomRem > 0 or (clones >= 1 and legionCd <= 0)
    return {
        pips = pips('Shadows', clones, 5, 'violet', glow, right),
        bar  = bar,
    }
end

BESPOKE.nightblade = function(kv)
    local tell = num(kv, 'tell')
    local sealed = num(kv, 'sealed') > 0
    local cooldown = num(kv, 'seal_cd')
    local quick = num(kv, 'quick_rem')
    local quickCd = num(kv, 'quick_cd')
    local label = tell == 1 and 'SPELL' or (tell == 2 and 'TECHNIQUE' or 'WATCHING')
    if sealed then label = label .. ' SEALED' end
    if quick > 0 then label = label .. '  QUICK READ' end
    local bar = timerBar('seal', 'Seal Recast', cooldown, 'Ready', 20)
    if quick > 0 then
        bar = timerBar('quick', 'Quick Read', quick, 'Spent', 8)
    elseif cooldown == 0 and quickCd > 0 then
        bar = timerBar('quickRecast', 'Quick Read Recast', quickCd, 'Ready', 45)
    end
    return { pips = pips('Enemy Tell', tell > 0 and 1 or 0, 1, 'azure', tell > 0 and cooldown == 0 and not sealed, label), bar = bar }
end

BESPOKE.kagemusha = function(kv)
    local ash     = num(kv, 'ash')
    local shadows = num(kv, 'shadows')
    local migRem  = num(kv, 'migawari_rem')
    local right   = ('ASH %d/4 • %d SHD'):format(ash, shadows)
    local bar     = migRem > 0
        and timerBar('migawari', 'Migawari Ward', migRem, 'Idle', 12)
        or timerBar('ash', 'Kawarimi Ash', num(kv, 'ash_rem'), '0s', 30)
    return {
        pips = pips('Ash', ash, 4, 'violet', ash >= 3 or migRem > 0, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 13. DRG: wyvernheart
-- =============================================================================
BESPOKE.lancer = function(kv)
    local lane = num(kv, 'lane')
    local followup = num(kv, 'followup')
    local cooldown = num(kv, 'vault_cd')
    local label = lane == 2 and 'LONG LANE' or (lane == 1 and 'SHORT LANE' or 'OUTSIDE VAULT RANGE')
    local bar = followup > 0 and timerBar('followup', 'Piercing Jump Follow-up', followup, 'Expired', 5)
        or timerBar('vault', 'Spineshatter Vault', cooldown, 'Ready', 18)
    return { pips = pips('Launch Lane', lane > 0 and lane <= 2 and lane or 0, 2, 'crimson', followup > 0, label), bar = bar }
end

BESPOKE.skyborn = function(kv)
    if kv.wyrm ~= nil and num(kv, 'live_max') > 0 then
        local w = num(kv, 'wyrm') == 1
        local hp, cap = num(kv, 'live_hp'), num(kv, 'live_max')
        local rest, maximum = num(kv, 'rest_hp'), num(kv, 'rest_max')
        local ready = maximum > 0 and rest * 2 >= maximum
        local state = num(kv, 'guard_ready') == 1 and ' Guard' or ''
        if w and num(kv, 'fang') == 1 then state = state .. ' Fang'
        elseif w and num(kv, 'scent') == 1 then state = state .. ' Scent' end
        local top = badge((w and 'Wyrm' or 'DRG') .. state, ('%d/%d'):format(hp, cap), hp * 10 <= cap * 3)
        top.fraction = math.min(1, math.max(0, hp / cap))
        return { pips = top, bar = { key = w and 'dragoon' or 'wyrm',
            label = (w and 'DRG' or 'Wyrm') .. (ready and ' Ready' or ' Rest'),
            cur = rest, max = maximum, fmt = 'frac', warn = not ready, notches = 2 } }
    end
    local guard = num(kv, 'guard_ms') / 1000
    local ward = num(kv, 'ward_ms') / 1000
    local wardHP = num(kv, 'ward_hp')
    local cooldown = num(kv, 'guard_cd')
    local cry = num(kv, 'cry_cd')
    local bar = timerBar('guard', 'Skyward Guard', cooldown, 'Ready', 20)
    if guard > 0 then
        bar = timerBar('intercept', 'Guard Window', guard, 'Landed', 1.5)
    elseif ward > 0 then
        bar = timerBar('ward', ('Landing Ward (%d HP)'):format(wardHP), ward, 'Expired', 5)
    end
    local label = cry > 0 and ('CRY %ds'):format(math.ceil(cry)) or 'CRY READY'
    return { pips = pips('Guard', guard > 0 and 1 or 0, 1, 'azure', guard > 0, label), bar = bar }
end

BESPOKE.wyvernheart = function(kv)
    local scale = num(kv, 'wyrmscale')
    local rem   = num(kv, 'wyrmscale_rem')
    local sRem  = num(kv, 'sanct_rem')
    local wHpp  = num(kv, 'wyvern_hpp')
    local right = wHpp > 0 and ('WYV ' .. math.floor(wHpp) .. '%') or ('SCALE %d/3'):format(scale)
    local bar   = sRem > 0
        and timerBar('sanct', 'Dragonscale Sanctuary', sRem, 'Idle', 15)
        or timerBar('wyrm', 'Wyrmscale', rem, 'Idle', 30)
    return {
        pips = pips('Wyrmscale', scale, 3, 'emerald', scale >= 3, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 14. SMN: celestial
-- =============================================================================
BESPOKE.celestial = function(kv)
    local alive = num(kv, 'avatar') > 0
    local hpp   = num(kv, 'avatar_hpp')
    local cRem  = num(kv, 'conv_rem')
    local aRem  = num(kv, 'astral_rem')
    local right = cRem > 0 and ('CONV ' .. math.ceil(cRem) .. 's')
        or (aRem > 0 and 'ASTRAL FLOW' or (alive and 'AURA 15Y' or 'SUMMON'))
    local bar = cRem > 0
        and timerBar('conv', 'Convergence', cRem, 'Idle', 12)
        or {
            key   = 'avatar_hp',
            label = 'Avatar HP',
            cur   = alive and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
        }
    return {
        pips = badge(alive and 'AVATAR CONDUIT' or 'NO AVATAR', right, alive),
        bar  = bar,
    }
end

-- =============================================================================
-- 15. BLU: magus, azurebastion
-- =============================================================================
BESPOKE.magus = function(kv)
    return {
        pips = pips('Catalyst', first(kv, 'catalyst', 'catalyst_stacks'), 5, 'azure'),
        bar  = timerBar('conduit', 'Osmotic Conduit', num(kv, 'conduit_rem')),
    }
end

BESPOKE.warmage = function(kv)
    local mask = num(kv, 'match')
    local window = num(kv, 'window')
    local cooldown = num(kv, 'assess_cd')
    local labels = {}
    for index, label in ipairs({ 'BLUNT', 'SLASH', 'PIERCE', 'ELEMENTAL' }) do
        if math.floor(mask / (2 ^ (index - 1))) % 2 == 1 then labels[#labels + 1] = label end
    end
    local bar = window > 0 and timerBar('window', 'Assessment', window, 'Expired', 8)
        or timerBar('assess', 'Assess Prey', cooldown, 'Ready', 12)
    local label = #labels > 0 and table.concat(labels, ' / ') or 'ASSESS YOUR TARGET'
    return { pips = pips('Weakness Categories', #labels, 4, 'crimson', window > 0, label), bar = bar }
end

BESPOKE.azurebastion = function(kv)
    return {
        pips = pips('Carapace', first(kv, 'carapace', 'chitin_stacks'), 5, 'azure'),
        bar  = timerBar('shell', 'Diamond Shell', num(kv, 'shell_rem')),
    }
end

-- =============================================================================
-- 16. COR: flintlock, gambler, buccaneer
-- =============================================================================
BESPOKE.flintlock = function(kv)
    local chRem   = num(kv, 'chamber_rem')
    local chWsd   = num(kv, 'chamber_wsd')
    local hairRem = num(kv, 'hair_rem')
    local markRem = num(kv, 'mark_rem')
    local primed  = (chRem > 0 and 1 or 0) + (hairRem > 0 and 1 or 0) + (markRem > 0 and 1 or 0)
    local right   = markRem > 0 and ('MARK ' .. math.ceil(markRem) .. 's')
        or (chWsd > 0 and ('+' .. math.floor(chWsd) .. '% WSD') or 'READY')
    local bar
    if markRem > 0 then
        bar = timerBar('mark', 'Powder Mark', markRem, 'No Mark', 10)
    elseif hairRem > 0 then
        bar = timerBar('hair', 'Hair Trigger', hairRem, 'Idle', 10)
    else
        bar = timerBar('chamber', 'Deadeye Chamber', chRem, 'Idle', 30)
    end
    return {
        pips = pips('Primed', primed, 3, 'crimson', markRem > 0 or hairRem > 0, right),
        bar  = bar,
    }
end

BESPOKE.gambler = function(kv)
    local debt = num(kv, 'debt_rem')
    local bar
    if debt > 0 then
        bar = { key = 'debt', label = 'HOUSE DEBT', cur = debt, max = 12, countdown = true, fmt = 'sec', warn = true }
    elseif num(kv, 'du_rem') <= 0 and num(kv, 'adv_rem') > 0 then
        bar = timerBar('advantage', 'House Advantage', num(kv, 'adv_rem'), 'Idle', 30)
    else
        local tot = num(kv, 'roll_tot')
        bar = {
            key = 'du', label = tot > 0 and ('Double-Up  ' .. math.floor(tot)) or 'Double-Up',
            cur = num(kv, 'du_rem'), max = 45, countdown = true, fmt = 'sec', idle = 'Idle',
            warn = num(kv, 'roll_lock') > 0,
        }
    end
    return { pips = pips('Rolls', num(kv, 'rolls'), 3, 'gold', num(kv, 'overdrive') > 0), bar = bar }
end

BESPOKE.buccaneer = function(kv)
    return {
        pips = pips('Grapeshot', num(kv, 'grapeshot'), 3, 'crimson'),
        bar  = { key = 'salt', label = 'Salt Spray', cur = num(kv, 'saltspray'), fmt = 'num', idle = 'No Shield' },
    }
end

-- =============================================================================
-- 17. PUP: vanguard, pugilist, animist
-- =============================================================================
BESPOKE.vanguard = function(kv)
    local alive   = num(kv, 'pet_alive') > 0
    local hpp     = num(kv, 'pet_hpp')
    local man     = num(kv, 'maneuvers')
    local bulRem  = num(kv, 'bulwark_rem')
    local odRem   = num(kv, 'overdrive_rem')
    local right   = bulRem > 0 and ('BULWARK ' .. math.ceil(bulRem) .. 's')
        or (odRem > 0 and 'OVERDRIVE!' or (alive and 'VALOREDGE' or 'OFFLINE'))
    local bar = bulRem > 0
        and timerBar('bulwark', 'Clockwork Bulwark', bulRem, 'Idle', 12)
        or {
            key   = 'auto_hp',
            label = 'Valoredge HP',
            cur   = alive and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
            warn  = alive and hpp < 25,
        }
    return {
        pips = pips('Maneuvers', man, 3, 'azure', bulRem > 0 or odRem > 0, right),
        bar  = bar,
    }
end

BESPOKE.pugilist = function(kv)
    local alive   = num(kv, 'pet_alive') > 0
    local hpp     = num(kv, 'pet_hpp')
    local man     = num(kv, 'maneuvers')
    local openRem = num(kv, 'opening_rem')
    local limRem  = num(kv, 'limiter_rem')
    local head    = PUP_HEAD_NAMES[math.floor(num(kv, 'head'))] or 'AUTOMATON'
    local right   = openRem > 0 and ('TANDEM ' .. math.ceil(openRem) .. 's')
        or (limRem > 0 and ('LIMITER ' .. math.ceil(limRem) .. 's') or head)
    local bar
    if openRem > 0 then
        bar = timerBar('open', 'Tandem Opening', openRem, 'Idle', 8)
    elseif limRem > 0 then
        bar = timerBar('lim', 'Limiter Release', limRem, 'Idle', 12)
    else
        bar = {
            key   = 'auto_hp',
            label = 'Automaton HP',
            cur   = alive and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
        }
    end
    return {
        pips = pips('Maneuvers', man, 3, 'crimson', openRem > 0 or limRem > 0, right),
        bar  = bar,
    }
end

BESPOKE.animist = function(kv)
    local spark  = first(kv, 'soulspark', 'cells')
    local alive  = num(kv, 'pet_alive') > 0
    local hpp    = num(kv, 'pet_hpp')
    local mpp    = num(kv, 'pet_mpp')
    local aegis  = num(kv, 'aegis_rem')
    local head   = PUP_HEAD_NAMES[math.floor(num(kv, 'head'))] or 'SOULSOOTH'
    local right  = alive and ('%s %d%%'):format(head, math.floor(mpp)) or ('SPARK %d/3'):format(spark)
    local bar    = aegis > 0
        and timerBar('aegis', 'Clockwork Aegis', aegis, 'Idle', 15)
        or {
            key   = 'auto_mp',
            label = alive and ('Auto HP ' .. math.floor(hpp) .. '% • MP') or 'Automaton',
            cur   = alive and mpp or num(kv, 'soulspark_rem'),
            max   = alive and 100 or 30,
            fmt   = alive and 'pct' or 'sec',
            idle  = 'Offline',
        }
    return {
        pips = pips('Soulspark', spark, 3, 'emerald', spark >= 3, right),
        bar  = bar,
    }
end

-- =============================================================================
-- 18. DNC: bladewheel, vampire, miragesentinel
-- =============================================================================
BESPOKE.bladewheel = function(kv)
    local fm     = num(kv, 'fm')
    local amRem  = num(kv, 'am_rem')
    return {
        pips = pips('FM', fm, 5, 'crimson', true, 'THROW: AUTO'),
        bar  = timerBar('am', 'Chakram Aftermath', amRem, 'Ready', 60),
    }
end

BESPOKE.vampire = function(kv)
    local fm       = num(kv, 'fm')
    local tRem     = num(kv, 'trance_rem')
    local cRem     = num(kv, 'contra_rem')
    local vRem     = num(kv, 'veil_rem')
    local sRem     = num(kv, 'sanguine_rem')
    local right    = tRem > 0 and 'TRANCE' or (cRem > 0 and 'CONTRA' or ('FM %d/5'):format(fm))
    local bar
    if sRem > 0 then
        bar = timerBar('sang', 'Sanguine Waltz', sRem, 'Idle', 15)
    elseif vRem > 0 then
        bar = timerBar('veil', 'Crimson Veil', vRem, 'Idle', 10)
    else
        bar = timerBar('trance', tRem >= cRem and 'Trance' or 'Contradance', math.max(tRem, cRem), 'Drain Active', 30)
    end
    return {
        pips = pips('FM', fm, 5, 'emerald', tRem > 0 or fm >= 5, right),
        bar  = bar,
    }
end

BESPOKE.miragesentinel = function(kv)
    return {
        pips = pips('FM', num(kv, 'fm'), 5, 'gold'),
        bar  = { key = 'aegis', label = 'Aegis Waltz', cur = num(kv, 'aegis_hp'), fmt = 'num', idle = 'No Shield' },
    }
end

-- =============================================================================
-- 19. SCH: medic, sage
-- =============================================================================
BESPOKE.medic = function(kv)
    local eos   = num(kv, 'eos') > 0
    local hpp   = num(kv, 'eos_hpp')
    local arts  = math.floor(num(kv, 'arts'))
    local subl  = math.floor(num(kv, 'subl_state'))
    local subMp = math.floor(num(kv, 'subl_mp'))
    local lText = eos and 'EOS ACTIVE' or 'CALL EOS'
    local rText = (arts == 2 and 'ADD: WHITE') or (arts == 1 and 'LIGHT ARTS') or 'NO ARTS'
    if subl == 2 then
        rText = ('SUBL %dMP'):format(subMp)
    elseif subl == 1 and subMp > 0 then
        rText = ('SUBL %d'):format(subMp)
    end
    return {
        pips = badge(lText, rText, eos or arts == 2),
        bar  = {
            key   = 'eos_hp',
            label = eos and 'Eos Faerie HP' or 'Sublimation MP',
            cur   = eos and hpp or subMp,
            max   = eos and 100 or nil,
            fmt   = eos and 'pct' or 'num',
            idle  = 'Offline',
        },
    }
end

BESPOKE.untamed = function(kv)
    if num(kv, 'pet') == 0 then return { pips = badge('NO PACKMATE', 'CALL PACKMATE', false) } end
    local shared = num(kv, 'shared') == 1
    local petTP = num(kv, 'pet_tp')
    local petCD, masterCD = num(kv, 'to_pet'), num(kv, 'to_master')
    local function linkTime(seconds)
        return seconds > 0 and ('%ds'):format(seconds) or 'Ready'
    end
    return {
        pips = badge(shared and 'SHARED QUARRY' or 'SET QUARRY',
            ('Hare %d TP · You %d TP'):format(petTP, num(kv, 'master_tp')), shared),
        bar = {
            key = 'pack_link', label = 'Feral Synchronization', cur = math.max(petCD, masterCD),
            max = 8, countdown = true, fmt = 'sec', idle = 'Ready',
            right = ('To hare %s · To you %s'):format(linkTime(petCD), linkTime(masterCD)),
        },
    }
end

BESPOKE.beastspeaker = function(kv)
    local family, weakness = str(kv, 'family'), str(kv, 'weakness')
    local pending, exposed = num(kv, 'pending'), num(kv, 'exposed')
    local label = weakness ~= '' and weakness or 'READ QUARRY'
    local detail = family
    if num(kv, 'pet') == 0 then detail = 'CALL TRACKER' end
    local bar
    if exposed > 0 then
        bar = timerBar('exposure', ('Exposure +%d%%'):format(num(kv, 'bonus')), exposed, 'Expired', 10)
    elseif pending > 0 then
        bar = timerBar('tracker', 'Waiting for Tracker', pending, 'Expired', 6)
    elseif str(kv, 'learned') ~= '' then
        label, detail = label .. ' · ' .. family, str(kv, 'learned')
    end
    return { pips = badge(label, detail, exposed > 0), bar = bar }
end

BESPOKE.primalist = function(kv)
    local avatar, choices = str(kv, 'avatar'), str(kv, 'choice')
    local window, cost = num(kv, 'window'), num(kv, 'pact_mp')
    local match = num(kv, 'match') == 1
    local detail = avatar == '' and choices or ('%d MP per pact'):format(cost)
    local bar
    if window > 0 then
        bar = timerBar('challenge', match and 'Aspect Matched' or 'Aspect Resisted', window, 'Expired', 15)
    end
    return { pips = badge(avatar ~= '' and avatar or 'CALL AVATAR', detail, window > 0 and match), bar = bar }
end

BESPOKE.herald = function(kv)
    local avatar = str(kv, 'avatar')
    local element = str(kv, 'element')
    local remaining = num(kv, 'window')
    local open, total = num(kv, 'ready'), num(kv, 'total')
    if remaining == 0 then
        return { pips = badge(avatar == '' and 'INVITE ENVOY' or avatar, ('Accord %d MP'):format(num(kv, 'mp')), false) }
    end
    return {
        pips = pips('Open Claims', open, math.max(1, total), 'violet', open > 0, avatar),
        bar = timerBar('accord', ('%s Accord +%d%%'):format(element, num(kv, 'pct')), remaining, 'Expired', 10),
    }
end

BESPOKE.terramancer = function(kv)
    local fuse, cooldown = num(kv, 'fuse'), num(kv, 'cooldown')
    local inside = num(kv, 'inside') == 1
    if fuse > 0 then
        local kind, quarry = str(kv, 'kind'), str(kv, 'quarry')
        return {
            pips = badge(kind, quarry ~= '' and quarry or 'CLAIM LOST', inside),
            bar = timerBar('fault_fuse', inside and 'Quarry Inside' or 'Quarry Outside', fuse, 'Erupted', kind == 'Deep Fault' and 4 or 2),
        }
    end
    return { bar = timerBar('fault_cd', 'Fault Recast', cooldown, 'Ready', 8) }
end

BESPOKE.diviner = function(kv)
    local duration = num(kv, 'duration')
    if duration == 0 then return { pips = badge('NO MERIDIAN', 'LAY MERIDIAN', false) } end
    local length = num(kv, 'length') / 10
    local live = num(kv, 'live') == 1
    local label
    if live then label = ('%d Covered · +%d ACC/MACC'):format(num(kv, 'count'), num(kv, 'bonus'))
    elseif num(kv, 'floor') == 0 then label = 'Return to Anchor Floor'
    elseif length < 3 then label = 'Move Away from Anchor'
    else label = 'Move Closer to Anchor' end
    return {
        pips = badge(label, ('%.1fy'):format(length), live),
        bar = timerBar('meridian_duration', 'Meridian', duration, 'Expired', num(kv, 'max_duration')),
    }
end

BESPOKE.archivist = function(kv)
    local entries = num(kv, 'entries')
    local slots = math.max(1, num(kv, 'slots'))
    local recording = num(kv, 'recording')
    local page = num(kv, 'page_rem')
    local cooldown = num(kv, 'file_cd')
    local recordCd = num(kv, 'record_cd')
    local name = kv.record and kv.record ~= '' and kv.record or nil
    local bar = timerBar('record', 'Record', recordCd, 'Ready', 6)
    if recording > 0 then
        bar = timerBar('watch', 'Watching Enemy', recording, 'Expired', 12)
    elseif page > 0 then
        bar = timerBar('page', 'Countermeasure', page, 'Spent', 25)
    elseif cooldown > 0 then
        bar = timerBar('file', 'File Countermeasure', cooldown, 'Ready', 15)
    elseif name then
        bar = timerBar('entry', 'Selected Record', num(kv, 'record_rem'), 'Expired', 60)
    end
    return { pips = pips('Records', entries, slots, 'azure', page > 0, name or 'NO RECORD'), bar = bar }
end

BESPOKE.sage = function(kv)
    local tit   = num(kv, 'titania') > 0
    local hpp   = num(kv, 'titania_hpp')
    local arts  = math.floor(num(kv, 'arts'))
    local ebul  = num(kv, 'ebullience') > 0
    local lText = tit and 'TITANIA ACTIVE' or 'CALL TITANIA'
    local rText = (arts == 2 and 'ADD: BLACK') or (arts == 1 and 'DARK ARTS') or (ebul and 'EBULLIENCE' or 'NO ARTS')
    return {
        pips = badge(lText, rText, tit or ebul),
        bar  = {
            key   = 'tit_hp',
            label = 'Titania Faerie HP',
            cur   = tit and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
        },
    }
end

-- =============================================================================
-- 20. GEO: verdant
-- =============================================================================
BESPOKE.verdant = function(kv)
    local luo   = num(kv, 'luopan') > 0
    local hpp   = num(kv, 'luopan_hpp')
    local bRem  = num(kv, 'bolster_rem')
    local cRem  = num(kv, 'canopy_rem')
    local lText = luo and 'LUOPAN ACTIVE' or 'NO LUOPAN'
    local rText = cRem > 0 and ('CANOPY ' .. math.ceil(cRem) .. 's')
        or (bRem > 0 and 'BOLSTER 2x' or (luo and 'BLOOM 3s' or 'CAST GEO'))
    local bar = cRem > 0
        and timerBar('canopy', 'Ancient Canopy', cRem, 'Idle', 12)
        or {
            key   = 'luo_hp',
            label = 'Living Luopan HP',
            cur   = luo and hpp or 0,
            max   = 100,
            fmt   = 'pct',
            idle  = 'Offline',
        }
    return {
        pips = badge(lText, rText, luo or cRem > 0),
        bar  = bar,
    }
end

-- =============================================================================
-- 21. RUN: inquisitor, spellblade, lifebinder
-- =============================================================================
local INQ_STANCES = {
    [0] = 'NO STANCE',
    [1] = 'BATTUTA',
    [2] = 'AEGIS',
    [3] = 'CONVERGE',
}

BESPOKE.inquisitor = function(kv)
    local runes  = num(kv, 'runes')
    local stance = math.floor(num(kv, 'stance'))
    local cRem   = num(kv, 'converge_rem')
    local bRem   = num(kv, 'battuta_rem')
    local aRem   = num(kv, 'aegis_rem')
    local bar
    if cRem > 0 then
        bar = timerBar('conv', 'Runic Convergence', cRem, 'Idle', 10)
    elseif aRem >= bRem and aRem > 0 then
        bar = timerBar('aegis', 'Runic Aegis', aRem, 'Idle', 60)
    else
        bar = timerBar('bat', 'Iron Battuta', bRem, 'Idle', 60)
    end
    return {
        pips = pips('Runes', runes, 3, 'azure', stance == 3 or runes >= 3, INQ_STANCES[stance] or 'NO STANCE'),
        bar  = bar,
    }
end

BESPOKE.spellblade = function(kv)
    local prep  = first(kv, 'prep_stacks', 'prep')
    local runes = num(kv, 'runes')
    local eRem  = num(kv, 'edgeflare_rem')
    local oRem  = num(kv, 'overcharge_rem')
    local aRem  = num(kv, 'ascend_rem')
    local right = ('PREP %d/3 • %d RUNES'):format(prep, runes)
    local bar
    if oRem > 0 or aRem > 0 then
        bar = timerBar('oc', aRem > oRem and 'Ascendance' or 'Overcharge (2x)', math.max(oRem, aRem), 'Idle', 12)
    else
        bar = timerBar('edge', 'Edgeflare (+25%)', eRem, 'Idle', 12)
    end
    return {
        pips = pips('Prep', prep, 3, 'crimson', prep >= 3 or oRem > 0, right),
        bar  = bar,
    }
end

BESPOKE.lifebinder = function(kv)
    local runes = num(kv, 'runes')
    local sRem  = num(kv, 'sanct_rem')
    local fRem  = num(kv, 'font_rem')
    local vRem  = num(kv, 'valiance_rem')
    local bar
    if sRem > 0 then
        bar = timerBar('sanct', 'Sanctified Ward', sRem, 'Idle', 15)
    elseif fRem > 0 then
        bar = timerBar('font', 'Font of Life', fRem, 'Idle', 12)
    else
        bar = timerBar('val', 'Valiance Ward', vRem, 'Pulse Ready', 60)
    end
    return {
        pips = pips('Runes', runes, 3, 'emerald', runes >= 3),
        bar  = bar,
    }
end

function M.build(soulKey, kv, _def, _rt, _role)
    kv = kv or {}
    local fn = BESPOKE[soulKey]
    if fn then
        local values = kv.e8 and unpackState(soulKey, kv.e8) or kv
        local ok, res = pcall(fn, values)
        if ok and type(res) == 'table' then
            if kv.e8 then res.values = values end
            return res
        end
    end
    -- Unbuilt Souls (~26 Souls without custom server spec code) intentionally return `{}`
    -- so they render only the Soul Crystal medallion + compact Soul header pill.
    return {}
end

function M.hasBespoke(soulKey)
    return BESPOKE[soulKey] ~= nil
end

M.ROLE_GEM = ROLE_GEM

return M

addon.name = 'soulspire_loadouts'
addon.author = 'SoulspireXI'
addon.version = '1.0.0'
addon.desc = 'Save, suggest and equip armor by job and Soul. /og'

-- Armor loadouts. Persist exact item identities, never transient bag indices.
local M = {}
local slots = { [4]='Head','Body','Hands','Legs','Feet','Neck','Waist','Left ear','Right ear','Left ring','Right ring','Back' }
local wearable = {0,8,10,11,12,13,14,15,16}
local storage = {1,2,4,5,6,7,9}
local stances = { [0]='idle', [1]='engaged', [33]='resting' }
local profiles = {
    melee={STR=1, DEX=1, ATT=1, ACC=1, HASTE_GEAR=0.05, DOUBLE_ATTACK=3, STORETP=2},
    magic={INT=2, MATT=3, MACC=1, FASTCAST=2, MP=0.1},
    defense={DEF=1, VIT=2, HP=0.1, DMG=-1, DMGPHYS=-1, DMGMAGIC=-1},
    healing={MND=2, CURE_POTENCY=3, FASTCAST=2, MP=0.1, REFRESH=5},
}

local function identity(item)
    if not item or not item.id or item.id <= 0 or type(item.extra) ~= 'string' or #item.extra ~= 24 then return end
    return item.id .. '-' .. item.extra:gsub('.', function(c) return ('%02x'):format(c:byte()) end)
end

local function read_bags(ids)
    local bags = {}
    for _, bag in ipairs(ids) do bags[bag] = vana.game.container(bag) end
    return bags
end

local function visit(bags, order, fn)
    for _, bag in ipairs(order) do
        local items = bags[bag]
        if items then
            for i=1,math.min(items.capacity-1,80) do
                local item = items[i]
                if item and item.id > 0 and item.count > 0 then fn(item,bag,i) end
            end
        end
    end
end

local function capture(eq, bags)
    local saved = {}
    for slot=4,15 do
        local ref = eq[slot]
        if not ref then return nil, 'Equipment is still loading.' end
        if ref.index > 0 then
            local bag = bags[ref.container]
            local key = bag and identity(bag[ref.index])
            if not key then return nil, 'Cannot read ' .. slots[slot] .. '.' end
            saved[slot] = key
        end
    end
    if not next(saved) then return nil, 'No armor equipped.' end
    return saved
end

local function equip(set)
    local eq = vana.game.equipment()
    if not eq then return 'Equipment unavailable.' end
    local bags, available, changes = read_bags(wearable), {}, {}
    -- Reserve worn matches first, including the second of two identical rings.
    local reserved = {}
    for slot=4,15 do
        local ref = eq[slot]
        if not ref then return 'Equipment is still loading.' end
        local bag = bags[ref.container]
        if set[slot] and bag and ref.index > 0 and identity(bag[ref.index]) == set[slot] then
            reserved[ref.container*256+ref.index] = slot
        end
    end
    visit(bags, wearable, function(item,bag,index)
        if reserved[bag*256+index] then return end
        local key = identity(item)
        if key then
            available[key] = available[key] or {}
            table.insert(available[key], {bag=bag, index=index})
        end
    end)
    for slot=4,15 do
        local ref, key = eq[slot], set[slot]
        if key and reserved[ref.container*256+ref.index] ~= slot then
            local match = available[key] and table.remove(available[key])
            if not match then return 'Missing exact item for ' .. slots[slot] .. '. No changes sent.' end
            changes[#changes+1] = string.char(match.index, slot, match.bag, 0)
        end
    end
    if #changes == 0 then return 'Already wearing this armor.' end
    local body = string.char(#changes,0,0,0) .. table.concat(changes)
    vana.packets.inject(false,0x051,string.rep('\0',4) .. body .. string.rep('\0',64-#changes*4))
    return ('Requested %d armor changes.'):format(#changes)
end

local function has(mask, index)
    return math.floor((mask or 0)/2^index)%2 == 1
end

-- Build suggestions only on request. Use the host's live item descriptions
-- and augment-aware stat estimates. Never move items or touch weapon slots.
local function suggest(profile, job, level, include_storage)
    local weights, candidates = profiles[profile], {}
    if not (vana.gamedata and vana.gamedata.item_stats) then return nil, 'Item stats unavailable.' end
    local function scan(order, stored)
        visit(read_bags(order), order, function(item, bag, index)
            local info = vana.game.item(item.id)
            if not info or not info.slots or not has(info.jobs,job) or info.level > level then return end
            local key = identity(item)
            if not key then return end
            local stats = vana.gamedata.item_stats(item)
            if not stats then return end
            local score = 0
            for stat, weight in pairs(weights) do score = score + (stats.mods[stat] or 0)*weight end
            if score > 0 then
                candidates[#candidates+1] = {key=key, name=info.name, slots=info.slots, score=score,
                    order=bag*256+index, storage=stored and bag or nil}
            end
        end)
    end
    scan(wearable,false)
    if include_storage then scan(storage,true) end
    table.sort(candidates,function(a,b)
        if a.score ~= b.score then return a.score > b.score end
        if a.storage and not b.storage then return false end
        if b.storage and not a.storage then return true end
        return a.order < b.order
    end)
    local result, lines = {}, {}
    for slot=4,15 do
        for _, c in ipairs(candidates) do
            if not c.used and has(c.slots,slot) then
                c.used = true
                result[slot] = c.key
                if c.storage or not include_storage then
                    local suffix = c.storage and (' (bag %d)'):format(c.storage) or ''
                    lines[#lines+1] = slots[slot] .. '  ' .. c.name .. suffix
                end
                break
            end
        end
    end
    if #lines == 0 then return nil, 'No matching suggestions.' end
    return result, table.concat(lines,'\n')
end

function M.new(store)
    local self = {open={false}, name={''}}
    function self:reset()
        self.open[1], self.name[1], self.auto, self.last, self.preview, self.note = false, '', nil, nil, nil, nil
    end

    local function context()
        if not store or not store.ready then return end
        local id, _, job, level, _, _, status = vana.game.self()
        if not id or id == 0 or not job or job == 0 then return end
        local soul = vana.soulspire and vana.soulspire.identity()
        if soul and soul.known and (soul.job ~= job or soul.character_id ~= id) then return end
        local spec = soul and soul.known and soul.branch or 0
        local key = ('%d-%d-%d'):format(id, job, spec)
        local sets = store.data.loadouts
        sets[key] = sets[key] or {}
        return sets[key],key,status,job,level
    end

    function self:command(args)
        local op, name = args:match('^(%S+)%s*(.-)$')
        if not op then self.open[1] = not self.open[1] return end
        if op == 'dress' or args == 'auto off' then self.auto = nil return 'Automatic swaps off.' end
        local sets, key, status, job, level = context()
        if not sets or not stances[status] then return 'Wait until idle, engaged or resting.' end
        if args == 'auto on' then
            self.auto, self.last = key, nil
            return 'Using idle, engaged and resting sets until zoning or /og dress.'
        end
        if op == 'build' or op == 'upgrades' then
            if name == '' then name = 'melee' end
            if not profiles[name] then return 'Choose melee, defense, magic or healing.' end
            local set, text = suggest(name,job,level,op=='upgrades')
            self.preview = op == 'build' and set and {key=key,set=set} or nil
            self.open[1], self.note = true, text
            return
        end
        if not name:match('^[%w_%-]+$') or name:match('^%d+$') or #name > 32 then return 'Use /og save, equip or delete followed by a set name.' end
        self.preview = nil
        if op == 'equip' then
            if not sets[name] then return 'Unknown set for this job and Soul.' end
            return equip(sets[name])
        end
        local old = sets[name]
        if op == 'save' then
            local eq = vana.game.equipment()
            if not eq then return 'Equipment unavailable.' end
            local set, why = capture(eq, read_bags(wearable))
            if not set then return why end
            sets[name] = set
        elseif op == 'delete' then
            if not old then return 'Unknown set.' end
            sets[name] = nil
        else
            return 'Use /og for gear controls.'
        end
        if not store:save() then sets[name] = old return 'Could not save loadouts.' end
        return (op == 'save' and 'Saved ' or 'Deleted ') .. name .. '.'
    end

    function self:tick(now)
        if not self.auto or now < (self.next_at or 0) then return end
        self.next_at = now+0.5
        local sets, key, status = context()
        if self.auto ~= key then self:reset() return end
        local stance = stances[status]
        if stance and self.last ~= stance then
            self.last = stance
            if sets[stance] then vana.chat.write(equip(sets[stance]),106) end
        end
    end

    function self:draw(ui)
        if not self.open[1] then return end
        ui.SetNextWindowSize({390,340}, 4)
        if ui.Begin('Armor loadouts', self.open) then
            local sets, key, status = context()
            ui.Text('Current job and Soul   /   Weapons unchanged')
            ui.InputText('Set name', self.name, 33)
            if ui.Button('Save worn') then self.note = self:command('save ' .. self.name[1]:lower()) end
            ui.SameLine()
            if ui.Button(self.auto and 'Stop auto' or 'Auto stances') then
                self.note = self:command(self.auto and 'auto off' or 'auto on')
            end
            local names = {}
            for name in pairs(sets or {}) do names[#names+1] = name end
            table.sort(names)
            for _, name in ipairs(names) do
                if ui.SmallButton('Equip ' .. name) then self.note = self:command('equip ' .. name) end
            end
            ui.Separator()
            ui.Text('Suggest armor by estimated stats')
            for i, profile in ipairs({'melee','defense','magic','healing'}) do
                if i > 1 then ui.SameLine() end
                if ui.SmallButton(profile) then self.note = self:command('build ' .. profile) or self.note end
            end
            if self.preview and self.preview.key ~= key then self.preview, self.note = nil, nil end
            if self.preview and stances[status] and ui.Button('Equip suggestion') then
                self.note = equip(self.preview.set)
                self.preview = nil
            end
            if self.note then ui.TextWrapped(self.note) end
        end
        ui.End()
    end
    return self
end


local gear = M.new(vana.settings.register({scope='character',defaults={loadouts={}}}))
local function clear() gear:reset() end
vana.events.on('zone_out',clear)
vana.events.on('zone_change',clear)
vana.events.on('logout',clear)
vana.events.on('present',function()
    if vana.game.zoning() or not vana.game.self() then return end
    gear:tick(vana.time.clock())
    gear:draw(vana.imgui)
end)
vana.events.on('command',function(e)
    local verb, args = e.command:lower():match('^/(%S+)%s*(.-)$')
    if verb ~= 'og' and verb ~= 'ogear' then return false end
    if vana.game.zoning() then return true end
    local result = gear:command(args)
    if result then vana.chat.write(result,106) end
    return true
end)

addon.name = 'soulspire_meter'
addon.author = 'SoulspireXI'
addon.version = '1.0.0'
addon.desc = 'Measure direct party damage and DPS. /metrics'

-- Decode only damage results confirmed by the server's battle message IDs.
-- An amount field can also contain a status ID, healing, or an item count.
local M = {}
local damage = {}
for _, id in ipairs({1,2,67,77,110,157,185,197,252,264,317,352,353,576,577}) do damage[id] = true end

-- All offsets here are zero-based bits, least significant bit first.
local function bits(data, pos, width)
    local first = math.floor(pos/8)
    local value = 0
    for i=math.ceil((pos+width)/8),first+1,-1 do value = value*256 + data:byte(i) end
    return math.floor(value / 2^(pos%8)) % 2^width
end

local function results(data)
    local limit, pos, total, hits, crits = #data*8, 150, 0, 0, 0
    local targets = bits(data,72,6)
    if targets > 15 then return end
    for _=1,targets do
        if pos+36 > limit then return end
        local count = bits(data,pos+32,4)
        if count > 8 then return end
        pos = pos+36
        for _=1,count do
            if pos+86 > limit then return end
            local msg = bits(data,pos+44,10)
            if damage[msg] then
                total = total + bits(data,pos+27,17)
                hits = hits+1
                if msg == 67 or msg == 353 then crits = crits+1 end
            end
            pos = pos+86
            if bits(data,pos-1,1) == 1 then
                if pos+37 > limit then return end
                local extra = bits(data,pos+27,10)
                if extra == 163 or extra == 229 then total = total + bits(data,pos+10,17) end
                pos = pos+37
            end
            if pos >= limit then return end
            -- Retaliation belongs to the defender.
            pos = pos+1+34*bits(data,pos,1)
            if pos > limit then return end
        end
    end
    return total, hits, crits
end

local function actor_name(id)
    local party = vana.game.party()
    for _, member in ipairs(party and party.members or {}) do
        if member.active and member.id == id then return member.name end
    end
    if id == vana.game.self() then return 'You' end
    local pet = vana.game.pet()
    if pet and pet.id == id then return pet.name end
end

function M.new()
    local self = { open={false}, paused=false }
    function self:reset()
        self.rows, self.recent, self.cursor = {}, {}, 0
        self.start, self.last, self.total = nil, nil, 0
    end
    self:reset()

    function self:receive(data, now)
        if self.paused or #data < 20 or #data > 508 then return end
        local id = bits(data,40,32)
        local name = actor_name(id)
        if not name then return end
        -- A retransmission keeps the original packet sequence and bytes.
        for _, previous in ipairs(self.recent) do
            if now-previous.at < 3 and previous.data == data then return end
        end
        local amount, hits, crits = results(data)
        if not amount or amount <= 0 then return end
        if self.last and now-self.last > 30 then self:reset() end
        self.cursor = self.cursor%64+1
        self.recent[self.cursor] = {at=now, data=data}
        self.start, self.last, self.total = self.start or now, now, self.total+amount
        local row = self.rows[id] or {name=name, damage=0, hits=0, crits=0}
        row.damage, row.hits, row.crits = row.damage+amount, row.hits+hits, row.crits+crits
        self.rows[id] = row
    end

    function self:draw(ui)
        if not self.open[1] then return end
        ui.SetNextWindowSize({390,230}, 4)
        if ui.Begin('Party damage', self.open) then
            local elapsed = self.start and math.max(1,self.last-self.start) or 1
            if ui.SmallButton('Reset') then self:reset() end
            ui.SameLine()
            if ui.SmallButton(self.paused and 'Resume' or 'Pause') then self.paused = not self.paused end
            ui.SameLine()
            ui.Text(('%d damage   %.1f DPS'):format(self.total, self.total/elapsed))
            ui.Separator()
            local sorted = {}
            for _, row in pairs(self.rows) do sorted[#sorted+1] = row end
            table.sort(sorted, function(a,b) return a.damage > b.damage end)
            if #sorted == 0 then ui.Text('Waiting for direct damage.') end
            for _, row in ipairs(sorted) do
                local name = vana.encoding.from_shift_jis(row.name) or row.name
                ui.Text(('%s   %d   %.1f DPS   %d hits   %d crits'):format(name,row.damage,row.damage/elapsed,row.hits,row.crits))
                ui.ProgressBar(row.damage/self.total, {-1,6}, '')
            end
        end
        ui.End()
    end
    return self
end


local meter = M.new()
meter.open[1] = true
local function clear() meter:reset() end
vana.events.on('zone_out',clear)
vana.events.on('zone_change',clear)
vana.events.on('logout',function() clear() meter.paused=false end)
vana.events.on('packet_in',function(e)
    if e.id == 0x028 and not e.injected and not e.blocked and not vana.game.zoning()
        and type(e.data) == 'string' and e.size == #e.data then
        meter:receive(e.data,vana.time.clock())
    end
end)
vana.events.on('present',function()
    if not vana.game.zoning() and vana.game.self() then meter:draw(vana.imgui) end
end)
vana.events.on('command',function(e)
    local cmd = e.command:lower()
    if cmd == '/metrics' then meter.open[1] = not meter.open[1]
    elseif cmd == '/metrics reset' then meter:reset()
    elseif cmd == '/metrics pause' then meter.paused = true
    elseif cmd == '/metrics resume' then meter.paused = false
    else return false end
    return true
end)

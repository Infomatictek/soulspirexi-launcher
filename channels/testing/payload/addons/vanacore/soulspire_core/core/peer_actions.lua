-- The same retail action can mean different things to two nearby players.
-- Only use a server-announced Soul, never the viewer's menu or unlocks.
local M = {}
local registry = require('core.soul_registry_generated')
local ws_ok, skills = pcall(require, 'windower.res.weapon_skills')
local ja_ok, abilities = pcall(require, 'windower.res.job_abilities')
local peers, labels, wyrm = {}, {}, {}
local TTL = 120 -- seconds, matching VanaCore. The server refreshes every 45.
local MAX_PEERS = 128

local function index_row(book, row, level)
    local resource
    -- Testing 72.DAT spells out the possessive on Bladewheel's last skill.
    if row.kind == 3 and row.id == 252 then
        resource = {en="Terpsichore's Halo"}
    elseif row.kind == 3 and ws_ok and type(skills) == 'table' then
        resource = skills[row.id]
    elseif row.kind == 2 and row.id >= 512 and row.id < 1536 and ja_ok and type(abilities) == 'table' then
        resource = abilities[row.id - 512]
    end
    local name = resource and resource.en
    if not name or name == '' or row.name == '' then return end
    -- Text alone cannot disambiguate two carriers with the same English name.
    if book[name] == nil then
        book[name] = {label=row.name, level=level or 0}
    elseif book[name] and book[name].label ~= row.name then
        book[name] = false
    end
end

-- The action loader calls this before applying the local Drachenward form.
function M.index(rows, visibility, intercessor)
    labels, wyrm = {}, {}
    -- WS and JA share one menu ID space, with JA starting at 512.
    local levels = {}
    for _, rule in ipairs(visibility) do
        local soul = registry.byJob(rule.job, rule.branch)
        if soul and rule.rule == 1 and (rule.kind == 2 or rule.kind == 3) then
            levels[soul] = levels[soul] or {}
            levels[soul][rule.id] = rule.min_level
        end
    end
    for _, row in ipairs(rows) do
        local soul = registry.byJob(row.job, row.branch)
        if soul and soul.internalKey ~= 'skyborn' then
            labels[soul] = labels[soul] or {}
            local level = levels[soul] and levels[soul][row.id]
            if row.kind == 2 and soul.internalKey == 'valkyrie' then level = intercessor[row.id] end
            index_row(labels[soul], row, level)
        end
    end
    local drw = registry.resolve('skyborn')
    local ok, kit = pcall(require, 'core.drachenward')
    if not drw or not ok then return end
    labels[drw] = {}
    for form = 0, 1 do
        local actions, rules = {}, {}
        kit.overlay(actions, rules, form)
        for i, row in ipairs(actions) do
            -- Swap (Call Wyvern) changes the look before rendering. Only
            -- the server knows its outgoing form, so leave that line alone.
            if row.id ~= 573 then
                index_row(form == 1 and wyrm or labels[drw], row, rules[i].min_level)
            end
        end
    end
end

function M.reset()
    peers = {}
end

-- Named 0x1FC announcements carry the same actor ID twice. Ignore the
-- separate 16-byte level update, which has no name or Soul key.
function M.receive(e, now)
    local d = e.data
    if e.injected or e.blocked or type(d) ~= 'string' or #d ~= e.size then return end
    if e.id == 0x017 then
        -- Patch 0183 announces the swap as system text. Protect that one
        -- line without masking the retail High Jump strike (JA 67).
        if d:byte(5) ~= 6 then return end
        local actor = d:sub(24):match('^(%a[%w_%-]+) uses High Jump%.%z*$')
        if actor and actor == d:sub(9,23):match('^[^%z]*') then
            for _, peer in pairs(peers) do
                if peer.name == actor and peer.soul.internalKey == 'skyborn' then
                    peer.swap_until = now + 2
                end
            end
        end
        return
    end
    if e.id ~= 0x1FC or #d < 24 or #d > 112 then return end
    local magic = d:sub(5, 8)
    if magic ~= 'SSSI' and magic ~= 'OXSI' then return end
    local ver, op, a, b, c, h = d:byte(9, 14)
    local id = a + b*256 + c*65536 + h*16777216
    if ver ~= 1 or id == 0 or d:sub(11, 14) ~= d:sub(15, 18) then return end
    local job, branch, n, k = d:byte(19, 22)
    local last = 22 + n + k
    if job < 1 or job > 22 or n < 2 or n > 24 or k > 64 or #d ~= math.ceil(last/4)*4
        or d:sub(last+1):find('[^%z]') then return end
    local actor = d:sub(23, 22+n)
    if not actor:match('^%a[%w_%-]+$') then return end
    if op == 0 and branch == 0 and k == 0 then
        peers[id] = nil
        return
    end
    if op ~= 1 or k < 2 then return end
    local soul = registry.resolve(d:sub(23+n, last))
    if not soul or soul.jobId ~= job or soul.branchId ~= branch then
        peers[id] = nil
        return
    end
    local count, oldest = 0, nil
    for key, peer in pairs(peers) do
        if now >= peer.expires then
            peers[key] = nil
        else
            count = count + 1
            if not oldest or peer.expires < peers[oldest].expires then oldest = key end
        end
    end
    if count >= MAX_PEERS and not peers[id] then peers[oldest] = nil end
    local previous = peers[id]
    local swap = previous and previous.name == actor and previous.soul == soul and previous.swap_until
    peers[id] = {name=actor, soul=soul, expires=now+TTL, swap_until=swap}
end

function M.label(actor, name)
    if not vana.time or not vana.time.clock then return end
    local now = vana.time.clock()
    local found
    for id, peer in pairs(peers) do
        if peer.name == actor and now < peer.expires then
            if found then return end
            found = id
        end
    end
    if not found then return end
    local entity = vana.game.entity_by_id(found)
    if not entity or entity.id ~= found or not entity.is_pc or entity.is_npc or entity.name ~= actor then return end
    local peer = peers[found]
    local soul = peer.soul
    local book = labels[soul]
    -- Costume2 sends the full Wyrm model in the player's first look slot.
    if soul.internalKey == 'skyborn' then
        if name == 'High Jump' and peer.swap_until and now < peer.swap_until then
            peer.swap_until = nil
            return
        end
        local model = entity.models and entity.models[1]
        if not model or model == 0 then return end
        if model == 2383 then book = wyrm end
    end
    local entry = book and book[name]
    if not entry or entry.label == name then return end
    -- Named announcements carry no level. A matching party slot can
    -- rule out an unlock, but the viewer's level says nothing about it.
    if entry.level > 10 and vana.game.party then
        local party = vana.game.party()
        for _, member in pairs(party and party.members or {}) do
            if member.active and member.id == found and member.main_job == soul.jobId then
                local level = member.main_job_level or 0
                if level > 0 and level < entry.level then return end
                break
            end
        end
    end
    return entry.label
end

return M

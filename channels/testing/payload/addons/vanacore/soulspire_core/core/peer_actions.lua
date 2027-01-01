-- The same retail action can mean different things to two nearby players.
-- Only use a server-announced Soul, never the viewer's menu or unlocks.
local M = {}
local registry = require('core.soul_registry_generated')
local ws_ok, skills = pcall(require, 'windower.res.weapon_skills')
local ja_ok, abilities = pcall(require, 'windower.res.job_abilities')
local peers, labels, wyrm = {}, {}, {}
local TTL = 120 -- seconds, matching VanaCore. The server refreshes every 45.
local MAX_PEERS = 128

local function index_row(book, row)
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
    if book[name] == nil then book[name] = row.name
    elseif book[name] ~= row.name then book[name] = false end
end

-- The action loader calls this before applying the local Drachenward form.
function M.index(rows)
    labels, wyrm = {}, {}
    for _, row in ipairs(rows) do
        local soul = registry.byJob(row.job, row.branch)
        if soul and soul.internalKey ~= 'skyborn' then
            labels[soul] = labels[soul] or {}
            index_row(labels[soul], row)
        end
    end
    local drw = registry.resolve('skyborn')
    local ok, kit = pcall(require, 'core.drachenward')
    if not drw or not ok then return end
    labels[drw] = {}
    for form = 0, 1 do
        local actions = {}
        kit.overlay(actions, {}, form)
        for _, row in ipairs(actions) do
            index_row(form == 1 and wyrm or labels[drw], row)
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
    if e.id ~= 0x1FC or e.injected or e.blocked or type(d) ~= 'string' or #d < 24 or #d > 112 or #d ~= e.size then return end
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
    peers[id] = {name=actor, soul=soul, expires=now+TTL}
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
    local soul = peers[found].soul
    local book = labels[soul]
    -- Costume2 sends the full Wyrm model in the player's first look slot.
    if soul.internalKey == 'skyborn' then
        -- High Jump is also the server's pre-swap label. The new form
        -- cannot tell us which action produced that line.
        if name == 'High Jump' or not entity.models or not entity.models[1] then return end
        if entity.models[1] == 2383 then book = wyrm end
    end
    return book and book[name]
end

return M

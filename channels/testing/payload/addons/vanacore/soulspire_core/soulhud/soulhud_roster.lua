local M = { list = {} }
local byKey = {}
for _, row in ipairs(require('soulhud.soulhud_roster_generated')) do
    if row.primary then
        byKey[row.key] = row
        byKey[row.id] = row
        M.list[#M.list + 1] = row
    end
end
M.ROLE_LABEL = { tank = 'Tank', healer = 'Healer', support = 'Support', damage = 'Damage' }

-- Always returns an entry (unknown soul keys fall back to a Support-styled medallion).
function M.get(key)
    local e = byKey[key]
    if e then return e end
    local k = tostring(key or '')
    if k == '' then return nil end
    return { key = k, name = (k:gsub('^%l', string.upper)), abr = string.upper(string.sub(k, 1, 3)), role = 'support' }
end

function M.known(key)
    return byKey[key] ~= nil
end

return M

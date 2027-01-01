-- The signed client supplies role IDs. Cache variants and art are local assets.
package.path = './?.lua;' .. package.path
local json = require('core.json')
local registry = require('core.soul_registry_generated')
local Service = require('core.data_service')
local function read(path)
    local f = assert(io.open(path, 'rb'))
    local data = f:read('*a')
    f:close()
    return data
end
local service = Service.new()
service.is_cache_usable = function() return true end
local config = assert(json.decode(read('data/soul-weapon-config.json')))
local talents = assert(json.decode(read('cache/talents.json')))
assert(service:_index_talents(talents))
local seen = {}
for wid, tree in pairs(talents.trees) do
    for key in pairs(tree.specVariants or {}) do
        local soul = assert(registry.byModule[key], key)
        assert(service:get_ws_tree(wid, soul.id).variant == soul.id, soul.id)
        assert(service:get_ws_tree(wid, key).variant == (tree.defaultVariant or 'generic'), key)
        seen[soul.id] = true
    end
end
local count = 0
for _ in pairs(seen) do count = count + 1 end
assert(count == 33 and #registry.ordered == 66)
for _, soul in ipairs(registry.ordered) do
    local resolve = Service.resolve_eligible_weapon_skills
    local fallback = assert(resolve(soul.jobKey, soul.id, {weapon_config=config}), soul.id)
    local with_cache = assert(resolve(soul.jobKey, soul.id, {weapon_config=config, data_service=service}))
    assert(next(fallback), soul.id)
    for k in pairs(fallback) do assert(with_cache[k], soul.id) end
    for k in pairs(with_cache) do assert(fallback[k], soul.id) end
    assert(not resolve(soul.jobKey, soul.internalKey), soul.id)
    assert(not resolve(soul.jobKey, soul.displayName), soul.id)
    assert(read('assets/crystals/' .. soul.internalKey .. '.png'):sub(2, 4) == 'PNG', soul.id)
end
assert(Service.resolve_eligible_weapon_skills('WAR', 'war_dps')[6])
assert(not Service.resolve_eligible_weapon_skills('RDM', 'war_dps'))

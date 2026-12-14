-- SoulspireXI integration for Carver's VanaStore 0.4.3, fetched directly by the launcher.
-- https://github.com/CatsAndBoats/cexi-addons/tree/7df93c65f4a009997af356cc4f775927de2a355d/addons/vanacore/vanastore
local M = {}
local protected = {}
for word in ('vanastore vana keybinds apiexplorer freecam mcp sendkey loadscreen actorscale libs hello plates minparty example-hello example-minparty example-plates customcolors crystalsocket kazenoeye metrics mobdb pivot xipivot vanacore ashita windower'):gmatch('%S+') do
    protected[word] = true
end
function M.allowed(name)
    if type(name) ~= 'string' or #name > 64 or not name:match('^[%w_%-][%w_%.%-]*$')
        or name:find('..', 1, true) or name:sub(-1) == '.' then return false end
    local key = name:lower()
    return not protected[key] and not key:match('^soulspire') and not key:match('^overlords')
end
function M.native(a)
    return a and a.framework == 'vanacore' and a.dir == 'vanacore' and not a.native and not a.plain
        and M.allowed(a.name) and M.allowed(a.slug)
end
return M

-- Native menu selection uses the ID. English macros and the local battle log
-- still pass through the retail name parser, including its formatting bytes.
local M = {}
local ok, resources = pcall(require, 'windower.res.weapon_skills')
local WS = 3

local function active()
    local api = vana.soulspire
    local who = api.enabled() and api.identity()
    if not who or not who.known then return false end
    -- Only named techniques on retail carriers need translation. Each
    -- lookup below is scoped to the current job and branch by VanaCore.
    if who.job == 2 then return who.branch == 1 or who.branch == 2 end
    if who.job == 7 then return who.branch == 1 or who.branch == 2 or who.branch == 3 end
    if who.job == 8 then return who.branch == 2 end
    if who.job == 9 or who.job == 11 then return who.branch == 2 end
    if who.job == 18 then return who.branch == 1 end
    return (who.job == 1 or who.job == 3 or who.job == 4 or who.job == 5 or who.job == 6)
        and (who.branch == 1 or who.branch == 2 or who.branch == 3)
end

-- The native lookup selects the current Soul. Only cache the immutable
-- retail names, since the same carrier can serve several different Souls.
local retailIds = {}
if ok then
    for id = 1, 216 do
        local row = resources[id]
        if row and row.en then retailIds[row.en] = id end
    end
end

local function resolve(name, outgoing)
    local api = vana.soulspire
    if not outgoing then
        local id = retailIds[name]
        local row = id and api.lookup_action(WS, id)
        if row and api.decide_visibility(WS, id) == 'show' then return row.name end
        return
    end
    local wanted = name:lower()
    for retail, id in pairs(retailIds) do
        local row = api.lookup_action(WS, id)
        if row and row.name:lower() == wanted and api.decide_visibility(WS, id) == 'show' then
            return retail
        end
    end
end

function M.outgoing(e)
    if e.blocked or type(e.message_modified) ~= 'string' then return end
    local prefix, verb, args = e.message_modified:match('^(%s*/(%a+)%s+)(.+)$')
    if not verb or (verb:lower() ~= 'ws' and verb:lower() ~= 'weaponskill') or not active() then return end
    local name, tail = args:match('^"([^"]+)"(.*)$')
    if not name then name, tail = args:match('^([^%s"]+)(.*)$') end
    if not name or (tail ~= '' and not tail:match('^%s')) then return end
    local original = resolve(name, true)
    if original then e.message_modified = prefix .. '"' .. original .. '"' .. tail end
end

function M.incoming(e)
    local line = e.message_modified
    local mode = (e.mode or 0) % 256
    if e.blocked or e.injected or type(line) ~= 'string' or mode < 16 or mode >= 200 then return end
    local plain = line:gsub('[\030\031\127].', '')
    local actor, verb, body = plain:match('^(%a+%d*) (%a+) (.+)$')
    if not ({uses=true,use=true,readies=true,ready=true})[verb] or not active() then return end
    local id = vana.game.self()
    local me = id and id ~= 0 and vana.game.entity_by_id(id)
    if not me or (actor ~= me.name and actor ~= 'You') then return end
    local field = body:match('^[^.,!\r\n]*')
    local name = field:match('^(.-) on ') or field
    local label = resolve(name, false)
    if not label then return end
    local pos, left = 1, #actor + #verb + 2
    while pos <= #line do
        local b = line:byte(pos)
        if b == 30 or b == 31 or b == 127 then pos = pos + 2
        elseif left == 0 then break
        else left, pos = left - 1, pos + 1 end
    end
    if line:sub(pos, pos+#name-1) == name then
        e.message_modified = line:sub(1,pos-1) .. label .. line:sub(pos+#name)
    end
end

function M.register()
    local api = vana.soulspire
    if not ok or not api or not api.enabled or not api.identity or not api.lookup_action or
        not api.decide_visibility or not vana.game or not vana.game.self or not vana.game.entity_by_id then return end
    vana.events.on('text_out', M.outgoing)
    vana.events.on('text_in', M.incoming)
end
return M

-- Native menu selection uses the ID. English macros and the battle log
-- still pass through the retail name parser, including its formatting bytes.
local M = {}
local peers
local ok, resources = pcall(require, 'windower.res.weapon_skills')
local JA, WS = 2, 3

local function active()
    local api = vana.soulspire
    local who = api.enabled() and api.identity()
    if not who or not who.known then return false end
    -- Only named techniques on retail carriers need translation. Each
    -- lookup below is scoped to the current job and branch by VanaCore.
    if who.job == 2 and who.branch == 3 then return false end
    if who.job == 19 and who.branch == 2 then return false end
    return (who.job or 0) >= 1 and who.job <= 22 and (who.branch or 0) >= 1 and who.branch <= 3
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

-- The other Dancer Souls share these command names. Translate only for
-- Dervish, using the active menu for its labels and level restrictions.
local danceIds = {
    ['Quickstep']=713, ['Box Step']=714, ['Stutter Step']=715, ['Feather Step']=824,
    ['Curing Waltz II']=703, ['Curing Waltz III']=704, ['Curing Waltz IV']=705, ['Curing Waltz V']=823,
    ['Animated Flourish']=716, ['Desperate Flourish']=717, ['Reverse Flourish']=718,
    ['Violent Flourish']=719, ['Building Flourish']=720, ['Wild Flourish']=721,
    ['Climactic Flourish']=776, ['Striking Flourish']=825, ['Ternary Flourish']=826,
}
-- Keep existing macros for the two Dervish-only commands after the DAT rename.
local formerNames = { ['pirouette deflect']=966, ['dazzling cadence']=967 }

local function isDervish()
    local who = vana.soulspire.identity()
    return who and who.known and who.job == 19 and who.branch == 3
end

local function resolve(name, outgoing, kind, ids)
    local api = vana.soulspire
    if not outgoing then
        local id = ids[name]
        local row = id and api.lookup_action(kind, id)
        if row and api.decide_visibility(kind, id) == 'show' then return row.name end
        return
    end
    local wanted = name:lower()
    local former = kind == JA and formerNames[wanted]
    if former and api.decide_visibility(JA, former) == 'show' then
        local row = api.lookup_action(JA, former)
        return row and row.name
    end
    for retail, id in pairs(ids) do
        local row = api.lookup_action(kind, id)
        if row and row.name:lower() == wanted and api.decide_visibility(kind, id) == 'show' then
            return retail
        end
    end
end

function M.outgoing(e)
    if e.blocked or type(e.message_modified) ~= 'string' then return end
    local prefix, verb, args = e.message_modified:match('^(%s*/(%a+)%s+)(.+)$')
    if not verb then return end
    verb = verb:lower()
    local dance = verb == 'ja' or verb == 'jobability'
    if not dance and verb ~= 'ws' and verb ~= 'weaponskill' then return end
    if not active() or (dance and not isDervish()) then return end
    local name, tail = args:match('^"([^"]+)"(.*)$')
    if not name then name, tail = args:match('^([^%s"]+)(.*)$') end
    if not name or (tail ~= '' and not tail:match('^%s')) then return end
    local original = resolve(name, true, dance and JA or WS, dance and danceIds or retailIds)
    if original then e.message_modified = prefix .. '"' .. original .. '"' .. tail end
end

function M.incoming(e)
    local line = e.message_modified
    local mode = (e.mode or 0) % 256
    if e.blocked or e.injected or type(line) ~= 'string' or mode < 16 or mode >= 200 then return end
    local plain = line:gsub('[\030\031\127].', '')
    local actor, verb, body = plain:match('^(%a[%w_%-]*) (%a+) (.+)$')
    if not ({uses=true,use=true,readies=true,ready=true})[verb] or not vana.soulspire.enabled() then return end
    local id = vana.game.self()
    local me = id and id ~= 0 and vana.game.entity_by_id(id)
    if not me or not me.name or me.name == '' then return end
    local field = body:match('^[^.,!\r\n\007]*')
    local name = field:match('^(.-) on ') or field
    local label
    if actor == me.name or actor == 'You' then
        if not active() then return end
        label = resolve(name, false, WS, retailIds)
        if not label and danceIds[name] and isDervish() then
            label = resolve(name, false, JA, danceIds)
        end
    elseif peers then
        label = peers.label(actor, name)
    end
    if not label or label == name then return end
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

function M.register(peer_actions)
    peers = peer_actions
    local api = vana.soulspire
    if not ok or not api or not api.enabled or not api.identity or not api.lookup_action or
        not api.decide_visibility or not vana.game or not vana.game.self or not vana.game.entity_by_id then return end
    vana.events.on('text_out', M.outgoing)
    vana.events.on('text_in', M.incoming)
end
return M

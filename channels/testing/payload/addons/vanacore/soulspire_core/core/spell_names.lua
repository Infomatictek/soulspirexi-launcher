-- The menu resolves Soul names by spell ID. Retail still parses commands
-- and formats battle messages with the original names for those same IDs.
local M = {}
local SPELL = 1
-- VanaCore ships this static resource table even with both compatibility
-- layers off. Its development-only gamedata directory is absent in packages.
local ok, spells = pcall(require, 'windower.res.spells')
local by_name = {}
if ok and type(spells) == 'table' then
    for id, row in pairs(spells) do
        if type(id) == 'number' and type(row) == 'table' and type(row.en) == 'string' then
            local name = row.en:lower()
            if by_name[name] == nil then by_name[name] = id else by_name[name] = false end
        end
    end
end

-- Older native builds may only implement part of this API. Leave
-- retail parsing intact if the matching runtime is not installed.
function M.register()
    local api = vana.soulspire
    if not next(by_name) or not api or not api.enabled or not api.lookup_action
        or not api.decide_visibility or not api.search_actions or not api.companions_enabled
        or not vana.game or not vana.game.self or not vana.game.entity_by_id then
        if vana.log then vana.log('Soulspire: spell name support unavailable on this client') end
        return
    end
    vana.events.on('text_out', M.outgoing)
    vana.events.on('text_in', M.incoming)
end

local function retail_name(name)
    local api = vana.soulspire
    -- Leave native commands (including existing macros) with the game.
    if by_name[name:lower()] ~= nil then return end
    local wanted, match = name:lower(), nil
    local function consider(id)
        local row = api.lookup_action(SPELL, id)
        if row and row.name:lower() == wanted and api.decide_visibility(SPELL, id) == 'show' then
            if match and match ~= id then return false end
            match = id
        end
        return true
    end
    -- search_actions covers the current Soul's static actions. Echoes are
    -- stored separately and dynamic spellbooks have their own native parser.
    for _, row in ipairs(api.search_actions(name)) do
        if row.kind == SPELL and not consider(row.id) then return end
    end
    if api.companions_enabled() then
        for id = 896, 961 do
            if not consider(id) then return end
        end
    end
    local spell = match and spells[match]
    if spell and by_name[spell.en:lower()] == match then return spell.en end
end

-- text_out runs after command handlers and before retail parsing. Modify
-- only the name in place to keep macro targets, waits and timing intact.
function M.outgoing(e)
    local line = e.message_modified
    if e.blocked or type(line) ~= 'string' then return end
    local prefix, verb, args = line:match('^(%s*/(%a+)%s+)(.+)$')
    if not verb or (verb:lower() ~= 'ma' and verb:lower() ~= 'magic') or not vana.soulspire.enabled() then return end
    local name, tail = args:match('^"([^"]+)"(.*)$')
    if not name then name, tail = args:match('^([^%s"]+)(.*)$') end
    if not name or (tail ~= '' and not tail:match('^%s')) then return end
    local original = retail_name(name)
    if original then e.message_modified = prefix .. '"' .. original .. '"' .. tail end
end

-- Match only the local caster. Another Soul (or a mob) may use the
-- same underlying spell ID for a completely different spell.
local phrases = {
    ' casts ', ' starts casting ', ' cannot cast ', ' leads the casting of ',
    ' does not have enough MP to cast ', ' lacks the ninja tools to cast ',
    "'s ",
}

-- Find the exact field rather than substituting a word globally. Retail
-- names can contain punctuation (D. Shantotto) and tier suffixes.
local function spell_field(plain, me)
    local actor = plain:match('^(%a+)')
    if actor == me or actor == 'You' then
        for _, phrase in ipairs(phrases) do
            local head = actor .. phrase
            if plain:sub(1, #head) == head then
                local body = plain:sub(#head + 1)
                if phrase == "'s " then return head, body:match('^(.-) has no effect') end
                local name = body:match('^(.-) on ')
                if name and by_name[name:lower()] then return head, name end
                for stop in body:gmatch('()[.,]') do
                    name = body:sub(1, stop - 1)
                    if by_name[name:lower()] then return head, name end
                end
                return
            end
        end
    end
    -- Caster-only failures in the English message table.
    if plain:find('^You cannot use ') then
        return 'You cannot use ', plain:match('^You cannot use (.-) in this area%.')
    end
    -- The game can deliver message 313 with a native break or as two lines.
    local head, name = plain:match('^(.-is out of range%.[%s\007]*Unable to cast )(.+)%.$')
    if head then return head, name end
    if plain:find('^Unable to cast ') then
        return 'Unable to cast ', plain:match('^Unable to cast (.+)%.$')
    end
    return '', plain:match('^(.-) cannot be cast on ')
end

local controls = '[\030\031\127].'
function M.incoming(e)
    local line = e.message_modified
    local mode = (e.mode or 0) % 256
    if e.blocked or e.injected or type(line) ~= 'string' or mode < 16 or mode >= 200
        or (not line:find('cast', 1, true) and not line:find(' has no effect', 1, true)
            and not line:find(' cannot use ', 1, true))
        or not vana.soulspire.enabled() then return end
    local id = vana.game.self()
    local me = id and id ~= 0 and vana.game.entity_by_id(id)
    if not me or not me.name or me.name == '' then return end
    local plain = line:gsub(controls, '')
    local head, name = spell_field(plain, me.name)
    local spell = name and by_name[name:lower()]
    if not spell or vana.soulspire.decide_visibility(SPELL, spell) ~= 'show' then return end
    local row = vana.soulspire.lookup_action(SPELL, spell)
    if not row or row.name == '' or row.name == name then return end

    -- Walk past the actor and colour/name codes to the actual spell
    -- field, even when the actor has the same name as the spell.
    local start, visible = 1, 0
    while start <= #line do
        local b = line:byte(start)
        if b == 30 or b == 31 or b == 127 then
            start = start + 2
        elseif visible == #head then
            break
        else
            start, visible = start + 1, visible + 1
        end
    end
    if line:sub(start, start+#name-1) == name then
        e.message_modified = line:sub(1,start-1) .. row.name .. line:sub(start+#name)
    end
end
return M

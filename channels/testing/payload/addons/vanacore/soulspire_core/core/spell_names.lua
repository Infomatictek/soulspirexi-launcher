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

-- The combat log uses unshifted job ability IDs. Keep a separate name
-- index so a spell and an ability with the same name cannot cross over.
local ok_ja, abilities = pcall(require, 'windower.res.job_abilities')
local by_ability = {}
if ok_ja and type(abilities) == 'table' then
    for id, row in pairs(abilities) do
        if type(id) == 'number' and type(row) == 'table' and type(row.en) == 'string' then
            local name = row.en:lower()
            if by_ability[name] == nil then by_ability[name] = id else by_ability[name] = false end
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

-- The caster owns the spell name. Never apply the local book to an Echo.
-- Require a unique, active party member and a matching server identity.
local function echo_name(actor, spell)
    if not vana.soulspire.echo_spell_name or not vana.game.party then return end
    local party = vana.game.party()
    local member
    for _, row in pairs(party and party.members or {}) do
        if row.active and row.name == actor then
            if member then return end
            member = row
        end
    end
    if member and type(member.id) == 'number' and member.id > 0 then
        return vana.soulspire.echo_spell_name(member.id, spell, actor)
    end
end

local phrases = {
    ' casts ', ' starts casting ', ' cannot cast ', ' leads the casting of ',
    ' does not have enough MP to cast ', ' lacks the ninja tools to cast ',
    "'s ",
}

-- Find the exact field rather than substituting a word globally. Retail
-- names can contain punctuation (D. Shantotto) and tier suffixes.
local function spell_field(plain, me)
    local actor = plain:match('^(%a+%d*)')
    if actor then
        local echo
        if actor ~= me and actor ~= 'You' then echo = actor end
        for _, phrase in ipairs(phrases) do
            local head = actor .. phrase
            if plain:sub(1, #head) == head then
                local body = plain:sub(#head + 1)
                if phrase == "'s " then return head, body:match('^(.-) has no effect'), echo end
                local name = body:match('^(.-) on ')
                if name and by_name[name:lower()] then return head, name, echo end
                for stop in body:gmatch('()[.,]') do
                    name = body:sub(1, stop - 1)
                    if by_name[name:lower()] then return head, name, echo end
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

local function local_ability(plain, me)
    local actor, verb, body = plain:match('^(%a+%d*) (uses?) (.+)$')
    if not actor or (actor ~= me and actor ~= 'You') then return end
    local identity = vana.soulspire.identity and vana.soulspire.identity()
    if not identity or not identity.known or identity.job ~= 3 or identity.branch ~= 3
        or (identity.effective_level or 0) < 10 then return end
    -- A following sentence can contain 'on' (for example, No effect on ...).
    local field = body:match('^[^.,!\r\n]*')
    local name = field:match('^(.-) on ') or field
    local id = by_ability[name:lower()]
    if not id then return end
    -- Native 0x0AC manages the submenu. There is no static visibility row.
    local action = vana.soulspire.lookup_action(2, id + 512)
    if action then return actor .. ' ' .. verb .. ' ', name, action.name end
end

local controls = '[\030\031\127].'
function M.incoming(e)
    local line = e.message_modified
    local mode = (e.mode or 0) % 256
    if e.blocked or e.injected or type(line) ~= 'string' or mode < 16 or mode >= 200
        or (not line:find('cast', 1, true) and not line:find(' has no effect', 1, true)
            and not line:find(' use ', 1, true) and not line:find(' uses ', 1, true))
        or not vana.soulspire.enabled() then return end
    local id = vana.game.self()
    local me = id and id ~= 0 and vana.game.entity_by_id(id)
    if not me or not me.name or me.name == '' then return end
    local plain = line:gsub(controls, '')
    local head, name, label = local_ability(plain, me.name)
    if not head then
        local echo
        head, name, echo = spell_field(plain, me.name)
        local spell = name and by_name[name:lower()]
        if not spell then return end
        if echo then
            label = echo_name(echo, spell)
        elseif vana.soulspire.decide_visibility(SPELL, spell) == 'show' then
            local row = vana.soulspire.lookup_action(SPELL, spell)
            label = row and row.name
        end
    end
    if not label or label == '' or label == name then return end

    -- Walk past the actor and colour/name codes to the actual action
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
        e.message_modified = line:sub(1,start-1) .. label .. line:sub(start+#name)
    end
end
return M

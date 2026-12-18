addon.name = 'soulspire_check'
addon.author = 'SoulspireXI'
addon.version = '1.1.0'
addon.desc = 'Add exact level, evasion and defense to your own monster checks.'

local visibility=dofile(addon.path..'/../soulspire_core/core/monster_visibility.lua')

vana.events.on('zone_out',visibility.reset)
vana.events.on('zone_change',visibility.reset)
vana.events.on('logout',visibility.reset)
local function word(s, i)
    return s:byte(i) + 256 * s:byte(i + 1)
end

local function uint(s, i)
    return word(s, i) + 65536 * word(s, i + 2)
end


vana.events.on('packet_in', function(e)
    if visibility.receive(e) then return true end
    if e.id ~= 0x029 or e.injected or e.blocked or vana.game.zoning() then return end
    local data = e.data
    if type(data) ~= 'string' or #data ~= 28 or e.size ~= 28 then return end
    local message = word(data,25) % 32768
    if message < 170 or message > 178 or uint(data,5) ~= vana.game.self() then return end
    local mob, level = vana.game.entity(word(data,23)), uint(data,13)
    if not visibility.visible(mob,visibility.current()) or mob.id ~= uint(data,9) or level < 1 or level > 255 then return end
    local rating = { 'high', 'even', 'low' }
    local n = message-170
    vana.chat.write(('%s   Lv %d   EVA %s   DEF %s'):format(mob.name, level, rating[1+math.floor(n/3)], rating[1+n%3]),106)
end)

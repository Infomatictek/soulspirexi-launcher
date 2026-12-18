addon.name = 'soulspire_guide'
addon.author = 'SoulspireXI'
addon.version = '1.1.0'
addon.desc = 'Show target details and live monster scouting reports. /mobdb or /md'

local visibility=dofile(addon.path..'/../soulspire_core/core/monster_visibility.lua')

local elements = { 'Fire', 'Ice', 'Wind', 'Earth', 'Thunder', 'Water', 'Light', 'Dark' }
local function word(s, i)
    return s:byte(i) + 256 * s:byte(i + 1)
end

local function uint(s, i)
    return word(s, i) + 65536 * word(s, i + 2)
end

local function target()
    local t = vana.game.target()
    if not t or not t.active then return end
    local e = vana.game.entity(t.index)
    if e and e.id == t.id and e.is_monster and e.valid_target and e.hpp > 0 then return e end
end

local function details(data)
    local lo, hi, flags = data:byte(10, 12)
    local parts = { flags % 2 == 1 and 'Aggressive' or 'Passive' }
    if flags >= 2 then parts[#parts+1] = 'Links' end
    if lo > 0 and hi >= lo then parts[#parts+1] = ('Lv %d-%d'):format(lo, hi) end
    local weak = {}
    for i, name in ipairs(elements) do
        if math.floor(data:byte(17) / 2^(i-1)) % 2 == 1 then weak[#weak+1] = name end
    end
    return table.concat(parts, '  /  '), #weak > 0 and 'Weak to ' .. table.concat(weak, ', ') or nil
end


local prefs = vana.settings.register({defaults={visible=true}})
local report, check
local function clear() report, check = nil, nil end
local function reset()
    clear()
    visibility.reset()
end
vana.events.on('zone_out',reset)
vana.events.on('zone_change',reset)
vana.events.on('logout',reset)

vana.events.on('packet_in', function(e)
    if visibility.receive(e) then return true end
    if (e.id ~= 0x1FE and e.id ~= 0x029) or e.injected or e.blocked or vana.game.zoning() then return end
    local data = e.data
    if e.id == 0x029 then
        if type(data) ~= 'string' or #data ~= 28 or e.size ~= 28 or uint(data,5) ~= vana.game.self() then return end
        local msg, id, level = word(data,25)%32768, uint(data,9), uint(data,13)
        if msg == 249 then
            report = nil
            check = {id=id, expires=vana.time.clock()+30, text='Impossible to gauge'}
        elseif msg >= 170 and msg <= 178 and level > 0 and level <= 255 then
            check = {id=id, expires=vana.time.clock()+30, text='Level ' .. level}
        end
        return
    end
    if type(data) ~= 'string' or #data ~= 20 or e.size ~= 20 or data:sub(5,8) ~= 'SSFG' then return end
    if data:byte(9) == 1 and data:byte(12) < 4 then
        local mob = vana.game.entity(word(data,19))
        if mob and mob.is_monster and mob.id == uint(data,13) then
            local info, weak = details(data)
            report = {id=mob.id, expires=vana.time.clock()+30, info=info, weak=weak}
        end
    end
    return true
end)

vana.events.on('command', function(e)
    local cmd = e.command:lower()
    if cmd ~= '/mobdb' and cmd ~= '/md' then return false end
    prefs.data.visible = not prefs.data.visible
    prefs:save()
    return true
end)

vana.events.on('present',function()
    if not prefs.data.visible or vana.game.zoning() then return end
    local mob = target()
    if not mob then clear() return end
    if not visibility.visible(mob,visibility.current()) then return end
    local focus = mob.target_index > 0 and vana.game.entity(mob.target_index)
    local state = focus and focus.is_pc and ('Targets ' .. focus.name) or (mob.claimed and 'Claimed' or 'Unclaimed')
    local title = ('%s   %.1fy   %s'):format(mob.name, mob.distance_yalms, state)
    local ui = vana.imgui
    ui.SetNextWindowPos({24,150},4)
    if ui.Begin('Field guide',nil,64+32) then -- auto-size, no collapse
        ui.TextColored({1,0.85,0.55,1},vana.encoding.from_shift_jis(title) or title)
        if check and check.id == mob.id and check.expires > vana.time.clock() then ui.Text(check.text) end
        if report and report.id == mob.id and report.expires > vana.time.clock() then
            ui.Text(report.info)
            if report.weak then ui.Text(report.weak) end
        elseif not check or check.id ~= mob.id or check.expires <= vana.time.clock() then
            ui.Text('Use /check to scout this target.')
        end
    end
    ui.End()
end)

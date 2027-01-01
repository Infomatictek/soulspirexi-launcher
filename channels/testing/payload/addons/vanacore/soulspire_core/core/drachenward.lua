-- The server's drg_tank HUD packet selects the form. Never inject a model
-- or change a target here. Carrier IDs remain stable across High Jump.
local M = {}
local kit = {
    {2,573,10, 'High Jump','Skycall','Trade places with your partner. Both keep their own HP.'},
    {2,577,10, 'Skyward Guard','Wing Mantle','Guard the next magic hit.','Guard the next physical hit.'},
    {2,578,10, 'Grounding Cry','Horrid Roar','Challenge one enemy within 15 yalms.'},
    {2,785,30, 'Crest Oath','Blood Scent','Choose an ally for magic wards. Target self to clear.','Toggle trading a guard ward for +25% to the next weapon skill.'},
    {2,579,50, 'Skybreaker','Rending Maw','Strike harder when your partner has at least 80% HP.'},
    {3,112,10, 'Sky Challenge','Dominion Roar','Build extra enmity. Detonation.'},
    {3,113,10, 'Scale Mantle','Wing Veil','Shield yourself against magic. Induration.','Shield yourself against physical hits. Induration.'},
    {3,114,20, 'Wing Guard','Scale Bequest','Bank a shield for your partner. Scission.'},
    {3,115,30, 'Cloud Lance','Piercing Breath','Strike with extra accuracy. Transfixion.'},
    {3,116,40, 'Red Thermals','Searing Breath','Drain HP from the enemy. Liquefaction.'},
    {3,117,50, 'Drake Shelter','Life Call','Restore your resting partner up to 80% HP. Reverberation.'},
    {3,118,60, 'Sky Defiance','Dread Gaze','Double bonus enmity below half HP. Fragmentation.'},
    {3,119,75, 'Cloud Fortress','Tyrant Fang','Reduce magic damage to your marked ally. Distortion.','Bite harder against enemies below 30% HP. Distortion.'},
}
function M.overlay(actions, visibility, form)
    if form ~= 0 and form ~= 1 then return end
    local function put(list, row)
        for i, v in ipairs(list) do
            if v.job == 14 and v.branch == 2 and v.kind == row.kind and v.id == row.id then
                list[i] = row
                return
            end
        end
        list[#list+1] = row
    end
    for _, v in ipairs(kit) do
        put(actions, {job=14, branch=2, kind=v[1], id=v[2], name=form == 1 and v[5] or v[4],
                      description=form == 1 and v[7] or v[6]})
        put(visibility, {job=14, branch=2, kind=v[1], id=v[2], min_level=v[3], rule=1})
    end
end
local lift, distance = { roam = 45, lock = 4 }, 2.15
local sides = { left = -20, center = 0, right = 20 }
local side = 'center'
local view

local function say(message)
    print('[Drachenward] ' .. message)
end

local function mode()
    local target = type(vana) == 'table' and vana.game and type(vana.game.target) == 'function' and vana.game.target() or nil
    return target and target.locked and 'lock' or 'roam'
end

-- Match VanaCore's fallback for invalid or out-of-range camera settings.
local function number(key, default, low, high)
    local value = type(vana) == 'table' and vana.config and type(vana.config.get) == 'function'
        and tonumber(vana.config.get('camera', key, '')) or nil
    if value and value >= low and value <= high then return value end
    return default
end

local function offset(axis)
    return number('offset.' .. axis, 0, -45, 45)
end

local function clampOffset(value)
    return math.max(-45, math.min(45, value))
end

local function camera(active)
    if type(vana) ~= 'table' or not vana.config or type(vana.config.get) ~= 'function'
        or type(vana.config.set) ~= 'function' or not vana.camera or type(vana.camera.preview) ~= 'function' then
        return
    end
    local get, set = vana.config.get, vana.config.set
    if not active then
        if not view then return end
        -- Preserve any preferences the player changed in /vana during the preview.
        vana.camera.preview('offset.x', offset('x'))
        vana.camera.preview('offset.y', offset('y'))
        vana.camera.preview('battle.distance', number('battle.distance', 1, 0.1, 10))
        if view.changed and get('camera', 'zoom') == 'distance' then
            if not set('camera', 'zoom', view.zoom) then say('Check True Zoom in /vana. Restore failed.') end
        end
        view = nil
        return
    end
    if not view then
        view = {
            zoom = get('camera', 'zoom'),
            x = offset('x'),
            y = offset('y'),
            distance = number('battle.distance', 1, 0.1, 10),
        }
        local zoom = (view.zoom or 'game'):lower()
        if zoom ~= 'distance' and zoom ~= '1' and zoom ~= 'on' then
            view.changed = set('camera', 'zoom', 'distance')
            if not view.changed then say('Enable True Zoom for lock-on distance.') end
        end
    end
    -- VanaCore rereads settings on the next frame after a zoom change.
    local key = mode()
    local shift = key == 'lock' and sides[side] or 0
    vana.camera.preview('offset.x', clampOffset(view.x + shift))
    vana.camera.preview('offset.y', clampOffset(view.y + lift[key]))
    vana.camera.preview('battle.distance', math.max(0.1, math.min(10, view.distance * distance)))
end


-- Only consult the native cache at addon load. After a job or zone
-- transition the old snapshot can outlive the player it described.
function M.cached_form()
    local api = vana.soulspire
    if not api or not api.hud or not vana.game or not vana.game.self then return end
    local id, _, job, level = vana.game.self()
    if not id or job ~= 14 or (level or 0) < 10 then return end
    local identity = api.identity and api.identity()
    if identity and identity.known and (identity.job ~= 14 or identity.branch ~= 2) then return end
    local snap = api.hud()
    if snap and snap.soul_key == 'drg_tank' and type(snap.kv) == 'table' then
        return tonumber(snap.kv.wyrm)
    end
end

function M.update(actions, form)
    if form ~= 1 and form ~= 0 then form = nil end
    if M.form == form then return end
    M.form = form
    if form ~= 1 then camera(false) end
    if actions and actions.sync_to_native then actions:sync_to_native(form) end
end
function M.present()
    if M.form == 1 then camera(true) end
end
function M.command(cmd)
    if M.form ~= 1 or type(cmd) ~= 'string' then return false end
    local low = cmd:match('^%s*(.-)%s*$'):lower()
    local arg = low:match('^/naul%s+(.+)$') or low:match('^/drachenward%s+(.+)$')
    if not arg then return false end
    if (arg == 'up' or arg == 'down') then
        local key = mode()
        -- Step from the visible position, even if the saved offset plus
        -- our default was already outside the game's display range.
        local base = view and view.y or offset('y')
        local height = clampOffset(base + lift[key])
        height = clampOffset(height + (arg == 'up' and 5 or -5))
        lift[key] = height - base
        say(key .. ' position ' .. height .. '%')
    elseif sides[arg] then
        side = arg
        say('Lock-on position ' .. side)
    elseif (arg == 'far' or arg == 'near') then
        distance = math.max(0.75, math.min(3, distance + (arg == 'far' and 0.15 or -0.15)))
        say(string.format('Lock-on distance %.2fx', distance))
    else
        return false
    end
    return true
end
return M

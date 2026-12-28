-- Status > Soul Levels. Keep native Job Levels selection and navigation intact.
local registry = require('core.soul_registry_generated')
local protocol = require('soulforge.soulforge_state')
local C = require('core.imgui_constants')
local M = {}
local menu, trigger, cancel, direction, open, fallback
local owner, rows, message, retry, deadline
local sequence, nextRequest = 0, 0

local function close()
    if cancel then vana.gameui.off(cancel) end
    open, cancel, owner, rows, message, retry, deadline = nil
end

local function suspend()
    close()
    if trigger then vana.gameui.off(trigger) end
    trigger, direction = nil
end

function M.reset()
    suspend()
    menu, fallback = nil
end

local function show()
    if open then return end
    local id = vana.game.self()
    if not id or id == 0 then return end
    sequence = sequence % 65535 + 1
    open, owner, message = true, id, 'Loading Soul Levels...'
    if menu then cancel = vana.gameui.catch(menu, 'cancel', close) end
end

local function request(now)
    if not deadline and now >= nextRequest then
        local packet = protocol.encodePacket(11, sequence, 0, 0)
        vana.packets.inject(false, protocol.PACKET_C2S_ID, string.char(unpack(packet)))
        nextRequest, deadline = now + 1.1, now + 3
    elseif deadline and now >= deadline then
        if retry then
            message = 'Soul Levels unavailable. Close and reopen to retry.'
        else
            retry, deadline = true, nil
        end
    end
end

-- Consume only our own reply on the shared Soulforge transport. Publish all
-- 22 rows together, after checking the character, sequence and every level.
function M.receive(e)
    local d = e.data
    if e.id ~= protocol.PACKET_S2C_ID or type(d) ~= 'string' or d:sub(5,8) ~= 'OXTL'
        or d:sub(13,21) ~= 'SSLEVELS|' then return false end
    if not open or e.injected or d:byte(9) ~= 1 then return true end
    local n = d:byte(11) + 256 * d:byte(12)
    if n > 236 or 12 + n > math.min(e.size or #d, #d) then return true end
    local id, seq, data = d:sub(13, 12 + n):match('^SSLEVELS|(%d+)|(%d+)|(.+)$')
    if tonumber(id) ~= owner or tonumber(seq) ~= sequence then return true end
    if data == 'unavailable' then
        message, deadline = 'Soul progression is unavailable for this character.', math.huge
        return true
    end
    if #data ~= 154 or data:find('%D') then return true end
    local result = {}
    for job = 1, 22 do
        local pos = (job - 1) * 7 + 1
        local row = { equipped = tonumber(data:sub(pos, pos)) }
        if row.equipped > 3 then return true end
        for branch = 1, 3 do
            local i = pos + branch * 2
            local level = tonumber(data:sub(i - 1, i))
            if level > 75 or (level < 10 and level ~= 0) or (level == 0 and row.equipped == branch) then
                return true
            end
            row[branch] = level
        end
        result[job] = row
    end
    rows, message = result, nil
    return true
end

local function jobRow(window)
    if not window or window.closing or window.hidden then return end
    for _, row in ipairs(window.rows) do
        if not row.disabled and row.text:lower():gsub('%s+', ''):match('^joblevels?$') then
            return row
        end
    end
end

-- Discover the Status layout by its label, without assuming a retail row ID.
function M.inspect(name)
    if not (vana.gameui and vana.gameui.window and vana.gameui.catch) then return end
    if name == 'joblevel' then fallback = true end
    if not menu and jobRow(vana.gameui.window(name)) then menu = name end
end

local flags = C.WindowFlags.NoMove + C.WindowFlags.NoResize + C.WindowFlags.NoCollapse
    + C.WindowFlags.NoSavedSettings + C.WindowFlags.NoFocusOnAppearing + C.WindowFlags.NoNav
    + C.WindowFlags.NoScrollbar + C.WindowFlags.NoScrollWithMouse

local function drawGrid(ui, w, h)
    local dl = ui.GetWindowDrawList()
    local x, y = ui.GetCursorScreenPos()
    local line = h / 23
    local col = w / 3.32
    local gold, white, dim = 0xFF8CDAFF, 0xFFF7F2EA, 0xFFAEA29A
    local function text(left, top, color, label)
        dl:AddText({left, top}, color, label)
    end
    ui.SetWindowFontScale(math.min(1.2, (line - 2) / ui.GetFontSize(),
        (col - 12) / ui.CalcTextSize('Imperial Archer   75')))
    if message then
        text(x, y, white, message)
    else
        for job, row in ipairs(rows) do
            local top = y + (job - 1) * line
            if job % 2 == 1 then
                dl:AddRectFilled({x, top}, {x + w, top + line}, 0x12FFFFFF)
            end
            text(x + 3, top, gold, registry.byJob(job, 1).jobKey)
            for branch = 1, 3 do
                local right = x + w - (3 - branch) * col - 5
                local value = row[branch] == 0 and '--' or tostring(row[branch])
                local color = row[branch] == 0 and dim or (branch == row.equipped and gold or white)
                text(right - col + 12, top, color, registry.byJob(job, branch).displayName)
                text(right - ui.CalcTextSize(value), top, color, value)
            end
        end
        text(x + 3, y + 22 * line, gold, 'Gold = equipped')
        text(x + w * 0.42, y + 22 * line, dim, '-- = locked until job level 10')
    end
    ui.SetWindowFontScale(1)
end

function M.present(now, suspended)
    if not menu and not fallback then return end
    local game, ui = vana.gameui, vana.imgui
    if suspended or (vana.ui.interface_hidden and vana.ui.interface_hidden()) then
        suspend()
        return
    end
    local win = menu and game.window(menu)
    local row = jobRow(win)
    if menu and not row then M.reset() return end
    if row and not win.focused then suspend() return end
    if not row then
        -- If localized sprites cannot be read, accompany the Job Levels panel.
        win = game.window('joblevel')
        if not win or win.closing or win.hidden then M.reset() return end
    end

    local sw, sh = vana.ui.screen()
    local left, right = win.x, sw - win.x - win.w
    local side = left > right and 'left' or 'right'
    local function beside(w)
        local x = side == 'left' and win.x - w - 4 or win.x + win.w + 4
        return math.max(0, math.min(x, sw - w))
    end
    if row then
        if side ~= direction then
            if trigger then game.off(trigger) end
            direction = side
            trigger = game.catch(menu, side, row.id, show)
        end
        if open and not row.cursor then close() end
    elseif not open then
        show()
    end

    if not open then
        if not row then return end
        local w, h = math.max(row.w, 150), math.max(row.h, 32)
        ui.SetNextWindowPos({beside(w), math.max(0, math.min(row.y, sh - h))}, C.Cond.Always)
        ui.SetNextWindowSize({w, h}, C.Cond.Always)
        ui.PushStyleVar(C.StyleVar.WindowPadding, {0, 0})
        local visible = ui.Begin('##SSSoulLevelsButton', nil, flags + C.WindowFlags.NoTitleBar)
        ui.PopStyleVar()
        if visible then
            local label = side == 'left' and '< Soul Levels' or 'Soul Levels >'
            if ui.Button(label, {w, h}) and (row.cursor or game.press(menu, row.id, 0)) then show() end
        end
        ui.End()
        return
    end

    if vana.game.self() ~= owner then M.reset() return end
    if not rows then request(now) end
    local w = math.min(sw - 12, math.max(math.min(760, sw - win.w - 12), 590))
    local h = math.min(sh - 12, 598)
    ui.SetNextWindowPos({beside(w), math.max(0, math.min(win.y, sh - h))}, C.Cond.Always)
    ui.SetNextWindowSize({w, h}, C.Cond.Always)
    local keep = {true}
    ui.PushStyleColor(C.Col.WindowBg, {0.04, 0.08, 0.16, 0.98})
    if ui.Begin('Soul Levels', keep, flags) then
        drawGrid(ui, ui.GetContentRegionAvail())
    end
    ui.End()
    ui.PopStyleColor()
    if not keep[1] then
        close()
        fallback = nil
    end
end

return M

-- Offline regression test for Drachenward (Intertwined Fates) VanaCore-native client integration.
-- Run from the assembled Testing root via test_channel_payload_reconciliation.py
--
-- Covers:
--   1. Both HUD bars in soulhud_layout + soulhud_gauge (DRG/Wyrm live HP badge fill + resting HP bar,
--      rescue thresholds, Guard/Scent/Fang states, zero-rest_max NaN guard, old-server legacy fallback).
--   2. Action & WS overlays for job 14 branch 2 (5 abilities + 8 polearm WS, both Dragoon and Wyrm forms,
--      in-place replacement without duplicates, row_limit <= 16, isolation of Lancer & other jobs, restore).
--   3. Full soulspire_core.lua lifecycle: 0x1FC (OXHD) & 0x017 ([OXHUD]|[OXBST]), form transitions,
--      /soulactions reload & /soulspire reload preservation, old-server compatibility, soul swap,
--      unlocked=0, 0x061 job change, 0x00A/0x00B, zone_change, logout, unload.
--   4. Camera & commands matching naul.lua contract: roam/lock modes, /drachenward & /naul commands,
--      clamping, visible-step up/down, True Zoom save/restore & player /vana edits preserved,
--      regular camera controls untouched, reversibility, and missing-API safety.

local repo_root = '.'
local addon_dir = repo_root .. '/addons/vanacore/soulspire_core'

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format('%s: expected %s, got %s', msg or 'assert_eq', tostring(expected), tostring(actual)), 2)
    end
end

local function assert_near(actual, expected, eps, msg)
    if type(actual) ~= 'number' or actual ~= actual or math.abs(actual - expected) > (eps or 1e-4) then
        error(string.format('%s: expected ~%s, got %s', msg or 'assert_near', tostring(expected), tostring(actual)), 2)
    end
end

local function assert_true(cond, msg)
    if not cond then
        error(msg or 'assert_true failed', 2)
    end
end

local function assert_no_nan(val, msg)
    assert_true(type(val) == 'number' and val == val, (msg or 'value is NaN') .. ': ' .. tostring(val))
end

local function make_oxhd(job_id, soul_key, unlocked, kv_str)
    local hdr = string.char(0xFC, 0x01, 0x00, 0x00) .. 'OXHD'
        .. string.char(1, unlocked and 1 or 0, job_id, #soul_key, #kv_str % 256, math.floor(#kv_str / 256), 0, 0)
    local pkt = hdr .. soul_key .. kv_str
    return pkt, #pkt
end

local function make_0x017(msg)
    local pkt = string.rep('\0', 24) .. msg .. '\0'
    return pkt, #pkt
end

local function make_0x061(main_job)
    local bytes = {}
    for i = 1, 20 do bytes[i] = 0 end
    bytes[13] = main_job
    local pkt = string.char(unpack(bytes))
    return pkt, #pkt
end

-- =============================================================================
-- Mock pure VanaCore native environment (zero Ashita globals)
-- =============================================================================
local handlers = {}
local logs = {}
local packets_sent = {}
local current_clock = 100.0
local target_state = nil

local cfg_store = {}
local cfg_set_fail = false
local cfg_set_calls = {}
local cam_previews = {}
local cam_preview_log = {}
local forbidden_cam_calls = 0

local last_actions = nil
local last_visibility = nil
local replace_actions_calls = 0
local replace_vis_calls = 0

local draw_rects = {}
local drawn_texts = {}
local stack = { begin_depth = 0, child_depth = 0, style_var_depth = 0, style_col_depth = 0 }

local text_colors = {}
local function reset_draw_capture()
    text_colors = {}
    draw_rects = {}
    drawn_texts = {}
end

local mock_dl = setmetatable({
    AddRectFilled = function(_self, p0, p1, col, rad)
        assert_no_nan(p0[1], 'AddRectFilled p0.x')
        assert_no_nan(p0[2], 'AddRectFilled p0.y')
        assert_no_nan(p1[1], 'AddRectFilled p1.x')
        assert_no_nan(p1[2], 'AddRectFilled p1.y')
        draw_rects[#draw_rects + 1] = { kind = 'filled', x0 = p0[1], y0 = p0[2], x1 = p1[1], y1 = p1[2], col = col, rad = rad }
    end,
    AddRectFilledMultiColor = function(_self, p0, p1, c1, c2, c3, c4)
        assert_no_nan(p0[1], 'AddRectFilledMultiColor p0.x')
        assert_no_nan(p1[1], 'AddRectFilledMultiColor p1.x')
        draw_rects[#draw_rects + 1] = { kind = 'grad', x0 = p0[1], y0 = p0[2], x1 = p1[1], y1 = p1[2] }
    end,
    AddRect = function(_self, p0, p1, col, rad)
        assert_no_nan(p0[1], 'AddRect p0.x')
        assert_no_nan(p1[1], 'AddRect p1.x')
        draw_rects[#draw_rects + 1] = { kind = 'border', x0 = p0[1], y0 = p0[2], x1 = p1[1], y1 = p1[2], col = col, rad = rad }
    end,
    AddText = function(_self, a, b, c, d, e)
        local txt = (type(e) == 'string' and e) or (type(c) == 'string' and c) or ''
        if txt ~= '' then
            drawn_texts[#drawn_texts + 1] = txt
            text_colors[txt] = type(e) == 'string' and d or b
        end
    end,
}, {
    __index = function() return function() end end,
})

local mock_io = {
    DisplaySize = { x = 1920, y = 1080 },
    MousePos = { x = 960, y = 540 },
    MouseDelta = { x = 0, y = 0 },
    WantTextInput = false,
}

local mock_imgui = setmetatable({
    Begin = function() stack.begin_depth = stack.begin_depth + 1; return true end,
    End = function() stack.begin_depth = stack.begin_depth - 1; assert_true(stack.begin_depth >= 0, 'End underflow') end,
    BeginChild = function() stack.child_depth = stack.child_depth + 1; return true end,
    EndChild = function() stack.child_depth = stack.child_depth - 1; assert_true(stack.child_depth >= 0, 'EndChild underflow') end,
    PushStyleVar = function() stack.style_var_depth = stack.style_var_depth + 1 end,
    PopStyleVar = function(n) stack.style_var_depth = stack.style_var_depth - (tonumber(n) or 1); assert_true(stack.style_var_depth >= 0, 'PopStyleVar underflow') end,
    PushStyleColor = function() stack.style_col_depth = stack.style_col_depth + 1 end,
    PopStyleColor = function(n) stack.style_col_depth = stack.style_col_depth - (tonumber(n) or 1); assert_true(stack.style_col_depth >= 0, 'PopStyleColor underflow') end,
    GetIO = function() return mock_io end,
    GetWindowDrawList = function() return mock_dl end,
    GetForegroundDrawList = function() return mock_dl end,
    GetWindowPos = function() return 560, 40 end,
    GetCursorScreenPos = function() return 560, 40 end,
    GetContentRegionAvail = function() return 400, 200 end,
    CalcTextSize = function(s) return #(tostring(s or '')) * 6, 14 end,
    GetFontSize = function() return 14 end,
    BeginPopup = function() return false end,
    EndPopup = function() end,
    IsItemHovered = function() return false end,
    IsMouseClicked = function() return false end,
    IsMouseReleased = function() return false end,
}, {
    __index = function() return function() return nil end end,
})

_G.AshitaCore = nil
_G.ashita = nil
_G.addon = { name = 'soulspire_core', path = addon_dir }

local function cfg_key(section, key) return tostring(section) .. '.' .. tostring(key) end

_G.vana = {
    version = '0.9.9-soulspire-native.4',
    log = function(msg) logs[#logs + 1] = tostring(msg) end,
    paths = { install = repo_root, addons = repo_root .. '/addons', addon = addon_dir },
    time = { clock = function() return current_clock end },
    ui = {
        screen = function() return 1920, 1080 end,
        interface_hidden = function() return false end,
    },
    config = {
        get = function(section, key, default)
            local v = cfg_store[cfg_key(section, key)]
            if v == nil then return default end
            return v
        end,
        set = function(section, key, value)
            cfg_set_calls[#cfg_set_calls + 1] = { section = section, key = key, value = value }
            if cfg_set_fail then return false end
            cfg_store[cfg_key(section, key)] = value
            return true
        end,
    },
    camera = {
        preview = function(key, value)
            assert_no_nan(value, 'camera.preview ' .. tostring(key))
            cam_previews[key] = value
            cam_preview_log[#cam_preview_log + 1] = { key = key, value = value }
        end,
        free = function() forbidden_cam_calls = forbidden_cam_calls + 1 end,
        hold = function() forbidden_cam_calls = forbidden_cam_calls + 1 end,
        set_pose = function() forbidden_cam_calls = forbidden_cam_calls + 1 end,
    },
    game = {
        character = function() return 'Drachen', 2001 end,
        self = function() return 2001, 126, 14, 75, 1, 37, 1, 0, 1200, 0, 1000, 80, 0 end,
        player = function() return { main_job = 14, main_job_level = 75, sub_job = 1, sub_job_level = 37 } end,
        jobs = function() return { [14] = { level = 75 } } end,
        recasts = function() return {} end,
        world = function() return { chat_open = false, weather = 0 } end,
        target = function() return target_state end,
    },
    packets = {
        inject = function(incoming, id, data)
            packets_sent[#packets_sent + 1] = { incoming = incoming, id = id, data = data }
            return true
        end,
    },
    settings = {
        register = function(opts)
            return { data = opts.defaults or {}, save = function() return true end }
        end,
        folder = function() return './soulspire_drachenward_test_cfg' end,
    },
    fs = {
        exists = function(p)
            local f = type(p) == 'string' and io.open(p, 'rb') or nil
            if f then f:close(); return true end
            return false
        end,
        create_dir = function() return true end,
    },
    gamepad = { nav = function() end },
    imgui = mock_imgui,
    events = {
        on = function(ev, fn)
            handlers[ev] = handlers[ev] or {}
            handlers[ev][#handlers[ev] + 1] = fn
        end,
    },
    soulspire = {
        enabled = function() return true end,
        version = function() return 2 end,
        capabilities = function() return 0x391FFD end,
        identity = function()
            return { known = true, job = 14, branch = 2, effective_level = 75, soul_key = 'drg_tank', short_name = 'DRW', full_name = 'Drachenward' }
        end,
        hud = function() return { soul_key = '', kv = {}, updated_ms = 0, packet_count = 0 } end,
        all_mob_statuses = function() return {} end,
        set_row_limit = function() end,
        set_identity = function() end,
        reload = function() end,
        replace_actions = function(recs)
            replace_actions_calls = replace_actions_calls + 1
            last_actions = recs
            return #recs
        end,
        replace_visibility = function(recs)
            replace_vis_calls = replace_vis_calls + 1
            last_visibility = recs
            return #recs
        end,
        diagnostics = function()
            return { enabled = true, api_version = 2, hooks_installed = 21, hooks_total = 21, capabilities = 0x391FFD,
                     action_count = last_actions and #last_actions or 0,
                     visibility_count = last_visibility and #last_visibility or 0 }
        end,
    },
}

local function fire(ev, arg)
    local handled = false
    for _, fn in ipairs(handlers[ev] or {}) do
        if fn(arg) == true then handled = true end
    end
    return handled
end

local function has_text(needle)
    for _, t in ipairs(drawn_texts) do
        if t == needle then return true end
    end
    return false
end

local function find_rows(list, job, branch, kind, id)
    local out = {}
    for _, r in ipairs(list or {}) do
        if r.job == job and r.branch == branch and (kind == nil or r.kind == kind) and (id == nil or r.id == id) then
            out[#out + 1] = r
        end
    end
    return out
end

local function assert_stack_balanced(label)
    assert_eq(stack.begin_depth, 0, label .. ' begin_depth')
    assert_eq(stack.child_depth, 0, label .. ' child_depth')
    assert_eq(stack.style_var_depth, 0, label .. ' style_var_depth')
    assert_eq(stack.style_col_depth, 0, label .. ' style_col_depth')
end

-- Load real soulspire_core entrypoint
local core = assert(loadfile(addon_dir .. '/soulspire_core.lua'))()
assert_true(core.startup_report.ok, 'soulspire_core startup_report.ok failed: ' .. table.concat(core.startup_report.errors or {}, '; '))
fire('load')
assert_true(core.startup_report.ok, 'soulspire_core post-load startup_report.ok failed: ' .. table.concat(core.startup_report.errors or {}, '; '))

local Drachenward = require('core.drachenward')
local layout = require('soulhud_layout')
local gauge = require('soulhud_gauge')

-- Baseline counts from TSV (before any Drachenward overlay)
local base_action_count = #last_actions
local base_vis_count = #last_visibility
assert_true(base_action_count >= 150, 'expected >= 150 base actions')
assert_true(base_vis_count >= 180, 'expected >= 180 base visibility rules')
assert_eq(#find_rows(last_actions, 14, 2), 11, 'baseline skyborn actions should be 11 including the trait and weapon skills')
assert_eq(#find_rows(last_visibility, 14, 2), 11, 'baseline skyborn visibility should be 11 including the trait and weapon skills')
local orig_577_desc = find_rows(last_actions, 14, 2, 2, 577)[1].description
local orig_lancer_578 = find_rows(last_actions, 14, 1, 2, 578)[1]
local orig_lancer_579 = find_rows(last_actions, 14, 1, 2, 579)[1]
local orig_valk_785 = find_rows(last_actions, 3, 2, 2, 785)[1] or find_rows(last_actions, 3, 1, 2, 785)[1] or find_rows(last_actions, 3, 3, 2, 785)[1]
assert_true(orig_lancer_578 ~= nil and orig_lancer_579 ~= nil, 'lancer 578/579 baseline missing')

-- =============================================================================
-- 1. HUD layout + gauge rendering: Both HP bars, states, rescue thresholds,
--    zero-rest_max NaN guard, and old-server legacy compatibility
-- =============================================================================
do
    -- 1a. Dragoon active (wyrm=0), resting Wyrm >= 50% (Ready), active > 30%
    local kv_drg = {
        wyrm = '0', live_hp = '1200', live_max = '1500', rest_hp = '825', rest_max = '1650',
        guard_ready = '1', ward_hp = '150', scent = '0', fang = '0', cry_cd = '0', guard_cd = '12',
    }
    local d = layout.build('skyborn', kv_drg)
    assert_true(d.pips and d.pips.badge == true, 'DRG top bar must be badge')
    assert_eq(d.pips.label, 'DRG Guard', 'DRG Guard label')
    assert_eq(d.pips.right, '1200/1500', 'DRG live HP text')
    assert_eq(d.pips.glow, false, 'DRG glow off above 30% HP')
    assert_near(d.pips.fraction, 0.8, 1e-4, 'DRG top bar fraction')
    assert_eq(d.bar.key, 'wyrm', 'resting bar key while DRG')
    assert_eq(d.bar.label, 'Wyrm Ready', 'Wyrm Ready at 50% rest HP')
    assert_eq(d.bar.cur, 825, 'rest cur')
    assert_eq(d.bar.max, 1650, 'rest max')
    assert_eq(d.bar.fmt, 'frac', 'rest fmt frac')
    assert_eq(d.bar.warn, false, 'Wyrm Ready not warn')
    assert_eq(d.bar.notches, 2, '50% notch divider')

    -- Render via soulhud_gauge and verify both bars draw cleanly
    gauge.reset()
    reset_draw_capture()
    local cfg = { x = 560, y = 40, scale = 1.0, opacity = 0.94, layout = 'standard', mode = 'auto', locked = true }
    gauge.render(mock_imgui, { soulKey = 'skyborn', kv = kv_drg, cfg = cfg, now = 100.0, syncAt = 100.0 })
    assert_stack_balanced('gauge DRG')
    assert_true(has_text('DRG Guard'), 'gauge drew top bar DRG Guard label')
    assert_true(has_text('1200/1500'), 'gauge drew top bar live HP text')
    assert_eq(text_colors['1200/1500'], text_colors['DRG Guard'], 'HP uses the contrasting label color')
    assert_true(has_text('Wyrm Ready'), 'gauge drew bottom bar Wyrm Ready label')
    assert_true(has_text('825/1650'), 'gauge drew bottom bar rest HP text')
    -- Verify fractional fill rect drawn inside top pill (width = 228 * 0.8 = 182.4)
    local found_top_fill = false
    for _, r in ipairs(draw_rects) do
        if r.kind == 'filled' and math.abs((r.x1 - r.x0) - 228 * 0.8) < 0.5 then
            found_top_fill = true
            break
        end
    end
    assert_true(found_top_fill, 'gauge must draw fractional fill rect on top HP bar')

    -- 1b. Dragoon at <= 30% HP (rescue glow) and Wyrm < 50% HP (Rest + warn)
    local kv_drg_low = { wyrm = '0', live_hp = '450', live_max = '1500', rest_hp = '824', rest_max = '1650', guard_ready = '0' }
    local d_low = layout.build('skyborn', kv_drg_low)
    assert_eq(d_low.pips.label, 'DRG', 'DRG plain label')
    assert_eq(d_low.pips.glow, true, 'DRG glow at exact 30% HP (450/1500)')
    assert_near(d_low.pips.fraction, 0.3, 1e-4, 'DRG 30% fraction')
    assert_eq(d_low.bar.label, 'Wyrm Rest', 'Wyrm Rest below 50%')
    assert_eq(d_low.bar.warn, true, 'Wyrm Rest sets warn=true')

    -- 1c. Wyrm active (wyrm=1) states: plain, Guard, Scent, Fang
    local d_wyrm_plain = layout.build('skyborn', { wyrm = '1', live_hp = '1650', live_max = '1650', rest_hp = '1000', rest_max = '1500' })
    assert_eq(d_wyrm_plain.pips.label, 'Wyrm', 'Wyrm plain')
    assert_eq(d_wyrm_plain.bar.key, 'dragoon', 'resting bar key while Wyrm')
    assert_eq(d_wyrm_plain.bar.label, 'DRG Ready', 'DRG Ready while Wyrm')
    assert_eq(d_wyrm_plain.bar.warn, false, 'DRG Ready not warn')

    local d_wyrm_guard = layout.build('skyborn', { wyrm = '1', live_hp = '1000', live_max = '1650', rest_hp = '500', rest_max = '1500', guard_ready = '1' })
    assert_eq(d_wyrm_guard.pips.label, 'Wyrm Guard', 'Wyrm Guard')
    assert_eq(d_wyrm_guard.bar.label, 'DRG Rest', 'DRG Rest below 50%')
    assert_eq(d_wyrm_guard.bar.warn, true, 'DRG Rest warn')

    local d_wyrm_scent = layout.build('skyborn', { wyrm = '1', live_hp = '1000', live_max = '1650', rest_hp = '900', rest_max = '1500', scent = '1', fang = '0' })
    assert_eq(d_wyrm_scent.pips.label, 'Wyrm Scent', 'Wyrm Scent')

    for _, status in ipairs({'scent', 'fang'}) do
        local kv = { wyrm = 1, live_hp = 1000, live_max = 1650, guard_ready = 1, [status] = 1 }
        local label = layout.build('skyborn', kv).pips.label:lower()
        assert_true(label:find('guard') and label:find(status), 'guard visible with ' .. status)
    end

    local d_wyrm_fang = layout.build('skyborn', { wyrm = '1', live_hp = '495', live_max = '1650', rest_hp = '900', rest_max = '1500', scent = '1', fang = '1' })
    assert_eq(d_wyrm_fang.pips.label, 'Wyrm Fang', 'Wyrm Fang overrides Scent')
    assert_eq(d_wyrm_fang.pips.glow, true, 'Wyrm glow at 30% HP (495/1650)')

    -- 1d. Regression test: rest_max == 0 (e.g. post-death/uninitialized reserve) must NOT produce NaN
    --     and subsequent recovery with rest_max > 0 must render non-NaN!
    gauge.reset()
    reset_draw_capture()
    gauge.render(mock_imgui, {
        soulKey = 'skyborn',
        kv = { wyrm = '0', live_hp = '100', live_max = '1500', rest_hp = '0', rest_max = '0' },
        cfg = cfg, now = 101.0, syncAt = 101.0,
    })
    assert_stack_balanced('gauge zero rest_max')
    assert_true(has_text('0/0'), 'zero rest_max formats as 0/0')
    reset_draw_capture()
    gauge.render(mock_imgui, {
        soulKey = 'skyborn',
        kv = { wyrm = '0', live_hp = '1500', live_max = '1500', rest_hp = '1650', rest_max = '1650' },
        cfg = cfg, now = 102.0, syncAt = 102.0,
    })
    assert_stack_balanced('gauge recovered rest_max')
    assert_true(has_text('1650/1650'), 'recovered rest_max renders cleanly')

    -- 1e. Old-server skyborn HUD compatibility (no wyrm field)
    local d_old_guard = layout.build('skyborn', { guard_ms = '1200', ward_ms = '0', ward_hp = '0', guard_cd = '18', cry_cd = '10' })
    assert_eq(d_old_guard.pips.badge, nil, 'old skyborn uses pip row, not badge')
    assert_eq(d_old_guard.pips.label, 'Guard', 'old skyborn pip label')
    assert_eq(d_old_guard.pips.cur, 1, 'old skyborn guard active pip')
    assert_eq(d_old_guard.pips.right, 'CRY 10s', 'old skyborn cry countdown')
    assert_eq(d_old_guard.bar.key, 'intercept', 'old skyborn guard window bar')

    local d_old_ward = layout.build('skyborn', { guard_ms = '0', ward_ms = '3500', ward_hp = '240', guard_cd = '15', cry_cd = '0' })
    assert_eq(d_old_ward.pips.right, 'CRY READY', 'old skyborn cry ready')
    assert_eq(d_old_ward.bar.key, 'ward', 'old skyborn landing ward bar')
    assert_eq(d_old_ward.bar.label, 'Landing Ward (240 HP)', 'old skyborn ward label')

    local d_old_idle = layout.build('skyborn', { guard_ms = '0', ward_ms = '0', ward_hp = '0', guard_cd = '0', cry_cd = '0' })
    assert_eq(d_old_idle.bar.key, 'guard', 'old skyborn idle cooldown bar')
end

-- =============================================================================
-- 2. Expected 13 Drachenward actions & WS (job 14 branch 2) validated against server
-- =============================================================================
local EXPECTED_KIT = {
    -- Server drg_skyborn_specs.lua abilities: 61, 65, 66, 273, 67 (+512 client offset)
    { kind = 2, id = 573, lvl = 10, drg = 'High Jump',      wyrm = 'Skycall',         same_desc = true },
    { kind = 2, id = 577, lvl = 10, drg = 'Skyward Guard',  wyrm = 'Wing Mantle',     same_desc = false },
    { kind = 2, id = 578, lvl = 10, drg = 'Grounding Cry',  wyrm = 'Horrid Roar',     same_desc = true },
    { kind = 2, id = 785, lvl = 30, drg = 'Crest Oath',     wyrm = 'Blood Scent',     same_desc = false },
    { kind = 2, id = 579, lvl = 50, drg = 'Skybreaker',     wyrm = 'Rending Maw',     same_desc = true },
    -- Server soul_weapon_sets.lua skyborn POLEARM kit: 112..119
    { kind = 3, id = 112, lvl = 10, drg = 'Sky Challenge',  wyrm = 'Dominion Roar',   same_desc = true },
    { kind = 3, id = 113, lvl = 10, drg = 'Scale Mantle',   wyrm = 'Wing Veil',       same_desc = false },
    { kind = 3, id = 114, lvl = 20, drg = 'Wing Guard',     wyrm = 'Scale Bequest',   same_desc = true },
    { kind = 3, id = 115, lvl = 30, drg = 'Cloud Lance',    wyrm = 'Piercing Breath', same_desc = true },
    { kind = 3, id = 116, lvl = 40, drg = 'Red Thermals',   wyrm = 'Searing Breath',  same_desc = true },
    { kind = 3, id = 117, lvl = 50, drg = 'Drake Shelter',  wyrm = 'Life Call',       same_desc = true },
    { kind = 3, id = 118, lvl = 60, drg = 'Sky Defiance',   wyrm = 'Dread Gaze',      same_desc = true },
    { kind = 3, id = 119, lvl = 75, drg = 'Cloud Fortress', wyrm = 'Tyrant Fang',     same_desc = false },
}

local function assert_overlay_form(form)
    assert_eq(#last_actions, base_action_count + 3, 'overlay should add exactly 3 net action rows (replace 10, add 3)')
    assert_eq(#last_visibility, base_vis_count + 3, 'overlay should add exactly 3 net visibility rows')
    assert_eq(#find_rows(last_actions, 14, 2), 14, 'job 14 branch 2 must have exactly 14 actions')
    assert_eq(#find_rows(last_visibility, 14, 2), 14, 'job 14 branch 2 must have exactly 14 visibility rules')
    for _, spec in ipairs(EXPECTED_KIT) do
        local arows = find_rows(last_actions, 14, 2, spec.kind, spec.id)
        local vrows = find_rows(last_visibility, 14, 2, spec.kind, spec.id)
        assert_eq(#arows, 1, 'duplicate/missing action for ' .. spec.id)
        assert_eq(#vrows, 1, 'duplicate/missing visibility for ' .. spec.id)
        local want_name = form == 1 and spec.wyrm or spec.drg
        assert_eq(arows[1].name, want_name, 'name mismatch for id ' .. spec.id)
        assert_true(#arows[1].name <= 16, 'name exceeds 16-char row_limit: ' .. arows[1].name)
        assert_true(type(arows[1].description) == 'string' and #arows[1].description > 0, 'empty description for id ' .. spec.id)
        assert_eq(vrows[1].min_level, spec.lvl, 'min_level mismatch for id ' .. spec.id)
        assert_eq(vrows[1].rule, 1, 'visibility rule must be unlock (1) for id ' .. spec.id)
    end
    -- Lancer (14:1) and other jobs must remain untouched
    assert_eq(find_rows(last_actions, 14, 1, 2, 578)[1].name, orig_lancer_578.name, 'lancer 578 untouched')
    assert_eq(find_rows(last_actions, 14, 1, 2, 579)[1].name, orig_lancer_579.name, 'lancer 579 untouched')
    if orig_valk_785 then
        local cur_valk = find_rows(last_actions, orig_valk_785.job, orig_valk_785.branch, 2, 785)[1]
        assert_eq(cur_valk.name, orig_valk_785.name, 'valkyrie 785 untouched')
    end
end

local function assert_baseline_restored(ctx_msg)
    assert_eq(#last_actions, base_action_count, ctx_msg .. ': base action count restored')
    assert_eq(#last_visibility, base_vis_count, ctx_msg .. ': base visibility count restored')
    assert_eq(#find_rows(last_actions, 14, 2), 11, ctx_msg .. ': skyborn actions restored to 11')
    assert_eq(find_rows(last_actions, 14, 2, 2, 577)[1].description, orig_577_desc, ctx_msg .. ': original 577 desc restored')
end

-- Verify overlay ignores invalid forms directly
do
    local a_copy, v_copy = {}, {}
    Drachenward.overlay(a_copy, v_copy, nil)
    Drachenward.overlay(a_copy, v_copy, 2)
    Drachenward.overlay(a_copy, v_copy, -1)
    assert_eq(#a_copy, 0, 'invalid form must not apply overlay')
    assert_eq(#v_copy, 0, 'invalid form must not apply visibility')
end

-- =============================================================================
-- 3. Server forms via 0x1FC & 0x017, camera activation, commands & restoration
-- =============================================================================
-- Player initial /vana camera settings: True Zoom OFF (nil -> default 'game'), custom offsets
cfg_store = { ['camera.offset.x'] = '5', ['camera.offset.y'] = '20', ['camera.battle.distance'] = '1.2' }
cfg_set_calls = {}
cam_previews = {}
cam_preview_log = {}
target_state = { locked = false }

-- Capture baseline packets_sent after load (character_mod sends 0x11F CRYS sync on login/zone/job change)
local function assert_no_drachenward_packets(msg)
    for _, p in ipairs(packets_sent) do
        assert_true(p.incoming ~= true, (msg or 'packets') .. ': must never inject incoming packet (id=' .. tostring(p.id) .. ')')
        assert_true(p.id ~= 0x051 and p.id ~= 81, (msg or 'packets') .. ': must never inject 0x051 appearance packet')
    end
end
local pkts_before_drg = #packets_sent

-- 3a. Server sends 0x1FC Dragoon form (wyrm=0)
local pkt, sz = make_oxhd(14, 'drg_tank', true, 'wyrm=0;live_hp=1500;live_max=1500;rest_hp=1650;rest_max=1650;guard_ready=0;ward_hp=0;scent=0;fang=0;cry_cd=0;guard_cd=0')
fire('packet_in', { id = 0x1FC, data = pkt, size = sz })
assert_eq(Drachenward.form, 0, '0x1FC wyrm=0 sets form=0')
assert_overlay_form(0)
local drg_descs = {}
for _, spec in ipairs(EXPECTED_KIT) do
    drg_descs[spec.id] = find_rows(last_actions, 14, 2, spec.kind, spec.id)[1].description
end

-- Dragoon form must NOT touch camera or accept Wyrm camera commands
fire('present')
assert_eq(#cam_preview_log, 0, 'Dragoon form must not preview camera')
assert_eq(#cfg_set_calls, 0, 'Dragoon form must not alter camera.zoom')
assert_eq(fire('command', { command = '/drachenward up' }), false, 'commands ignored in Dragoon form')
assert_eq(fire('command', { command = '/naul up' }), false, '/naul ignored in Dragoon form')

-- Repeated identical 0x1FC must be idempotent (no redundant sync_to_native)
local syncs_before = replace_actions_calls
fire('packet_in', { id = 0x1FC, data = pkt, size = sz })
assert_eq(replace_actions_calls, syncs_before, 'identical 0x1FC form must not re-sync actions')

-- 3b. Server swaps to Wyrm form (wyrm=1) via 0x1FC
pkt, sz = make_oxhd(14, 'drg_tank', true, 'wyrm=1;live_hp=1650;live_max=1650;rest_hp=1500;rest_max=1500;guard_ready=0;ward_hp=0;scent=0;fang=0;cry_cd=0;guard_cd=0')
fire('packet_in', { id = 0x1FC, data = pkt, size = sz })
assert_eq(Drachenward.form, 1, '0x1FC wyrm=1 sets form=1')
assert_overlay_form(1)
-- Verify Wyrm-specific descriptions actually changed where expected, and stayed valid where shared
for _, spec in ipairs(EXPECTED_KIT) do
    local wdesc = find_rows(last_actions, 14, 2, spec.kind, spec.id)[1].description
    if spec.same_desc then
        assert_eq(wdesc, drg_descs[spec.id], 'shared description for id ' .. spec.id)
    else
        assert_true(wdesc ~= drg_descs[spec.id], 'wyrm-specific description expected for id ' .. spec.id)
    end
end
-- Never injects appearance or target packets!
assert_eq(#packets_sent, pkts_before_drg, 'Drachenward form transitions must inject zero packets')
assert_no_drachenward_packets('form transitions')

-- First present() in Wyrm form (roam): enables True Zoom ('distance'), applies roam lift + battle.distance
fire('present')
assert_eq(cfg_store['camera.zoom'], 'distance', 'Wyrm enables camera.zoom=distance when True Zoom was off')
assert_eq(#cfg_set_calls, 1, 'zoom set called once')
assert_near(cam_previews['offset.x'], 5, 1e-4, 'roam offset.x stays at view.x (5)')
assert_near(cam_previews['offset.y'], 45, 1e-4, 'roam offset.y clamps 20+45 to 45')
assert_near(cam_previews['battle.distance'], 1.2 * 2.15, 1e-4, 'battle.distance = view.distance * 2.15')
assert_eq(forbidden_cam_calls, 0, 'regular camera controls (free/hold/set_pose) must never be locked')

-- Commands in Wyrm form (roam): visible-step down from clamped 45 -> 40 on first press!
assert_true(fire('command', { command = '/drachenward down' }), '/drachenward down handled')
fire('present')
assert_near(cam_previews['offset.y'], 40, 1e-4, 'first /drachenward down drops immediately from clamped 45 to 40')
assert_true(fire('command', { command = '  /Drachenward   UP  ' }), 'mixed-case /drachenward up handled')
fire('present')
assert_near(cam_previews['offset.y'], 45, 1e-4, '/drachenward up returns to 45')

-- Switch to lock-on mode: lift.lock = 4 -> 20 + 4 = 24; left/right/center apply ONLY in lock-on
target_state = { locked = true }
fire('present')
assert_near(cam_previews['offset.x'], 5, 1e-4, 'lock center offset.x = view.x')
assert_near(cam_previews['offset.y'], 24, 1e-4, 'lock offset.y = 20 + 4')

assert_true(fire('command', { command = '/naul left' }), '/naul left handled in Wyrm form')
fire('present')
assert_near(cam_previews['offset.x'], -15, 1e-4, 'lock left offset.x = 5 - 20 = -15')

assert_true(fire('command', { command = '/drachenward right' }), '/drachenward right handled')
fire('present')
assert_near(cam_previews['offset.x'], 25, 1e-4, 'lock right offset.x = 5 + 20 = 25')

-- Unlocking returns offset.x to roam (view.x = 5) while preserving side='right' for next lock-on
target_state = { locked = false }
fire('present')
assert_near(cam_previews['offset.x'], 5, 1e-4, 'roam ignores lock-on side shift')
assert_near(cam_previews['offset.y'], 45, 1e-4, 'roam lift independent from lock lift')

-- Lock back on, test up/down in lock mode, far/near clamping & reversibility, center
target_state = { locked = true }
assert_true(fire('command', { command = '/drachenward up' }), 'lock up')
fire('present')
assert_near(cam_previews['offset.y'], 29, 1e-4, 'lock up 24 -> 29')
assert_true(fire('command', { command = '/drachenward down' }), 'lock down')
fire('present')
assert_near(cam_previews['offset.y'], 24, 1e-4, 'lock down reverses 29 -> 24')
assert_true(fire('command', { command = '/drachenward center' }), 'lock center')
fire('present')
assert_near(cam_previews['offset.x'], 5, 1e-4, 'lock center reverses side shift')

assert_true(fire('command', { command = '/drachenward far' }), '/drachenward far')
fire('present')
assert_near(cam_previews['battle.distance'], 1.2 * 2.30, 1e-4, 'far increases distance multiplier by 0.15')
assert_true(fire('command', { command = '/naul near' }), '/naul near')
fire('present')
assert_near(cam_previews['battle.distance'], 1.2 * 2.15, 1e-4, 'near reverses distance multiplier back to 2.15')

-- Extreme clamping on far/near (0.75..3.0) and then restore to 2.15
for _ = 1, 20 do assert_true(fire('command', { command = '/drachenward far' })) end
fire('present')
assert_near(cam_previews['battle.distance'], 1.2 * 3.0, 1e-4, 'far clamps multiplier at 3.0x')
for _ = 1, 30 do assert_true(fire('command', { command = '/drachenward near' })) end
fire('present')
assert_near(cam_previews['battle.distance'], 1.2 * 0.75, 1e-4, 'near clamps multiplier at 0.75x')

-- Unknown commands must pass through (return false), even in Wyrm form (e.g. /naul on, /naul off)
assert_eq(fire('command', { command = '/naul on' }), false, '/naul on passes through')
assert_eq(fire('command', { command = '/naul off' }), false, '/naul off passes through')
assert_eq(fire('command', { command = '/drachenward unknown' }), false, 'unknown /drachenward arg passes through')

-- [OXBST]| boost packet on 0x017 must NOT disrupt Wyrm form or camera
local bst_pkt, bst_sz = make_0x017('[OXBST]|1|3|5|20')
fire('packet_in', { id = 0x017, data = bst_pkt, size = bst_sz })
assert_eq(Drachenward.form, 1, '[OXBST] keeps Wyrm form intact')

-- /soulactions reload & /soulspire reload while in Wyrm form MUST preserve Wyrm overlay!
fire('command', { command = '/soulspire devmode on' })
fire('command', { command = '/soulactions reload' })
assert_overlay_form(1)
fire('command', { command = '/soulspire reload' })
assert_overlay_form(1)
fire('command', { command = '/soulspire devmode off' })

-- Player edits /vana camera offsets during Wyrm form: exit must restore to player's NEW /vana values
-- AND restore camera.zoom back to nil (since it was unset originally)!
cfg_store['camera.offset.x'] = '8'
cfg_store['camera.offset.y'] = '-6'
cfg_store['camera.battle.distance'] = '1.5'

-- Swap back to Dragoon via 0x017 [OXHUD]| text protocol
local txt_drg, txt_drg_sz = make_0x017('[OXHUD]|14|drg_tank|1|wyrm=0;live_hp=1500;live_max=1500;rest_hp=1650;rest_max=1650')
fire('packet_in', { id = 0x017, data = txt_drg, size = txt_drg_sz })
assert_eq(Drachenward.form, 0, '[OXHUD] wyrm=0 restores Dragoon form')
assert_overlay_form(0)
assert_near(cam_previews['offset.x'], 8, 1e-4, 'exit restores player edited /vana offset.x')
assert_near(cam_previews['offset.y'], -6, 1e-4, 'exit restores player edited /vana offset.y')
assert_near(cam_previews['battle.distance'], 1.5, 1e-4, 'exit restores player edited /vana battle.distance')
assert_eq(cfg_store['camera.zoom'], nil, 'exit restores unset camera.zoom back to nil')

-- =============================================================================
-- 4. True Zoom edge cases: already enabled ('1'/'on'/'distance'), player changed
--    zoom in /vana during Wyrm, config.set failure, out-of-range ini fallbacks
-- =============================================================================
-- 4a. Player already has True Zoom = '1' -> Wyrm must NEVER call config.set('camera','zoom',...)
cfg_store = { ['camera.zoom'] = '1', ['camera.offset.x'] = 'bad', ['camera.offset.y'] = '999', ['camera.battle.distance'] = '-5' }
cfg_set_calls = {}
target_state = { locked = false }
local txt_wyrm, txt_wyrm_sz = make_0x017('[OXHUD]|14|drg_tank|1|wyrm=1;live_hp=1650;live_max=1650;rest_hp=1500;rest_max=1500')
fire('packet_in', { id = 0x017, data = txt_wyrm, size = txt_wyrm_sz })
assert_eq(Drachenward.form, 1, '[OXHUD] wyrm=1 activates Wyrm')
fire('present')
assert_eq(#cfg_set_calls, 0, 'True Zoom already 1 -> never calls config.set')
-- Invalid/out-of-range ini settings fall back to 0, 0, 1
assert_near(cam_previews['offset.x'], 0, 1e-4, 'invalid offset.x falls back to 0')
assert_near(cam_previews['offset.y'], 25, 1e-4, 'out-of-range offset.y falls back to 0 (plus previous roam lift=25 -> 25)')
assert_near(cam_previews['battle.distance'], 0.75, 1e-4, 'out-of-range battle.distance falls back to 1 (* 0.75)')

-- 4b. Old server packet while in Wyrm -> restores camera & base actions!
local old_pkt, old_sz = make_oxhd(14, 'drg_tank', true, 'guard_ms=1500;ward_ms=0;ward_hp=0;guard_cd=20;cry_cd=0')
fire('packet_in', { id = 0x1FC, data = old_pkt, size = old_sz })
assert_eq(Drachenward.form, nil, 'old-server skyborn packet (no wyrm) clears Drachenward form')
assert_baseline_restored('old server')
assert_near(cam_previews['offset.x'], 0, 1e-4, 'old server restores offset.x')
assert_near(cam_previews['offset.y'], 0, 1e-4, 'old server restores offset.y')
assert_near(cam_previews['battle.distance'], 1.0, 1e-4, 'old server restores battle.distance')
assert_eq(#cfg_set_calls, 0, 'True Zoom already 1 -> never touched on restore')

-- 4c. Player changes zoom in /vana during Wyrm -> exit must NOT overwrite player's choice
cfg_store = { ['camera.zoom'] = 'game', ['camera.offset.x'] = '0', ['camera.offset.y'] = '0', ['camera.battle.distance'] = '1' }
cfg_set_calls = {}
fire('packet_in', { id = 0x017, data = txt_wyrm, size = txt_wyrm_sz })
fire('present')
assert_eq(cfg_store['camera.zoom'], 'distance', 'Wyrm switched game -> distance')
-- Player toggles True Zoom off in /vana ('0') while in Wyrm form
cfg_store['camera.zoom'] = '0'
-- Soul swap to lancer triggers restoration
local lancer_pkt, lancer_sz = make_oxhd(14, 'drg_dps', true, 'lane=2;followup=0;vault_cd=0')
fire('packet_in', { id = 0x1FC, data = lancer_pkt, size = lancer_sz })
assert_eq(Drachenward.form, nil, 'soul swap to lancer clears form')
assert_baseline_restored('soul swap')
assert_eq(cfg_store['camera.zoom'], '0', 'exit preserves player zoom change made in /vana')

-- 4d. config.set failure on enter handled gracefully; exit must not attempt zoom restore
cfg_store = { ['camera.zoom'] = 'game', ['camera.offset.x'] = '1', ['camera.offset.y'] = '2', ['camera.battle.distance'] = '1.0' }
cfg_set_calls = {}
cfg_set_fail = true
fire('packet_in', { id = 0x017, data = txt_wyrm, size = txt_wyrm_sz })
fire('present')
assert_eq(cfg_store['camera.zoom'], 'game', 'failed config.set leaves zoom unchanged')
assert_eq(#cfg_set_calls, 1, 'attempted zoom set once on enter')
cfg_set_fail = false
fire('packet_in', { id = 0x017, data = txt_drg, size = txt_drg_sz })
assert_eq(#cfg_set_calls, 1, 'must not call config.set on exit when enter zoom change failed')
assert_near(cam_previews['offset.x'], 1, 1e-4, 'offset.x still restored after zoom set failure')
assert_near(cam_previews['offset.y'], 2, 1e-4, 'offset.y still restored after zoom set failure')
assert_near(cam_previews['battle.distance'], 1.0, 1e-4, 'battle.distance still restored after zoom set failure')

-- =============================================================================
-- 5. All lifecycle restoration paths: unlocked=0, 0x061 job change, 0x00B/0x00A,
--    zone_change, logout, unload, and missing vana.game.target safety
-- =============================================================================
local function enter_wyrm()
    cfg_store = { ['camera.zoom'] = 'game', ['camera.offset.x'] = '2', ['camera.offset.y'] = '-3', ['camera.battle.distance'] = '1.0' }
    fire('packet_in', { id = 0x017, data = txt_wyrm, size = txt_wyrm_sz })
    fire('present')
    assert_eq(Drachenward.form, 1, 'entered Wyrm')
    assert_eq(cfg_store['camera.zoom'], 'distance', 'Wyrm camera active')
end

local function assert_restored(label)
    if label ~= 'unload' then
        fire('packet_in', { id = 0x017, data = bst_pkt, size = bst_sz })
        fire('present')
    end
    assert_eq(Drachenward.form, nil, label .. ': form cleared')
    assert_eq(cfg_store['camera.zoom'], 'game', label .. ': zoom restored')
    assert_near(cam_previews['offset.x'], 2, 1e-4, label .. ': offset.x restored')
    assert_near(cam_previews['offset.y'], -3, 1e-4, label .. ': offset.y restored')
    assert_near(cam_previews['battle.distance'], 1.0, 1e-4, label .. ': battle.distance restored')
    assert_baseline_restored(label)
end

-- A late load in Wyrm form must not wait for another server packet.
local original_hud = vana.soulspire.hud
vana.soulspire.hud = function() return { soul_key = 'skyborn', kv = { wyrm = '1' } } end
assert_eq(Drachenward.cached_form(), nil, 'retired keys cannot restore form')
vana.soulspire.hud = function()
    return { soul_key = 'drg_tank', kv = { wyrm = '1', live_hp = '220', live_max = '600' }, updated_ms = 100 }
end
cfg_store = { ['camera.zoom'] = 'game', ['camera.offset.x'] = '2', ['camera.offset.y'] = '-3' }
fire('load')
fire('present')
assert_eq(Drachenward.form, 1, 'late load reads native snapshot')
assert_overlay_form(1)
assert_eq(cfg_store['camera.zoom'], 'distance', 'late load activates camera')
fire('zone_change')
assert_restored('native snapshot left after zone change')
local original_self = vana.game.self
vana.game.self = function() return 2001, 126, 1, 75 end
assert_eq(Drachenward.cached_form(), nil, 'off-job snapshot rejected')
vana.game.self = original_self
vana.soulspire.hud = original_hud

-- 5a. unlocked=0 (e.g. level sync < 10 or removed crystal)
enter_wyrm()
local unl_pkt, unl_sz = make_oxhd(14, 'drg_tank', false, '')
fire('packet_in', { id = 0x1FC, data = unl_pkt, size = unl_sz })
assert_restored('unlocked=0')

-- 5b. 0x061 job change off DRG (14 -> 1 WAR)
local j14_pkt, j14_sz = make_0x061(14)
fire('packet_in', { id = 0x061, data = j14_pkt, size = j14_sz }) -- prime last_known_job=14
enter_wyrm()
local j1_pkt, j1_sz = make_0x061(1)
fire('packet_in', { id = 0x061, data = j1_pkt, size = j1_sz })
assert_restored('0x061 job change')

-- 5c. 0x00B zone_out packet
enter_wyrm()
fire('packet_in', { id = 0x00B, data = string.rep('\0', 16), size = 16 })
assert_restored('0x00B zone_out')

-- 5d. 0x00A zone_in packet
enter_wyrm()
fire('packet_in', { id = 0x00A, data = string.rep('\0', 16), size = 16 })
assert_restored('0x00A zone_in')

-- 5e. zone_change event
enter_wyrm()
fire('zone_change')
assert_restored('zone_change')

-- 5f. logout event
enter_wyrm()
fire('logout')
assert_restored('logout')

-- 5g. Missing vana.game.target / vana.config safety during Wyrm present() & command()
enter_wyrm()
local saved_target_fn = vana.game.target
vana.game.target = nil
fire('present') -- must not crash; falls back to 'roam'
assert_true(fire('command', { command = '/drachenward down' }), 'command safe without vana.game.target')
vana.game.target = saved_target_fn

-- 5h. unload event
fire('unload')
assert_restored('unload')

-- Verify zero forbidden camera lock calls and zero appearance/incoming injected packets throughout entire suite
assert_eq(forbidden_cam_calls, 0, 'never called free/hold/set_pose')
assert_no_drachenward_packets('full suite')
pcall(os.remove, './soulspire_drachenward_test_cfg\\soulhud_settings.lua')

print('PASS: tests/drachenward.lua (HUD bars, job 14:2 overlays, server forms, old-server compat, camera, commands, restoration)')

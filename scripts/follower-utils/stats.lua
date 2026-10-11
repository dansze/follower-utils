-- stats.lua — Follower Stats window (PLAYER context)
--
-- "Follower Stats" topic on a companion: opens an OpenMW-UIToolkit window with
-- four columns — level + attributes, then combat / magic / stealth skills.
-- Values that differ from the auto-calc expectation are highlighted (green =
-- above, orange = below) and shown as actual/expected. Without the toolkit
-- (or if data can't be gathered) open() returns false and the caller falls
-- back to the plain chat report.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local util = require('openmw.util')

local autocalc = require('scripts.follower-utils.autocalc')
local window = require('scripts.follower-utils.shared.window')
local VD = require('scripts.follower-utils.shared.vanilla-data')

local t = core.l10n('FollowerUtils', 'en')

-- Highlight palette (Morrowind-ish, readable on the themed background).
local C_ABOVE = util.color.rgb(0.55, 0.85, 0.45)
local C_BELOW = util.color.rgb(0.95, 0.6, 0.3)

-- Tolerant stat accessor lookup (keys may be ESM-case or lowercase depending on build).
local function statFn(tbl, id)
    local v = tbl[id] or tbl[id:lower()]
    if not v and id == id:lower() then
        v = tbl[id:sub(1, 1):upper() .. id:sub(2)]
    end
    return v
end

-- Actual BASE stats (what the character sheet maxes are derived from; auto-calc produces bases).
local function actualAttr(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and math.floor(fn(actor).base + 0.5) or nil
end

local function actualSkill(actor, id)
    local fn = statFn(types.NPC.stats.skills, id)
    return fn and math.floor(fn(actor).base + 0.5) or nil
end

local function actualDynamic(actor, key)
    local s = types.Actor.stats.dynamic[key](actor)
    return math.floor(s.base + 0.5)
end

--- Build the auto-calc input data from race/class records.
local function buildData(actor)
    local rec = types.NPC.record(actor)
    if not rec then return nil end
    local raceRec = types.NPC.races.record(rec.race)
    local classRec = types.NPC.classes.record(rec.class)
    if not raceRec or not classRec then return nil end

    local raceAttrs = {}
    for _, id in ipairs(VD.ATTR_IDS) do
        local v = statFn(raceRec.attributes, id)
        if v then raceAttrs[id] = { male = v.male, female = v.female } end
    end

    local raceSkills = {}
    for skillId, bonus in pairs(raceRec.skills or {}) do
        raceSkills[skillId:lower()] = bonus
    end

    local function lowerList(list)
        local out = {}
        for i, id in ipairs(list or {}) do
            if id ~= '' then out[i] = id:lower() end
        end
        return out
    end

    return {
        level = types.Actor.stats.level(actor).current,
        male = rec.isMale and true or false,
        -- engine derives NPC magicka as fNPCbaseMagickaMult x INT (creaturestats.cpp);
        -- nil if the GMST is missing -> autocalc falls back to vanilla 2.0
        magickaMult = core.getGMST('fNPCbaseMagickaMult'),
        race = { attributes = raceAttrs, skills = raceSkills },
        class = {
            attributes = lowerList(classRec.attributes),
            majorSkills = lowerList(classRec.majorSkills),
            minorSkills = lowerList(classRec.minorSkills),
            specialization = classRec.specialization,
        },
        skills = VD.SKILLS,
    }
end

local M = {}

-- Shared with player.lua ("tell me about yourself" report).
M.actualAttr = actualAttr
M.actualSkill = actualSkill

--- Gather everything the window (and the chat fallback) needs.
-- @return table { name, level, race, class, isAutocalc,
--                 attributes = { {id, actual, auto} },
--                 derived = { health={actual,auto}, magicka=..., fatigue=... },
--                 skills = { combat={...}, magic={...}, stealth={...} } } or nil
function M.gather(actor)
    local rec = types.NPC.record(actor)
    if not rec then return nil end
    local data = buildData(actor)
    if not data then return nil end
    local calc = autocalc.compute(data)

    local raceRec = types.NPC.races.record(rec.race)
    local classRec = types.NPC.classes.record(rec.class)

    local attributes = {}
    for _, id in ipairs(VD.ATTR_IDS) do
        local auto = calc.attributes[id]
        local actual = actualAttr(actor, id)
        if auto and actual then
            attributes[#attributes + 1] = { id = id, actual = actual, auto = auto }
        end
    end

    local derived = {}
    for _, key in ipairs({ 'health', 'magicka', 'fatigue' }) do
        derived[key] = { actual = actualDynamic(actor, key), auto = calc.derived[key] }
    end

    local skills = { combat = {}, magic = {}, stealth = {} }
    for _, s in ipairs(VD.SKILLS) do
        local sid = s.id:lower()
        local auto = calc.skills[sid]
        local actual = actualSkill(actor, s.id)
        if auto and actual then
            skills[s.spec][#skills[s.spec] + 1] = { id = sid, actual = actual, auto = auto }
        end
    end

    return {
        name = rec.name or rec.id,
        level = data.level,
        race = raceRec and raceRec.name or rec.race,
        class = classRec and classRec.name or rec.class,
        isAutocalc = rec.isAutocalc and true or false,
        attributes = attributes,
        derived = derived,
        skills = skills,
    }
end

-- ---------------------------------------------------------------------------
-- Window: four fixed columns of name/value rows.
-- ---------------------------------------------------------------------------

local WND_ID = 'FollowerUtilsStats'
-- Height must fit: header + column heads + 10 rows (combat column) + legend
-- + button row, plus the toolkit title bar/borders.
local W, H = 656, 390
local PAD = 10
local COL_W, GAP = 150, 12
local ROW_H = 22
local VAL_W = 44
local HEAD_Y, COLHEAD_Y, ROWS_Y = 8, 34, 58

local Handler = (window.WindowHandler and window.Class(window.WindowHandler)) or {}

--- One name/value row: two Text elements sharing a color.
local function row(x, y, name, valStr, color)
    local function textProps(px, w, str, align)
        local p = {
            position = window.v2(px, y),
            size = window.v2(w, ROW_H),
            autoSize = false,
            text = str,
            textSize = 13,
            textColor = color,
            textShadow = true,
        }
        if align then p.textAlignH = align end
        return p
    end
    -- Alignment enum differs between builds: End (older) vs Right (master).
    local alignRight = ui.ALIGNMENT.End or ui.ALIGNMENT.Right
    local nameEl = ui.create { type = ui.TYPE.Text, props = textProps(x, COL_W - VAL_W - 4, name) }
    local valEl = ui.create { type = ui.TYPE.Text, props = textProps(x + COL_W - VAL_W, VAL_W, valStr, alignRight) }
    return nameEl, valEl
end

--- Color + value string for a stat compared to its auto-calc expectation.
local function diffColor(actual, auto, default)
    if actual == auto then return default end
    return actual > auto and C_ABOVE or C_BELOW
end

local function diffValue(actual, auto)
    if actual == auto then return tostring(actual) end
    return actual .. '/' .. math.floor(auto + 0.5)
end

function Handler:onOpened(wnd, data)
    local TK = require('openmw.interfaces').UIToolkit
    local C = TK.Components
    local Colors = TK.getTheme().Colors
    local inner = wnd:getInnerSize()

    local content = {}
    local function add(el) content[#content + 1] = el end

    -- Header: name, level, race, class (same string as the chat report).
    local header = ui.create {
        type = ui.TYPE.Text,
        props = {
            position = window.v2(PAD, HEAD_Y),
            size = window.v2(inner.x - 2 * PAD, 22),
            autoSize = false,
            text = t('report_header', {
                name = data.name, level = data.level, race = data.race, class = data.class,
                autocalc = data.isAutocalc and 'yes' or 'no',
            }),
            textSize = 15,
            textColor = Colors.HEADER,
            textShadow = true,
        },
    }
    add(header)

    -- Column headers + rows.
    local columns = {
        { title = t('stats_col_attributes'), x = PAD },
        { title = t('stats_col_combat'), x = PAD + (COL_W + GAP) * 1 },
        { title = t('stats_col_magic'), x = PAD + (COL_W + GAP) * 2 },
        { title = t('stats_col_stealth'), x = PAD + (COL_W + GAP) * 3 },
    }
    for _, col in ipairs(columns) do
        add(ui.create {
            type = ui.TYPE.Text,
            props = {
                position = window.v2(col.x, COLHEAD_Y),
                size = window.v2(COL_W, 20),
                autoSize = false,
                text = col.title,
                textSize = 14,
                textColor = Colors.HEADER,
                textShadow = true,
            },
        })
    end

    local function addRow(colIdx, y, name, valStr, color)
        local n, v = row(columns[colIdx].x, y, name, valStr, color)
        add(n)
        add(v)
    end

    -- Column 1: level (plain) + attributes.
    local y = ROWS_Y
    addRow(1, y, t('stats_level'), tostring(data.level), Colors.DEFAULT)
    y = y + ROW_H
    for _, a in ipairs(data.attributes) do
        addRow(1, y, t('stat_name_' .. a.id), diffValue(a.actual, a.auto), diffColor(a.actual, a.auto, Colors.DEFAULT))
        y = y + ROW_H
    end

    -- Columns 2-4: skills by specialization.
    for i, spec in ipairs(VD.SPECS) do
        y = ROWS_Y
        for _, s in ipairs(data.skills[spec]) do
            addRow(i + 1, y, t('stat_name_' .. s.id), diffValue(s.actual, s.auto), diffColor(s.actual, s.auto, Colors.DEFAULT))
            y = y + ROW_H
        end
    end

    -- Legend + close button, anchored to the bottom of the body.
    add(ui.create {
        type = ui.TYPE.Text,
        props = {
            position = window.v2(PAD, inner.y - 58),
            size = window.v2(inner.x - 2 * PAD, 16),
            autoSize = false,
            text = t('stats_legend'),
            textSize = 12,
            textColor = Colors.DEFAULT,
            textShadow = true,
        },
    })

    local bClose = C.textButton {
        text = t('close'), width = 90,
        onClick = function() window.close(WND_ID) end,
    }
    bClose:updateProps { position = window.v2(inner.x - 98, inner.y - 36) }
    add(bClose.element)

    wnd:setContent(ui.content(content))
end

--- Open the stats window. @return true when opened; false to fall back to chat.
function M.open(actor)
    local data = M.gather(actor)
    if not data then return false end
    if not window.available() then return false end
    window.register(WND_ID, t('stats_window'), W, H, Handler)
    window.open(WND_ID, data)
    return true
end

function M.close()
    window.close(WND_ID)
end

return M

-- stats.lua — Companion stats window (PLAYER context)
--
-- "Tell me about yourself" topic on a companion: opens an OpenMW-UIToolkit window with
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
local grid = require('scripts.follower-utils.shared.statgrid')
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

-- Actual BASE health/magicka/fatigue (auto-calc produces bases).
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

--- Gather the stats for the window.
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

--- Current values + projected post-training values for the level-up window.
-- The projection applies the mod's ratio method (preserve the companion's
-- percentage difference from auto-calc): next = actual * auto(nextLevel) /
-- auto(currentLevel). For a pure autocalc NPC this equals auto(nextLevel).
-- @return table { name, level, race, class, isAutocalc,
--                 attributes = { {id, cur, next} },
--                 skills = { combat={...}, magic={...}, stealth={...} } } or nil
function M.gatherNext(actor)
    local rec = types.NPC.record(actor)
    if not rec then return nil end
    local data = buildData(actor)
    if not data then return nil end
    local curAuto = autocalc.compute(data)
    local nextData = {}
    for k, v in pairs(data) do nextData[k] = v end
    nextData.level = data.level + 1
    local nextAuto = autocalc.compute(nextData)

    local function project(actual, autoCur, autoNext)
        if not actual then return nil end
        if autoCur and autoCur > 0 and autoNext then
            return math.floor(actual * autoNext / autoCur + 0.5)
        end
        return autoNext or actual
    end

    local raceRec = types.NPC.races.record(rec.race)
    local classRec = types.NPC.classes.record(rec.class)

    local attributes = {}
    for _, id in ipairs(VD.ATTR_IDS) do
        local cur = actualAttr(actor, id)
        local next = project(cur, curAuto.attributes[id], nextAuto.attributes[id])
        if cur and next then
            attributes[#attributes + 1] = { id = id, cur = cur, next = next }
        end
    end

    local skills = { combat = {}, magic = {}, stealth = {} }
    for _, s in ipairs(VD.SKILLS) do
        local sid = s.id:lower()
        local cur = actualSkill(actor, s.id)
        local next = project(cur, curAuto.skills[sid], nextAuto.skills[sid])
        if cur and next then
            skills[s.spec][#skills[s.spec] + 1] = { id = sid, cur = cur, next = next }
        end
    end

    return {
        name = rec.name or rec.id,
        level = data.level,
        race = raceRec and raceRec.name or rec.race,
        class = classRec and classRec.name or rec.class,
        isAutocalc = rec.isAutocalc and true or false,
        attributes = attributes,
        skills = skills,
    }
end

-- ---------------------------------------------------------------------------
-- Window: four fixed columns of name/value rows.
-- ---------------------------------------------------------------------------

local WND_ID = 'FollowerUtilsStats'

local Handler = (window.WindowHandler and window.Class(window.WindowHandler)) or {}

--- Color for a stat compared to its auto-calc expectation.
local function diffColor(actual, auto, default)
    if actual == auto then return default end
    return actual > auto and C_ABOVE or C_BELOW
end

function Handler:onOpened(wnd, data)
    local TK = require('openmw.interfaces').UIToolkit
    local C = TK.Components
    local Colors = TK.getTheme().Colors
    local inner = wnd:getInnerSize()

    local content = {}
    local function add(el) content[#content + 1] = el end

    local columns, colW = grid.columns(inner)

    -- Header: name, level, race, class.
    add(grid.label(inner, grid.HEAD_Y, t('report_header', {
        name = data.name, level = data.level, race = data.race, class = data.class,
        autocalc = data.isAutocalc and 'yes' or 'no',
    }), 15, Colors.HEADER))

    -- Vitals row: three colored segments (health / magicka / fatigue).
    local third = math.floor(inner.x / 3)
    for i, key in ipairs({ 'health', 'magicka', 'fatigue' }) do
        local dv = data.derived[key]
        if dv then
            add(grid.label(inner, grid.INFO_Y, t('stat_name_' .. key) .. ': ' .. tostring(dv.actual),
                13, diffColor(dv.actual, dv.auto, Colors.DEFAULT),
                grid.PAD + (i - 1) * third, third))
        end
    end

    -- Column headers.
    local titles = { t('stats_col_attributes'), t('stats_col_combat'), t('stats_col_magic'), t('stats_col_stealth') }
    for i, col in ipairs(columns) do
        add(grid.label(inner, grid.COLHEAD_Y, titles[i], 14, Colors.HEADER, col.x, colW))
    end

    local function addRow(colIdx, y, name, valStr, color)
        local n, v = grid.row(columns[colIdx].x, y, name, valStr, color, colW)
        add(n)
        add(v)
    end

    -- Column 1: level (plain) + attributes.
    local y = grid.ROWS_Y
    addRow(1, y, t('stats_level'), tostring(data.level), Colors.DEFAULT)
    y = y + grid.ROW_H
    for _, a in ipairs(data.attributes) do
        addRow(1, y, t('stat_name_' .. a.id), tostring(a.actual), diffColor(a.actual, a.auto, Colors.DEFAULT))
        y = y + grid.ROW_H
    end

    -- Columns 2-4: skills by specialization.
    for i, spec in ipairs(VD.SPECS) do
        y = grid.ROWS_Y
        for _, s in ipairs(data.skills[spec]) do
            addRow(i + 1, y, t('stat_name_' .. s.id), tostring(s.actual), diffColor(s.actual, s.auto, Colors.DEFAULT))
            y = y + grid.ROW_H
        end
    end

    -- Legend + close button, anchored to the bottom of the body.
    add(grid.label(inner, inner.y - 58, t('stats_legend'), 12, Colors.DEFAULT))

    local bClose = C.textButton {
        text = t('close'), width = 90,
        onClick = function() window.close(WND_ID) end,
    }
    bClose:updateProps { position = window.v2(inner.x - 98, inner.y - 36) }
    add(bClose.element)

    wnd:setContent(ui.content(content))
end

--- Open the stats window (titled with the NPC's name).
-- @return true when opened; false when it can't (no data / no toolkit).
function M.open(actor)
    local data = M.gather(actor)
    if not data then return false end
    if not window.available() then return false end
    window.register(WND_ID, data.name, grid.W, grid.H, Handler)
    window.open(WND_ID, data)
    return true
end

function M.close()
    window.close(WND_ID)
end

return M

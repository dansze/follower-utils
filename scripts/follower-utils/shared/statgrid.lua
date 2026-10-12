-- shared/statgrid.lua — four-column name/value grid shared by the stats and
-- training windows (PLAYER context).
--
-- Geometry is fixed except for the column width, which is derived from the
-- window's real inner size so the last column (and its right-aligned values)
-- never runs past the themed border.

local ui = require('openmw.ui')
local window = require('scripts.follower-utils.shared.window')

local M = {}

M.W, M.H = 656, 416
M.PAD = 10
M.GAP = 12
M.ROW_H = 22
M.VAL_W = 44
M.HEAD_Y = 8     -- header row (name/level/race/class)
M.INFO_Y = 34    -- sub-header row (vitals in the stats window, cost in train)
M.COLHEAD_Y = 56 -- column titles
M.ROWS_Y = 80    -- first data row

--- Column x positions + width for a given inner size.
-- @return columns ({x} list), colW
function M.columns(inner)
    local colW = math.floor((inner.x - 2 * M.PAD - 3 * M.GAP) / 4)
    return {
        { x = M.PAD },
        { x = M.PAD + (colW + M.GAP) * 1 },
        { x = M.PAD + (colW + M.GAP) * 2 },
        { x = M.PAD + (colW + M.GAP) * 3 },
    }, colW
end

--- One name/value row: two Text elements sharing a color.
function M.row(x, y, name, valStr, color, colW)
    local function textProps(px, w, str, align)
        local p = {
            position = window.v2(px, y),
            size = window.v2(w, M.ROW_H),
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
    local nameEl = ui.create { type = ui.TYPE.Text, props = textProps(x, colW - M.VAL_W - 4, name) }
    local valEl = ui.create { type = ui.TYPE.Text, props = textProps(x + colW - M.VAL_W, M.VAL_W, valStr, alignRight) }
    return nameEl, valEl
end

--- Plain label (full width by default; pass x/w to place it elsewhere).
function M.label(inner, y, str, size, color, x, w)
    return ui.create {
        type = ui.TYPE.Text,
        props = {
            position = window.v2(x or M.PAD, y),
            size = window.v2(w or (inner.x - 2 * M.PAD), M.ROW_H),
            autoSize = false,
            text = str,
            textSize = size,
            textColor = color,
            textShadow = true,
        },
    }
end

return M

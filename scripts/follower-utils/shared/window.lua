-- window.lua — Shared OpenMW-UIToolkit window helper (PLAYER context).
--
-- Mod windows are registered as toolkit windows so they inherit the engine
-- theme (title bar, background, GMST font colors, controller support)
-- instead of hand-styled raw lua_ui elements. Requires OpenMW-UIToolkit
-- installed as a Data Files entry; when missing, available() is false and
-- callers degrade to a message (same dependency pattern as Alchemist's
-- Almanac).

local interfaces = require('openmw.interfaces')
local util = require('openmw.util')

-- The toolkit's own scripts may not be loaded when this module is first
-- required; guard the requires like alchemy-helper does.
local okClass, Class = pcall(require, 'scripts.UIToolkit.class')
local okWh, WindowHandler = pcall(require, 'scripts.UIToolkit.window_handler')

local M = { v2 = util.vector2 }

--- True when OpenMW-UIToolkit (WindowManager) is installed.
function M.available()
    local TK = interfaces.UIToolkit
    return okClass and okWh and TK ~= nil and TK.WindowManager ~= nil
end

--- Class / WindowHandler constructors (nil when the toolkit is missing).
M.Class = okClass and Class or nil
M.WindowHandler = okWh and WindowHandler or nil

--- Fixed-size, centered window. Re-registering re-titles the window, so
-- callers may register with a per-target title right before open().
--
-- Note: the toolkit persists each window's last size/position per id and
-- restores them OVER the registered values on next open. Changing a window's
-- size therefore requires bumping its id (e.g. '...V2'), or old saves keep
-- forcing the stale size.
function M.register(id, title, w, h, handler)
    local WM = interfaces.UIToolkit.WindowManager
    local size = M.v2(w, h)
    WM.register(id, {
        title = title,
        handler = handler,
        size = size,
        position = WM.getCenterPositionForSize(size),
        resizing = false, -- fixed-size dialog; also disables dragging
    })
end

function M.open(id, data)
    interfaces.UIToolkit.WindowManager.open(id, data)
end

function M.close(id)
    local WM = interfaces.UIToolkit.WindowManager
    if WM.isOpen(id) then
        WM.close(id)
    end
end

function M.isOpen(id)
    return interfaces.UIToolkit.WindowManager.isOpen(id)
end

return M

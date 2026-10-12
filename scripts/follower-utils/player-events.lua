-- follower-utils: player-events.lua (PLAYER context)
--
-- Detects out-of-play time passage, which OpenMW has no Lua event for:
--   'timePassed'  game time advanced while not playing: waiting, resting,
--                 or fast travel (arg: hours as float)
--
-- Usage:
--   local events = require('scripts.follower-utils.player-events')
--   events.on('timePassed', function(hours) ... end)
-- and merge `events.engineHandlers` into the PLAYER script's returned table.
--
-- Detection (verified against OpenMW source): waiting advances game time 1h
-- per 1/60s (TimeAdvancer -> World::advanceTime(1)) and exterior travel
-- fast-forwards whole hours at once, so a >30-game-minute jump between frames
-- means time passed out-of-play. The total is reported once when normal time
-- flow resumes. (Console/scripted time manipulation would also register.)

local core = require('openmw.core')

local M = { _listeners = {} }

--- Subscribe to the 'timePassed' event (arg: hours as float)
function M.on(event, fn)
    local list = M._listeners[event]
    if not list then
        list = {}
        M._listeners[event] = list
    end
    table.insert(list, fn)
end

local function emit(event, ...)
    local list = M._listeners[event]
    if list then
        for i = 1, #list do
            list[i](...)
        end
    end
end

local JUMP_SECONDS = 1800 -- >30 game-minutes between frames = out-of-play (normal play <1min/frame)

local lastGameTime = core.getGameTime()
local passedHours = 0
local accumulating = false

M.engineHandlers = {
    onFrame = function()
        local t = core.getGameTime()
        local dt = t - lastGameTime
        lastGameTime = t
        if dt > JUMP_SECONDS then
            passedHours = passedHours + dt / 3600
            accumulating = true
            -- DEBUG (remove once downtime triggering is verified):
            print('[FollowerUtils] timePassed jump: dt=' .. string.format('%.0f', dt) .. 's')
        elseif accumulating then
            -- DEBUG (remove once downtime triggering is verified):
            print('[FollowerUtils] timePassed emit: hours=' .. string.format('%.2f', passedHours))
            emit('timePassed', passedHours)
            passedHours, accumulating = 0, false
        end
    end,
}

return M

-- shared/followers.lua — single source of truth for "who is following the
-- player right now" (works in GLOBAL and PLAYER contexts alike).
--
-- Primary: Follower Detection Util (FDU), which registers its interface in
-- every context it runs in (its global.lua for GLOBAL, its player.lua for
-- PLAYER), so I.FollowerDetectionUtil resolves locally in both. This is the
-- same detection the dialogue topic gate uses (global.lua isDetectedFollower).
--
-- Fallback when FDU is absent: our own 'FollowerUtils' interface registered
-- by global.lua, which scans each NPC's `companion` MWScript local — the
-- same gate the dialogue fallback uses.

local I = require('openmw.interfaces')

local M = {}

--- Live actors currently following the player.
-- @return table of actor objects (may be empty)
function M.list()
    local fdu = I.FollowerDetectionUtil
    if fdu and fdu.getFollowerList then
        local out = {}
        for _, st in pairs(fdu.getFollowerList()) do
            if st.followsPlayer and st.actor then
                out[#out + 1] = st.actor
            end
        end
        return out
    end
    local fu = I.FollowerUtils
    if fu and fu.getFollowers then
        return fu.getFollowers() or {}
    end
    return {}
end

return M

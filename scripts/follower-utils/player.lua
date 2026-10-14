-- follower-utils: companion dialogue topics (PLAYER context)
--
-- Three topics on active companions: a stats window ("tell me about
-- yourself"), spell teaching and funded level-ups. The stats window
-- highlights values that differ from the auto-calc expectation (what the CS
-- "Autocalculate" checkbox would produce at the companion's current level).
--
-- The topics + gating live in a small ESP (see tools/make_esp.py): each mod
-- topic's INFO is conditioned on global FUFollowerTarget Ge 1, toggled by
-- global.lua from Follower Detection Util state when the player activates an
-- NPC -> feature fires (this script). No fallbacks: topics simply don't
-- appear for non-followers.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local I = require('openmw.interfaces')
local selfObj = require('openmw.self')
local playerEvents = require('scripts.follower-utils.player-events')
local teach = require('scripts.follower-utils.teach')
local levelup = require('scripts.follower-utils.levelup')
local stats = require('scripts.follower-utils.stats')
local downtime = require('scripts.follower-utils.downtime')
local window = require('scripts.follower-utils.shared.window')
local SETTINGS = require('scripts.follower-utils.shared.settings')

-- Settings UI: page + group in the engine's settings menu. Registration must
-- happen in PLAYER context (the openmw.interfaces.Settings binding is not
-- available in GLOBAL). Values land in the permanent global storage section
-- named after the group key and are read live via SETTINGS.get (downtime
-- here, shopping repair in global.lua).
I.Settings.registerPage {
    key = 'FollowerUtils',
    l10n = 'FollowerUtils',
    name = 'Follower Utils',
    description = 'Companion quality-of-life: teach, train, and downtime repair/brewing.',
}

I.Settings.registerGroup {
    key = SETTINGS.group,
    l10n = 'FollowerUtils',
    page = 'FollowerUtils',
    name = 'Follower Utils',
    description = 'Downtime and shopping repair settings',
    permanentStorage = true,
    settings = SETTINGS.entries,
}

local INSPECT_INFO_ID = 'FollowerUtilsInspect'
local TEACH_INFO_ID = 'FollowerUtilsTeach'
local TRAIN_INFO_ID = 'FollowerUtilsTrain'

-- DIAL record ids are the topic texts (see make_esp.py).
local TOPIC_IDS = {
    'Tell me about yourself',
    'Teach me a spell',
    'Fund my training',
}

-- Vanilla attribute/skill tables live in shared/vanilla-data.lua (VD).

local t = core.l10n('FollowerUtils', 'en')

-- Register every mod topic in the engine's known-topics set. Current master
-- only lists topics the player "knows" (talked about once or added via
-- addTopic), so without this the feature topics could never appear.
local function ensureTopic()
    for _, id in ipairs(TOPIC_IDS) do
        pcall(function() types.Player.addTopic(selfObj, id) end)
    end
end

-- Downtime behaviors run when out-of-play time passes (wait/rest/travel).
playerEvents.on('timePassed', function(hours)
    downtime.onTimePassed(hours)
end)

-- Merge the player-events handler (timePassed) into our engine table.
local engineHandlers = { onLoad = ensureTopic }
for k, v in pairs(playerEvents.engineHandlers) do
    engineHandlers[k] = v
end

return {
    engineHandlers = engineHandlers,
    eventHandlers = {
        DialogueResponse = function(e)
            -- Re-add lazily: cheap + idempotent, covers a missed onLoad.
            ensureTopic()
            -- DEBUG (remove once topic->window flow is verified):
            print('[FollowerUtils] DialogueResponse type=' .. tostring(e.type)
                .. ' info=' .. tostring(e.infoId) .. ' record=' .. tostring(e.recordId))
            if e.type ~= 'topic' then return end
            -- Build difference: which of infoId/recordId holds the DIAL id vs
            -- the INFO id varies between OpenMW versions, and RefIds serialize
            -- lowercase; match either field case-insensitively.
            local a = tostring(e.infoId):lower()
            local b = tostring(e.recordId):lower()
            local function has(id) return a == id:lower() or b == id:lower() end
            if has(INSPECT_INFO_ID) then
                -- Stats window; the old chat reports are gone (topic merged).
                if not stats.open(e.actor) then
                    ui.showMessage(t('no_toolkit'))
                end
            elseif has(TEACH_INFO_ID) then
                teach.open(e.actor)
                return
            elseif has(TRAIN_INFO_ID) then
                levelup.open(e.actor)
                return
            end
        end,
        -- Player-visible messages from global.lua (see notifyPlayer there):
        -- either preformatted text or an l10n key + args.
        FollowerUtilsMessage = function(e)
            if e.key then
                ui.showMessage(t(e.key, e.args), e.opts)
            else
                ui.showMessage(e.text, e.opts)
            end
        end,

        -- Base game closes modes with Esc; toolkit windows are not modes, so
        -- they would stay open (orphaned) when the mode stack empties. Close
        -- our windows when the stack is empty to match base-game Esc behavior
        -- (and to avoid orphaned windows when a conversation ends). Fires on
        -- every mode change; newMode == nil means all modes are gone.
        UiModeChanged = function(e)
            if e and e.newMode == nil and window.available() then
                stats.close()
                teach.close()
                levelup.close()
            end
        end,
    },
}

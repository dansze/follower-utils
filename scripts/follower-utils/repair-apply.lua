-- repair-apply.lua — Follower Utils (PLAYER or NPC-local context)
--
-- Applies a list of downtime-repair ops to SELF's equipped items: adds the
-- planned durability and consumes 1 from self's worst repair tool per op.
-- Required by both player.lua (player-owned items) and npc-local.lua
-- (follower-owned items), so it lives here once.

local types = require('openmw.types')

-- openmw.self is only available in PLAYER/NPC-local contexts. This module is
-- also required from the global script (damagedItems/itemValue), so defer the
-- require to the functions that actually touch self.
local function selfRef()
    return require('openmw.self')
end

local M = {}

-- The `itemData` binding (the only way to read/write item condition in Lua)
-- exists only in OpenMW >= 0.49, and it lives on the TYPE table — call it as
-- types.Item.itemData(item), not as a member of the item object. On older
-- builds it is nil and repair cannot work at all; detect once, warn, and
-- return nil so callers skip gracefully instead of crashing onFrame.
local warnedNoItemData = false

--- Item condition handle for `item`, or nil if unavailable (old OpenMW).
function M.getItemData(item)
    local fn = types.Item and types.Item.itemData
    if type(fn) ~= 'function' then
        if not warnedNoItemData then
            warnedNoItemData = true
            print('[FollowerUtils] itemData binding missing (OpenMW < 0.49): '
                .. 'repair disabled, update OpenMW to re-enable it')
        end
        return nil
    end
    local ok, data = pcall(fn, item)
    return ok and data or nil
end

local function maxDur(item)
    local rec
    if types.Armor.objectIsInstance(item) then
        rec = types.Armor.record(item.recordId)
    elseif types.Weapon.objectIsInstance(item) then
        rec = types.Weapon.record(item.recordId)
    elseif types.Clothing.objectIsInstance(item) then
        rec = types.Clothing.record(item.recordId)
    end
    return rec and rec.health or nil
end

local function findEquipped(recordId)
    local id = tostring(recordId):lower()
    local selfObj = selfRef()
    for _, item in pairs(types.Actor.getEquipment(selfObj)) do
        if tostring(item.recordId):lower() == id then
            return item
        end
    end
    return nil
end

--- Worst repair tool (lowest remaining durability, > 0), or nil.
local function worstTool()
    local selfObj = selfRef()
    local worst
    for _, item in ipairs(types.Actor.inventory(selfObj):getAll(types.Repair)) do
        local data = M.getItemData(item)
        local cond = data and data.condition
        if cond and cond > 0 and (not worst or cond < worst.cond) then
            worst = { item = item, cond = cond }
        end
    end
    return worst
end

--- Equipped items of `actor` below threshold: { id=, cond=, max= }.
-- Shared by downtime repair (PLAYER) and shopping repair (GLOBAL).
function M.damagedItems(actor, threshold)
    local out = {}
    for _, item in pairs(types.Actor.getEquipment(actor)) do
        local md = maxDur(item)
        if md and md > 0 then
            local data = M.getItemData(item)
            local cond = data and data.condition
            if cond and cond < md * threshold then
                out[#out + 1] = { id = item.recordId, cond = cond, max = md }
            end
        end
    end
    return out
end

--- Record value of an armor/weapon/clothing item (merchant repair pricing).
function M.itemValue(recordId)
    local id = tostring(recordId):lower()
    for _, T in ipairs({ types.Armor, types.Weapon, types.Clothing }) do
        local rec = T.record(id)
        if rec then return rec.value or 0 end
    end
    return 0
end

--- Merchant repair: set listed equipped items to full durability (no tool use).
function M.applyFull(items)
    for _, it in ipairs(items or {}) do
        local item = findEquipped(it.id)
        if item then
            local data = M.getItemData(item)
            if data then data.condition = it.max end
        end
    end
end

--- @param ops array of { id=recordId, add=number }
--- @return number of ops applied
function M.apply(ops)
    local applied = 0
    for _, op in ipairs(ops or {}) do
        local item = findEquipped(op.id)
        if not item then break end
        local data = M.getItemData(item)
        if not data then break end
        local md = maxDur(item)
        if not md or md <= 0 then break end

        local tool = worstTool()
        if not tool then break end

        local cond = data.condition or 0
        data.condition = math.min(cond + op.add, md)
        local toolData = tool.item and M.getItemData(tool.item)
        if toolData then
            toolData.condition = tool.cond - 1
        end
        applied = applied + 1
    end
    return applied
end

return M

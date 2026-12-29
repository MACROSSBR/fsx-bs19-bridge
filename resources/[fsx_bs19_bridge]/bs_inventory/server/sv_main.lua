-- SPDX-License-Identifier: Apache-2.0
-- Drop-in bs_inventory server adapter -> FSX.inventory + FSX.stash + FSX.data.

local RegisteredStashes = {}
local CatalogCache = nil
local ItemById = {}

local function actorOf(src)
    src = tonumber(src)
    if not src then return nil end
    return FSX.actor(src)
end

local function sanitizeId(id)
    local s = tostring(id or ''):lower():gsub('[^a-z0-9._-]', '_')
    if not s:match('^[a-z]') then s = 'i_' .. s end
    return s:sub(1, 48)
end

local function runOp(actor, fn)
    if not actor then return nil, { code = 'NOT_READY' } end
    local opId, err = FSX.operation.new(actor)
    if not opId then return nil, err end
    local receipt, rErr = fn(opId)
    if not receipt and rErr and rErr.code == 'OUTCOME_UNKNOWN' then
        receipt, rErr = FSX.operation.resolve(actor, opId)
    end
    return receipt, rErr
end

local function ensureCatalog()
    if CatalogCache then return CatalogCache end
    local ok, cat = pcall(function()
        return FSX.inventory.catalog()
    end)
    if (not ok or not cat or not cat.items) and FSX.players then
        local anyPlayer = FSX.players()
        if anyPlayer and anyPlayer[1] then
            ok, cat = pcall(function()
                return FSX.inventory.catalog(anyPlayer[1].actor)
            end)
        end
    end
    if ok and cat and cat.items then
        CatalogCache = cat
        for _, it in ipairs(cat.items) do
            ItemById[it.id] = it
        end
    end
    return CatalogCache
end

local function prettifyId(id)
    local s = tostring(id or 'item'):gsub('[_%-]+', ' '):gsub('^%l', string.upper)
    return s
end

local function resolveItemLabel(rawId)
    if rawId == nil or rawId == '' then return 'Item' end
    local sid = sanitizeId(rawId)
    ensureCatalog()
    local fsxIt = ItemById[sid]
    if fsxIt and type(fsxIt.label) == 'string' and fsxIt.label ~= '' then
        return fsxIt.label
    end
    local defs = Items and Items.Definitions
    if defs then
        local d = defs[rawId] or defs[sid]
        if d and type(d.label) == 'string' and d.label ~= '' then
            return d.label
        end
    end
    return prettifyId(rawId)
end

local function resolveItemDef(rawId)
    if rawId == nil then return nil end
    local sid = sanitizeId(rawId)
    ensureCatalog()
    if ItemById[sid] then return ItemById[sid] end
    local defs = Items and Items.Definitions
    if defs then return defs[rawId] or defs[sid] end
    return nil
end

local function listBag(actor)
    if not actor then return nil end
    return FSX.inventory.list(actor, { kind = 'bag' })
end

local function listStash(actor, stashId)
    if not actor then return nil end
    return FSX.inventory.list(actor, { kind = 'stash', id = sanitizeId(stashId) })
end

local function firstEmptySlot(page, slotLimit)
    local used = {}
    for _, st in ipairs((page and page.items) or {}) do
        used[st.slot] = true
    end
    for i = 1, (slotLimit or 40) do
        if not used[i] then return i end
    end
    return nil
end

-- Core item operations
local function GiveItem(src, itemId, count, meta)
    local rawId = itemId
    local actor = actorOf(src)
    count = math.max(1, math.floor(tonumber(count) or 1))
    itemId = sanitizeId(itemId)
    if not actor then return false, 'not_ready' end

    local cleanMeta = meta and BSInvMeta.Sanitize(meta) or nil
    if cleanMeta and not next(cleanMeta) then cleanMeta = nil end

    local receipt, err = runOp(actor, function(opId)
        return FSX.inventory.grant(actor, {
            itemId = itemId,
            quantity = count,
            metadata = cleanMeta,
            reason = 'bs19_give',
        }, opId)
    end)
    if receipt and receipt.status == 'committed' then
        -- Upstream bs_inventory contract: returns (true, itemLabel)
        return true, resolveItemLabel(rawId)
    end
    return false, (receipt and receipt.reason) or (err and err.code) or 'failed'
end

local function RemoveItem(src, itemId, count)
    local actor = actorOf(src)
    count = math.max(1, math.floor(tonumber(count) or 1))
    itemId = sanitizeId(itemId)
    if not actor then return false, 'not_ready' end

    local remaining = count
    for _ = 1, 16 do
        if remaining <= 0 then break end
        local page = listBag(actor)
        if not page or not page.items then break end
        local target = nil
        for _, st in ipairs(page.items) do
            if st.itemId == itemId and st.quantity > 0 then
                target = st
                break
            end
        end
        if not target then return false, 'insufficient' end
        local takeQty = math.min(remaining, target.quantity)
        local receipt = runOp(actor, function(opId)
            return FSX.inventory.take(actor, {
                slot = target.slot,
                itemId = itemId,
                quantity = takeQty,
                expectedVersion = page.version,
                instanceId = target.instanceId,
                reason = 'bs19_remove',
            }, opId)
        end)
        if not (receipt and receipt.status == 'committed') then
            return false, receipt and receipt.reason or 'failed'
        end
        remaining = remaining - takeQty
    end
    return remaining == 0
end

local function RemoveSlot(src, slot, count)
    local actor = actorOf(src)
    slot = tonumber(slot)
    if not actor or not slot then return false end
    local page = listBag(actor)
    if not page or not page.items then return false end
    for _, st in ipairs(page.items) do
        if st.slot == slot then
            local qty = math.min(tonumber(count) or st.quantity, st.quantity)
            local receipt = runOp(actor, function(opId)
                return FSX.inventory.take(actor, {
                    slot = st.slot,
                    itemId = st.itemId,
                    quantity = qty,
                    expectedVersion = page.version,
                    instanceId = st.instanceId,
                    reason = 'bs19_remove_slot',
                }, opId)
            end)
            return receipt and receipt.status == 'committed' or false
        end
    end
    return false
end

local function CountItem(src, itemId)
    local actor = actorOf(src)
    if not actor then return 0 end
    local n = FSX.inventory.count(actor, sanitizeId(itemId))
    return tonumber(n) or 0
end

local function ItemCounts(src)
    local actor = actorOf(src)
    if not actor then return {} end
    local page = listBag(actor)
    local out = {}
    for _, st in ipairs((page and page.items) or {}) do
        out[st.itemId] = (out[st.itemId] or 0) + (st.quantity or 0)
    end
    return out
end

local function SetItemMeta(src, slot, meta)
    local actor = actorOf(src)
    slot = tonumber(slot)
    if not actor or not slot or type(meta) ~= 'table' then return false end
    local page = listBag(actor)
    if not page or not page.items then return false end
    for _, st in ipairs(page.items) do
        if st.slot == slot and st.instanceId then
            local clean = BSInvMeta.Sanitize(meta)
            local receipt = runOp(actor, function(opId)
                return FSX.inventory.setMetadata(actor, {
                    slot = slot,
                    instanceId = st.instanceId,
                    metadata = clean,
                    expectedVersion = page.version,
                }, opId)
            end)
            return receipt and receipt.status == 'committed' or false
        end
    end
    return false
end

local function ItemMetaList(src, itemId)
    local actor = actorOf(src)
    if not actor then return {} end
    itemId = sanitizeId(itemId)
    local page = listBag(actor)
    local out = {}
    for _, st in ipairs((page and page.items) or {}) do
        if st.itemId == itemId then
            out[#out + 1] = { slot = st.slot, count = st.quantity, instanceId = st.instanceId, metadata = st.metadata or {} }
        end
    end
    return out
end

-- Containers / Stashes mapped onto FSX.stash + FSX.inventory.transfer
local function RegisterContainer(key, def)
    local sid = sanitizeId(key)
    def = def or {}
    local slotLimit = math.max(1, math.min(64, tonumber(def.slots or def.slotLimit) or 20))
    local massLimitG = math.max(1000, math.min(1000000, math.floor((tonumber(def.weight or def.maxWeight) or 50) * 1000)))
    RegisteredStashes[sid] = { label = tostring(def.label or sid):sub(1, 48), slotLimit = slotLimit, massLimitG = massLimitG, owner = def.owner or 'shared' }
    CreateThread(function()
        pcall(function()
            FSX.stash.define({
                id = sid,
                label = RegisteredStashes[sid].label,
                slotLimit = slotLimit,
                massLimitG = massLimitG,
                owner = RegisteredStashes[sid].owner,
            })
        end)
    end)
    return true
end

local function ContainerContents(srcOrKey, maybeKey)
    local actor = actorOf(srcOrKey)
    local sid = sanitizeId(maybeKey or srcOrKey)
    if not actor then return {} end
    local page = listStash(actor, sid)
    local out = {}
    for _, st in ipairs((page and page.items) or {}) do
        out[#out + 1] = { item = st.itemId, count = st.quantity, slot = st.slot, metadata = st.metadata or {} }
    end
    return out
end

local function ContainerHasItems(srcOrKey, maybeKey)
    return #ContainerContents(srcOrKey, maybeKey) > 0
end

local function ContainerCount(src, key, itemId)
    itemId = sanitizeId(itemId)
    local total = 0
    for _, st in ipairs(ContainerContents(src, key)) do
        if st.item == itemId then total = total + (st.count or 0) end
    end
    return total
end

local function MoveToContainer(src, key, itemId, count)
    local actor = actorOf(src)
    if not actor then return false end
    itemId = sanitizeId(itemId)
    count = math.max(1, math.floor(tonumber(count) or 1))
    local sid = sanitizeId(key)
    local bag = listBag(actor)
    local stash = listStash(actor, sid)
    if not bag or not stash then return false end
    local fromSlot = nil
    for _, st in ipairs(bag.items or {}) do
        if st.itemId == itemId and st.quantity >= count then fromSlot = st; break end
    end
    local toSlot = firstEmptySlot(stash, stash.slotLimit)
    if not fromSlot or not toSlot then return false end
    local receipt = runOp(actor, function(opId)
        return FSX.inventory.transfer(actor, {
            from = { kind = 'bag' }, fromSlot = fromSlot.slot,
            to = { kind = 'stash', id = sid }, toSlot = toSlot,
            itemId = itemId, quantity = count,
            fromVersion = bag.version, toVersion = stash.version,
            instanceId = fromSlot.instanceId,
        }, opId)
    end)
    return receipt and receipt.status == 'committed' or false
end

local function MoveFromContainer(src, key, itemId, count)
    local actor = actorOf(src)
    if not actor then return false end
    itemId = sanitizeId(itemId)
    count = math.max(1, math.floor(tonumber(count) or 1))
    local sid = sanitizeId(key)
    local bag = listBag(actor)
    local stash = listStash(actor, sid)
    if not bag or not stash then return false end
    local fromSlot = nil
    for _, st in ipairs(stash.items or {}) do
        if st.itemId == itemId and st.quantity >= count then fromSlot = st; break end
    end
    local toSlot = firstEmptySlot(bag, bag.slotLimit)
    if not fromSlot or not toSlot then return false end
    local receipt = runOp(actor, function(opId)
        return FSX.inventory.transfer(actor, {
            from = { kind = 'stash', id = sid }, fromSlot = fromSlot.slot,
            to = { kind = 'bag' }, toSlot = toSlot,
            itemId = itemId, quantity = count,
            fromVersion = stash.version, toVersion = bag.version,
            instanceId = fromSlot.instanceId,
        }, opId)
    end)
    return receipt and receipt.status == 'committed' or false
end

local function DropAtFeet(src, itemId, count)
    local actor = actorOf(src)
    if not actor then return false end
    itemId = sanitizeId(itemId)
    count = math.max(1, math.floor(tonumber(count) or 1))
    local bag = listBag(actor)
    if not bag then return false end
    local target = nil
    for _, st in ipairs(bag.items or {}) do
        if st.itemId == itemId and st.quantity >= count then target = st; break end
    end
    if not target then return false end
    local ped = GetPlayerPed(src)
    local c = GetEntityCoords(ped)
    local receipt = runOp(actor, function(opId)
        return FSX.inventory.drop(actor, {
            fromSlot = target.slot, itemId = itemId, quantity = count,
            expectedVersion = bag.version,
            position = { x = c.x, y = c.y, z = c.z },
            bucket = GetPlayerRoutingBucket(src) or 0,
            instanceId = target.instanceId,
        }, opId)
    end)
    return receipt and receipt.status == 'committed' or false
end

local function WipeInventory(src)
    local actor = actorOf(src)
    if not actor then return false end
    local page = listBag(actor)
    if not page then return false end
    for _, st in ipairs(page.items or {}) do
        RemoveSlot(src, st.slot, st.quantity)
    end
    return true
end

-- Loadout / Equipment persisted in FSX.data namespace `bs_loadout`
local function LoadoutGet(src)
    local actor = actorOf(src)
    if not actor then return {} end
    return FSX.data.get(actor, 'bs_loadout', 'slots') or {}
end
local function LoadoutSet(src, data)
    local actor = actorOf(src)
    if not actor then return false end
    local receipt = runOp(actor, function(opId)
        return FSX.data.set(actor, 'bs_loadout', 'slots', data or {}, opId)
    end)
    return receipt and receipt.status == 'committed' or false
end

-- Export surface (parity with upstream bs_inventory)
exports('GiveItem', GiveItem)
exports('GiveAll', function(src, list)
    for _, entry in ipairs(list or {}) do GiveItem(src, entry.item or entry.name, entry.count or entry.amount or 1, entry.meta or entry.metadata) end
    return true
end)
exports('RemoveItem', RemoveItem)
exports('RemoveSlot', RemoveSlot)
exports('CountItem', CountItem)
exports('ItemCounts', ItemCounts)
exports('SetItemMeta', SetItemMeta)
exports('ItemMetaList', ItemMetaList)
exports('WipeInventory', WipeInventory)
exports('DropAtFeet', DropAtFeet)
exports('Refresh', function() return true end)

exports('GetItem', resolveItemDef)
exports('GetItems', function()
    ensureCatalog()
    local out = {}
    if Items and Items.Definitions then
        for k, v in pairs(Items.Definitions) do out[k] = v end
    end
    for k, v in pairs(ItemById) do out[k] = v end
    return out
end)
exports('ItemLabel', resolveItemLabel)
exports('ItemDescription', function() return '' end)
exports('ItemBlurb', function() return '' end)
local function resolveItemForWeapon(model)
    if not model then return nil end
    local isStr = type(model) == 'string'
    local upper = isStr and model:upper() or nil
    local defs = Items and Items.Definitions
    if defs then
        for name, def in pairs(defs) do
            local w = def.data and def.data.weapon
            if type(w) == 'string' then
                if isStr and w:upper() == upper then
                    return name
                elseif not isStr and GetHashKey(w) == model then
                    return name
                end
            end
        end
    end
    ensureCatalog()
    for id, it in pairs(ItemById) do
        local wh = it.weapon and it.weapon.hash
        if type(wh) == 'string' then
            if isStr and wh:upper() == upper then
                return id
            elseif not isStr and GetHashKey(wh) == model then
                return id
            end
        end
    end
    return nil
end

local function resolveAmmoItemFor(modelOrItem)
    if not modelOrItem then return nil end
    ensureCatalog()
    if type(modelOrItem) == 'string' then
        local direct = ItemById[sanitizeId(modelOrItem)]
        if direct and direct.weapon and direct.weapon.ammoItem then
            return direct.weapon.ammoItem
        end
    end
    local isStr = type(modelOrItem) == 'string'
    local upper = isStr and modelOrItem:upper() or nil
    local defs = Items and Items.Definitions
    if defs then
        for name, def in pairs(defs) do
            local list = def.data and def.data.ammoFor
            if type(list) == 'table' then
                for _, w in ipairs(list) do
                    if type(w) == 'string' then
                        if isStr and w:upper() == upper then
                            return name
                        elseif not isStr and GetHashKey(w) == modelOrItem then
                            return name
                        end
                    end
                end
            end
        end
    end
    return nil
end

exports('ItemForWeapon', resolveItemForWeapon)
exports('AmmoItemFor', resolveAmmoItemFor)

exports('RegisterContainer', RegisterContainer)
exports('GrantContainer', function() return true end)
exports('OpenContainerFor', function(src, key) TriggerClientEvent('bs_inventory:openStash', src, sanitizeId(key)); return true end)
exports('OpenContainerKey', function(src, key) TriggerClientEvent('bs_inventory:openStash', src, sanitizeId(key)); return true end)
exports('ContainerHasItems', ContainerHasItems)
exports('ContainerContents', ContainerContents)
exports('ContainerCount', ContainerCount)
exports('ContainerGive', function(src, key, item, count) return MoveToContainer(src, key, item, count) end)
exports('ContainerGiveAll', function() return true end)
exports('ContainerRemove', function(src, key, item, count) return MoveFromContainer(src, key, item, count) end)
local CorpseStashes = {}

local function DeathTransfer(src, cid, label)
    local actor = actorOf(src)
    if not actor then return 0 end
    local sid = sanitizeId(cid)
    local bag = listBag(actor)
    if not bag or not bag.items or #bag.items == 0 then return 0 end

    local slotLimit = math.max(1, math.min(64, tonumber(bag.slotLimit) or 40))
    local massLimitG = math.max(1000, math.min(1000000, tonumber(bag.massLimitG) or 60000))
    local okDef = pcall(function()
        FSX.stash.define({
            id = sid,
            label = tostring(label or 'Corpse'):sub(1, 48),
            slotLimit = slotLimit,
            massLimitG = massLimitG,
            owner = 'shared',
        })
    end)
    if not okDef then return 0 end
    CorpseStashes[sid] = true

    local moved = 0
    for _, st in ipairs(bag.items) do
        local curBag = listBag(actor)
        local curStash = listStash(actor, sid)
        local toSlot = firstEmptySlot(curStash, slotLimit)
        if not curBag or not curStash or not toSlot then break end
        local receipt = runOp(actor, function(opId)
            return FSX.inventory.transfer(actor, {
                from = { kind = 'bag' }, fromSlot = st.slot,
                to = { kind = 'stash', id = sid }, toSlot = toSlot,
                itemId = st.itemId, quantity = st.quantity,
                fromVersion = curBag.version, toVersion = curStash.version,
                instanceId = st.instanceId,
            }, opId)
        end)
        if receipt and receipt.status == 'committed' then
            moved = moved + 1
        end
    end
    return moved
end

local function ContainerTakeAll(cid)
    local sid = sanitizeId(cid)
    CorpseStashes[sid] = nil
    RegisteredStashes[sid] = nil
    pcall(function()
        FSX.stash.remove(sid)
    end)
    return true
end

local function CleanupCorpseStashes()
    local removed = 0
    for sid in pairs(CorpseStashes) do
        pcall(function() FSX.stash.remove(sid) end)
        CorpseStashes[sid] = nil
        RegisteredStashes[sid] = nil
        removed = removed + 1
    end
    return removed
end

exports('ContainerTakeAll', ContainerTakeAll)
exports('ContainerTakeOne', function(src, key, item) return MoveFromContainer(src, key, item, 1) end)
exports('ContainerTransfer', function() return false end)
exports('ContainerToPlayer', function(src, key, item, count) return MoveFromContainer(src, key, item, count) end)
exports('MoveToContainer', MoveToContainer)
exports('MoveFromContainer', MoveFromContainer)
exports('DeathTransfer', DeathTransfer)
exports('CleanupCorpseStashes', CleanupCorpseStashes)

exports('LoadoutGet', LoadoutGet)
exports('LoadoutSet', LoadoutSet)
exports('LoadoutClear', function(src) return LoadoutSet(src, {}) end)
exports('LoadoutTake', function(src, slot) local l = LoadoutGet(src); local v = l[slot]; l[slot] = nil; LoadoutSet(src, l); return v end)
exports('LoadoutPut', function(src, slot, val) local l = LoadoutGet(src); l[slot] = val; return LoadoutSet(src, l) end)
exports('WearItem', function() return true end)
exports('WearEquipment', function() return true end)

-- Auxiliary Wave 1-3 stubs (wired in later waves)
exports('RadioOwnership', function() return nil end)
exports('MeasuredInfo', function() return nil end)
exports('PourInto', function() return false end)
exports('PourOut', function() return false end)
exports('RegisterMissionSource', function() return true end)
exports('AdjustRadioCharge', function() return true end)
exports('InstallVehicleInverter', function() return false end)
exports('EquippedRadio', function() return nil end)
exports('LinkBusy', function() return false end)
exports('LinkBag', function() return {} end)
exports('LinkTransfer', function() return false end)
exports('LinkGive', function() return false end)
exports('LinkEvict', function() return false end)
exports('LinkOpen', function() return false end)
exports('LinkClose', function() return false end)
exports('LinkIsOpen', function() return false end)
exports('LinkTake', function() return false end)
exports('IsTrading', function() return false end)
exports('LinkTradeStart', function() return false end)
exports('WeaponTransfer', function() return false end)
exports('UpdateWeaponProfile', function() return false end)
exports('WeaponWorkshop', function() return false end)
exports('WeaponCosmetic', function() return false end)

-- Service contract (parity with upstream bs_inventory/server/sv_items.lua).
if BS and BS.Provide then
    BS.Provide('inventory', {
        'GiveItem', 'RemoveItem', 'CountItem', 'Refresh',
        'WipeInventory', 'ItemForWeapon', 'RegisterContainer', 'ContainerHasItems',
    })
end

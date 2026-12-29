-- SPDX-License-Identifier: Apache-2.0
-- Client shim for bs_inventory: delegates UI opening to fsx_inventory.

local isOpen = false

RegisterNetEvent('bs_inventory:openStash', function(stashId)
    if GetResourceState('fsx_inventory') == 'started' then
        pcall(function() exports.fsx_inventory:openStash(stashId) end)
    end
end)

exports('Open', function() isOpen = true; return true end)
exports('Close', function() isOpen = false; return true end)
exports('IsOpen', function() return isOpen end)
exports('CountLocal', function(itemId)
    local inv = FSX and FSX.client and FSX.client.get('inventory')
    if not inv or not inv.items then return 0 end
    local total = 0
    for _, st in ipairs(inv.items) do
        if st.itemId == itemId then total = total + (st.quantity or 0) end
    end
    return total
end)
exports('ItemLabel', function(id)
    if id == nil or id == '' then return 'Item' end
    local sid = tostring(id):lower():gsub('[^a-z0-9._-]', '_')
    local inv = FSX and FSX.client and FSX.client.get('inventory')
    if inv and inv.items then
        for _, st in ipairs(inv.items) do
            if (st.itemId == id or st.itemId == sid) and type(st.label) == 'string' and st.label ~= '' then
                return st.label
            end
        end
    end
    local defs = Items and Items.Definitions
    if defs then
        local d = defs[id] or defs[sid]
        if d and type(d.label) == 'string' and d.label ~= '' then return d.label end
    end
    return tostring(id):gsub('[_%-]+', ' '):gsub('^%l', string.upper)
end)
exports('ItemDescription', function() return '' end)
exports('GetPlayerSettings', function() return {} end)
exports('ApplyPlayerSettings', function() return true end)
exports('RunSettingsAction', function() return true end)
exports('BodyRenderActive', function() return false end)
exports('GetCameraSettings', function() return {} end)
exports('SetCameraSetting', function() return true end)
exports('GetBackpackAppearance', function() return nil end)
exports('SetBackpackVisible', function() return true end)
exports('EquipmentStats', function() return {} end)
exports('WornItems', function() return {} end)
exports('IsWearing', function() return false end)
exports('UseSlot', function() return false end)
exports('Slots', function() return {} end)
exports('HotbarAlwaysVisible', function() return false end)
exports('SetHotbarAlwaysVisible', function() return true end)
exports('OpenWardrobeCamera', function() return false end)
exports('CloseWardrobeCamera', function() return true end)
exports('PedCamActive', function() return false end)

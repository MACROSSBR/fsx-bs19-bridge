-- SPDX-License-Identifier: Apache-2.0
-- Client bridge for bs_core: mirrors FSX.client state and redirects
-- bs:ui:notify to fsx_lib toast notifications (FSX-First visuals).

local localData = nil
local localNeeds = { hunger = 100.0, thirst = 100.0, infection = 0.0 }

RegisterNetEvent(BS.Events.PlayerLoaded, function(payload)
    localData = payload
    if payload and payload.needs then localNeeds = payload.needs end
    BS.Emit('player:loaded', payload)
end)

RegisterNetEvent(BS.Events.PlayerUnloaded, function(reason)
    localData = nil
    BS.Emit('player:unloaded', reason)
end)

RegisterNetEvent(BS.Events.PlayerDataSet, function(key, value)
    if localData then localData[key] = value end
end)

RegisterNetEvent(BS.Events.PlayerNeeds, function(needs)
    if type(needs) == 'table' then localNeeds = needs end
end)

-- Redirect BS19 notifications to fsx_lib toasts when started
RegisterNetEvent(BS.Events.UiNotify, function(payload)
    local msg = type(payload) == 'table' and (payload.message or payload.text or '') or tostring(payload or '')
    local nType = type(payload) == 'table' and (payload.type or 'info') or 'info'
    if msg == '' then return end
    if Config.Bridge and Config.Bridge.useFsxLibNotify and GetResourceState('fsx_lib') == 'started' then
        pcall(function()
            exports.fsx_lib:notify({ description = msg, type = nType })
        end)
    else
        BeginTextCommandThefeedPost('STRING')
        AddTextComponentSubstringPlayerName(msg)
        EndTextCommandThefeedPostTicker(false, true)
    end
end)

exports('IsLoaded', function() return localData ~= nil or (FSX and FSX.client and FSX.client.isLoaded()) or false end)
exports('GetData', function() return localData end)
exports('GetNeeds', function() return localNeeds end)
exports('GetSessionState', function() return localData and 'playing' or 'selecting' end)
exports('GetStat', function(id) return localData and localData.metadata and localData.metadata.stats and localData.metadata.stats[id] or nil end)
exports('GetStatDefs', function() return GlobalState.bsStatDefs or {} end)
exports('GetStatGauges', function() return {} end)
exports('AdjustStamina', function() return true end)
exports('SafeTeleport', function(x, y, z, h)
    local ped = PlayerPedId()
    SetEntityCoords(ped, x + 0.0, y + 0.0, z + 0.0, false, false, false, true)
    if h then SetEntityHeading(ped, h + 0.0) end
    return true
end)
exports('Unstick', function() return true end)
exports('RefreshTextures', function() return true end)
exports('CaptureOutfit', function() return {} end)
exports('ApplyOutfit', function() return true end)
exports('ApplyAppearanceTo', function() return true end)
exports('SettlePedOnGround', function() return true end)
exports('NpcGroundGap', function() return 0.0 end)
exports('Crumb', function() end)
exports('CrumbsOn', function() return false end)
exports('Crumbs', function() return {} end)

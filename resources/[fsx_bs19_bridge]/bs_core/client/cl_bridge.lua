-- SPDX-License-Identifier: Apache-2.0
-- Client bridge for bs_core: mirrors FSX.client state and redirects
-- bs:ui:notify to fsx_lib toast notifications (FSX-First visuals).

local localData = nil
local localNeeds = { hunger = 100.0, thirst = 100.0, infection = 0.0, stamina = 100.0 }
local localStats = {}

RegisterNetEvent(BS.Events.PlayerLoaded, function(payload)
    localData = payload
    if payload and payload.needs then
        localNeeds = payload.needs
        if localNeeds.stamina == nil then localNeeds.stamina = 100.0 end
    end
    localStats = {}
    local savedStats = type(payload) == 'table' and type(payload.metadata) == 'table' and payload.metadata.stats
    if type(savedStats) == 'table' then
        for id, v in pairs(savedStats) do
            if type(v) == 'number' then localStats[id] = v end
        end
    end
    BS.Emit('player:loaded', payload)
    TriggerEvent('bs:stats:gauges')
end)

RegisterNetEvent(BS.Events.PlayerUnloaded, function(reason)
    localData = nil
    localStats = {}
    BS.Emit('player:unloaded', reason)
end)

RegisterNetEvent(BS.Events.PlayerDataSet, function(key, value)
    if localData then localData[key] = value end
end)

RegisterNetEvent(BS.Events.PlayerNeeds, function(needs)
    if type(needs) == 'table' then
        for k, v in pairs(needs) do localNeeds[k] = v end
    end
end)

RegisterNetEvent(BS.Events.PlayerXP, function(xp, xpToNext, level, gained)
    if localData then
        localData.xp = xp
        localData.xpToNext = xpToNext
        localData.level = level
    end
    BS.Emit('player:xp', xp, xpToNext, level, gained)
end)

RegisterNetEvent(BS.Events.PlayerLevelUp, function(level, skillPoints)
    if localData then
        localData.level = level
        localData.skillPoints = skillPoints
    end
    BS.Emit('player:levelUp', level, skillPoints)
end)

RegisterNetEvent('bs:stats:set', function(id, value)
    if type(id) ~= 'string' or type(value) ~= 'number' then return end
    localStats[id] = value
    BS.Emit('stat:changed', id, value)
end)

RegisterNetEvent('bs:stats:low', function(id, value, low)
    BS.Emit(low and 'stat:low' or 'stat:recovered', id, value)
end)

-- Mirror GTA sprint stamina into localNeeds.stamina for bs_ui.
CreateThread(function()
    while true do
        if localData then
            local rem = GetPlayerSprintStaminaRemaining(PlayerId())
            if type(rem) == 'number' then
                localNeeds.stamina = math.max(0.0, math.min(100.0, 100.0 - rem))
            end
            Wait(250)
        else
            Wait(1000)
        end
    end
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
exports('GetStat', function(id)
    if localStats[id] ~= nil then return localStats[id] end
    return localData and localData.metadata and localData.metadata.stats and localData.metadata.stats[id] or nil
end)
exports('GetStatDefs', function() return GlobalState.bsStatDefs or {} end)
exports('GetStatGauges', function()
    local defs = GlobalState.bsStatDefs or {}
    local out = {}
    local veh = GetVehiclePedIsIn(PlayerPedId(), false)
    local vehBag = (veh and veh ~= 0 and DoesEntityExist(veh)) and Entity(veh).state.bsStats or nil
    for id, def in pairs(defs) do
        if type(def) == 'table' and def.gauge and (def.scope == 'player' or (veh and veh ~= 0)) then
            local raw = def.scope == 'player' and localStats[id] or (type(vehBag) == 'table' and vehBag[id] or nil)
            local value = (type(raw) == 'number' and raw == raw) and math.max(def.min, math.min(def.max, raw)) or def.default
            local span = math.max(0.0001, (def.max or 100) - (def.min or 0))
            out[#out + 1] = {
                key        = 'stat_' .. id,
                id         = id,
                scope      = def.scope,
                order      = def.order or 100,
                label      = def.gauge.label or id,
                color      = def.gauge.color,
                icon       = def.gauge.icon,
                inverted   = def.gauge.inverted,
                hideAtZero = def.gauge.hideAtZero,
                value      = value,
                min        = def.min or 0,
                max        = def.max or 100,
                percent    = (value - (def.min or 0)) / span * 100.0,
                critical   = def.lowAt and ((def.lowAt - (def.min or 0)) / span * 100.0) or nil,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
    return out
end)
exports('AdjustStamina', function(delta)
    delta = tonumber(delta) or 0
    if delta > 0 then
        pcall(function() RestorePlayerStamina(PlayerId(), math.min(1.0, delta / 100.0)) end)
    end
    localNeeds.stamina = math.max(0.0, math.min(100.0, (localNeeds.stamina or 100.0) + delta))
    return true
end)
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

-- Keep GTA V's native idle camera / AFK timer from firing while in character creation or appearance editor.
CreateThread(function()
    while true do
        local choosing = LocalPlayer and LocalPlayer.state and LocalPlayer.state['fsx:choosing'] == true
        local editing = false
        if not choosing and GetResourceState('fsx_appearance') == 'started' then
            local ok, open = pcall(function() return exports.fsx_appearance:isOpen() end)
            editing = ok and open == true
        end
        if choosing or editing then
            InvalidateIdleCam()
            InvalidateVehicleIdleCam()
            Wait(10000)
        else
            Wait(2500)
        end
    end
end)

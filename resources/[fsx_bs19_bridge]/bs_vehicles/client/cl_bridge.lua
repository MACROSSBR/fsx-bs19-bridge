-- SPDX-License-Identifier: Apache-2.0
-- Client shim for bs_vehicles.

exports('Nearby', function() return {} end)
exports('PlateOf', function(veh)
    if veh and veh ~= 0 and DoesEntityExist(veh) then
        return GetVehicleNumberPlateText(veh)
    end
    return nil
end)
exports('Current', function()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    return veh ~= 0 and veh or nil
end)
exports('TankLevel', function() return 100.0 end)
exports('GetCruiseSettings', function() return {} end)
exports('ApplyCruiseSettings', function() return true end)
exports('SetDashHudVisible', function() return true end)
exports('DashHudVisible', function() return false end)
exports('GetDashHudSettings', function() return {} end)
exports('ApplyDashHudSettings', function() return true end)
exports('GiveKey', function() return false end)
exports('Hotwire', function() return false end)
exports('Apply', function() return true end)
exports('Diagnose', function() return {} end)
exports('PartHealth', function() return 100.0 end)
exports('ScheduleFailure', function() return false end)
exports('OpenWheel', function() return false end)
exports('NearestStation', function() return nil end)
exports('CloseSearch', function() return true end)
exports('ApplyStripped', function() return true end)

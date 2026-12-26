-- SPDX-License-Identifier: Apache-2.0
-- Hybrid bs_vehicles adapter:
--   * Ownership, plate, VIN, keys & stored/impound/out -> FSX.vehicles
--   * DayZ extras (fuel, parts, missing, health, tyres, wrecks, world_spawn) -> bs_vehicle_dayz_state (SQLite)

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'bs_vehicles'
author 'FSX Community Bridge'
description 'BS19 bs_vehicles hybrid adapter powered by FSX.vehicles + SQLite DayZ state'
version '0.1.0-fsx'

fsx_sdk '>=1.0.0 <2.0.0'
fsx_requires { 'vehicles', 'inventory' }
fsx_grants {
    'vehicle.read', 'vehicle.register', 'vehicle.store', 'vehicle.store_any',
    'vehicle.update', 'vehicle.transfer', 'vehicle.keys', 'vehicle.plate',
    'vehicle.deregister', 'inventory.read', 'inventory.transfer',
    'operation.read', 'operation.resolve',
}

dependencies { 'bs_core', 'bs_inventory', 'oxmysql' }

client_scripts {
    '@fsx_core/client/sdk.lua',
    'client/cl_bridge.lua',
}

server_scripts {
    '@fsx_core/server/sdk.lua',
    'server/sv_main.lua',
}

-- SPDX-License-Identifier: Apache-2.0
-- Drop-in bs_inventory adapter backed by FSX.inventory + FSX.stash (FSX-First).

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'bs_inventory'
author 'FSX Community Bridge'
description 'BS19 bs_inventory drop-in adapter powered by FSX.inventory and FSX.stash'
version '0.2.0-fsx'

fsx_sdk '>=1.0.0 <2.0.0'
fsx_requires { 'inventory', 'shop', 'vehicles' }
fsx_grants {
    'profile.read', 'inventory.read', 'inventory.move', 'inventory.transfer',
    'inventory.drop', 'inventory.give', 'inventory.use', 'inventory.grant',
    'inventory.take', 'inventory.metadata', 'inventory.capacity', 'stash.manage',
    'vehicle.read', 'data.read', 'data.write',
    'operation.read', 'operation.resolve',
}
fsx_stashes { 'pier_locker', '@bs_inventory' }

-- Client-bearing resource: omit dependency 'fsx_core', enforce order in server.cfg.
dependencies { 'bs_core', 'oxmysql' }

shared_scripts {
    '@bs_core/shared/sh_util.lua',
    '@bs_core/shared/sh_bridge.lua',
    '@bs_core/shared/sh_services.lua',
    'config/config_items.lua',
    'config/config_items_custom_attachments.lua',
    'config/config_items_crafting.lua',
    'config/config_items_jobs.lua',
    'config/config_items_darkzone.lua',
    'config/config_clothing.lua',
    'config/config_inventory.lua',
}

client_scripts {
    '@fsx_core/client/sdk.lua',
    'client/cl_bridge.lua',
}

server_scripts {
    '@fsx_core/server/sdk.lua',
    'server/sv_meta_guard.lua',
    'server/sv_main.lua',
}

files {
    'config/*.lua',
}

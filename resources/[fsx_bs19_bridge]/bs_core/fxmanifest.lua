-- SPDX-License-Identifier: Apache-2.0
-- Drop-in bs_core bridge resource: backed by FSX Framework (fsx_core) as
-- the authoritative core and SQLite (fsx_oxmysql_sqlite) for BS19 progression.

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'bs_core'
author 'FSX Community Bridge'
description 'BS19 bs_core drop-in bridge powered by FSX Framework (100% SQLite)'
version '0.2.0-fsx'

fsx_sdk '>=1.0.0 <2.0.0'
fsx_requires { 'identity', 'groups', 'economy', 'status', 'vehicles' }
fsx_grants {
    'profile.read', 'profile.lookup', 'character.select', 'character.create',
    'character.delete', 'character.events', 'character.admin',
    'groups.read', 'groups.read_any', 'groups.manage_any',
    'money.read', 'money.pay', 'money.charge', 'money.transfer', 'money.move',
    'status.read', 'status.adjust',
    'data.read', 'data.write', 'data.read_shared', 'data.write_shared',
    'session.read', 'session.write',
    'moderation.read', 'moderation.ban', 'moderation.ban_any',
    'operation.read', 'operation.resolve',
}
fsx_budgets {
    pay_per_hour = '500000',
    pay_per_call = '50000',
}

-- Note: fsx_core is server-only so client-bearing resources omit
-- `dependency 'fsx_core'` and rely on server.cfg load order (`ensure fsx_core` first).
dependency 'oxmysql'

shared_scripts {
    'shared/sh_debug.lua',
    'shared/sh_util.lua',
    'shared/sh_events.lua',
    'shared/sh_bridge.lua',
    'config/config.lua',
    'config/config_classes.lua',
    'config/config_characters.lua',
    'config/config_needs.lua',
    'config/config_secure.lua',
    'shared/sh_bridge_config.lua',
    'shared/sh_framework.lua',
    'shared/sh_services.lua',
    'shared/sh_locale.lua',
}

client_scripts {
    '@fsx_core/client/sdk.lua',
    'client/cl_bridge.lua',
}

server_scripts {
    '@fsx_core/server/sdk.lua',
    'server/sv_database.lua',
    'server/sv_fsx_ops.lua',
    'server/sv_identity.lua',
    'server/sv_player.lua',
    'server/sv_economy.lua',
    'server/sv_needs.lua',
    'server/sv_secure.lua',
    'server/sv_rewards.lua',
    'server/sv_stats.lua',
    'server/sv_locale.lua',
    'server/sv_exports.lua',
}

files {
    'shared/sh_bridge.lua',
    'shared/sh_crumbs.lua',
    'shared/sh_locale.lua',
    'shared/sh_util.lua',
    'shared/sh_services.lua',
    'locales/*.lua',
}

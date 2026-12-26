// SPDX-License-Identifier: Apache-2.0
// Contract tests for BS19 -> FSX bridge artifacts (schema, catalog, manifests, exports).

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { requireOxmysql } from '../tools/resolve_oxmysql.mjs';

const { createOxmysqlSqlite } = requireOxmysql('server/index.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const SCHEMA_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bs19-sqlite-schema.sql');
const BOOL_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bool-columns.json');

test('bs_fsx_char_map cascade delete cleans bs_character_progression & child rows', () => {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);

    const cid = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_abc', 'acct_xyz', 'Joel', 'Miller']
    );
    db.insert_async('INSERT INTO `bs_character_progression` (`bs_char_id`, `class`, `level`, `xp`) VALUES (?, ?, ?, ?)', [cid, 'hunter', 3, 150]);
    db.insert_async('INSERT INTO `bs_character_skills` (`character_id`, `skill`, `level`, `xp`) VALUES (?, ?, ?, ?)', [cid, 'combat', 2, 50]);

    const viewRow = db.single_async('SELECT * FROM `bs_characters` WHERE `id` = ?', [cid]);
    assert.equal(viewRow.first_name, 'Joel');
    assert.equal(viewRow.level, 3);
    assert.equal(viewRow.class, 'hunter');

    db.update_async('DELETE FROM `bs_fsx_char_map` WHERE `bs_char_id` = ?', [cid]);
    assert.equal(db.scalar_async('SELECT COUNT(*) FROM `bs_character_progression` WHERE `bs_char_id` = ?', [cid]), 0);
    assert.equal(db.scalar_async('SELECT COUNT(*) FROM `bs_character_skills` WHERE `character_id` = ?', [cid]), 0);
    db.close();
});

test('bs_vehicle_dayz_state upsert preserves fsx_vehicle_id and coerces booleans', () => {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);

    db.update_async(
        'INSERT INTO `bs_vehicle_dayz_state` (`plate`, `fsx_vehicle_id`, `fuel`, `locked`, `world_spawn`) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE `fuel` = VALUES(`fuel`), `locked` = VALUES(`locked`)',
        ['BS12ABC', 'veh_001', 75.5, true, false]
    );
    db.update_async(
        'INSERT INTO `bs_vehicle_dayz_state` (`plate`, `fuel`, `locked`) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE `fuel` = VALUES(`fuel`), `locked` = VALUES(`locked`)',
        ['BS12ABC', 40.0, false]
    );
    const row = db.single_async('SELECT * FROM `bs_vehicle_dayz_state` WHERE `plate` = ?', ['BS12ABC']);
    assert.equal(row.fsx_vehicle_id, 'veh_001');
    assert.equal(row.fuel, 40.0);
    assert.strictEqual(row.locked, false);
    assert.strictEqual(row.world_spawn, false);
    db.close();
});

test('fsx.toml and resources.approved.toml stay within FSX 64 KiB cap', () => {
    const fsxSize = fs.statSync(path.join(ROOT, 'fsx-server', 'fsx.toml')).size;
    const polSize = fs.statSync(path.join(ROOT, 'fsx-server', 'resources.approved.toml')).size;
    assert.ok(fsxSize < 65536, `fsx.toml (${fsxSize}) exceeds 65536 bytes`);
    assert.ok(polSize < 65536, `resources.approved.toml (${polSize}) exceeds 65536 bytes`);
});

test('bridge manifests omit dependency fsx_core on client-bearing resources', () => {
    const base = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]');
    for (const res of ['bs_core', 'bs_inventory', 'bs_vehicles']) {
        const mf = fs.readFileSync(path.join(base, res, 'fxmanifest.lua'), 'utf8')
            .replace(/--[^\n]*/g, '');
        assert.ok(!/dependency\s+['"]fsx_core['"]/i.test(mf), `${res} must not declare dependency 'fsx_core'`);
        assert.ok(/fsx_grants/.test(mf), `${res} must declare fsx_grants`);
    }
});

test('bridge resources preserve core upstream server export names', () => {
    const base = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]');
    const coreLua = fs.readFileSync(path.join(base, 'bs_core', 'server', 'sv_exports.lua'), 'utf8');
    for (const name of ['GetPlayer', 'GetPlayers', 'GetPlayerByCharId', 'GetPlayerSummary', 'AddMoney', 'RemoveMoney', 'AddXP', 'SpendXP', 'SetLevel', 'RestoreNeeds', 'ChangeInfection', 'GetPlayerMeta', 'SetPlayerMeta', 'SavePlayer', 'SetClass', 'AwardAction', 'SecureContext', 'RegisterStat', 'GetStat', 'SetStat']) {
        assert.ok(coreLua.includes(`exports('${name}'`), `bs_core missing export ${name}`);
    }
    const invLua = fs.readFileSync(path.join(base, 'bs_inventory', 'server', 'sv_main.lua'), 'utf8');
    for (const name of ['GiveItem', 'RemoveItem', 'RemoveSlot', 'CountItem', 'ItemCounts', 'SetItemMeta', 'ItemMetaList', 'RegisterContainer', 'ContainerContents', 'MoveToContainer', 'MoveFromContainer', 'DropAtFeet', 'WipeInventory', 'LoadoutGet', 'LoadoutSet']) {
        assert.ok(invLua.includes(`exports('${name}'`), `bs_inventory missing export ${name}`);
    }
    const vehLua = fs.readFileSync(path.join(base, 'bs_vehicles', 'server', 'sv_main.lua'), 'utf8');
    for (const name of ['GeneratePlate', 'Get', 'HasKey', 'Fuel', 'AdminRepair']) {
        assert.ok(vehLua.includes(`exports('${name}'`), `bs_vehicles missing export ${name}`);
    }
});

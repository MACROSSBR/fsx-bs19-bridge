// SPDX-License-Identifier: Apache-2.0
// Onda 1 end-to-end tests:
//   1. Wave 1 SQLite CRUD, ON DUPLICATE KEY UPDATE, TIMESTAMPDIFF, JSON_EXTRACT,
//      bool coercion, and ON DELETE CASCADE across survival tables.
//   2. Full server-data/server.cfg deployment integrity check:
//      - every `ensure <res>` exists on disk
//      - every declared `dependency` / `dependencies` is ensured BEFORE its consumer
//      - every `@resource/path` include resolves to a real file

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { requireOxmysql } from '../tools/resolve_oxmysql.mjs';

const { createOxmysqlSqlite } = requireOxmysql('server/index.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const SCHEMA_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bs19-sqlite-schema.sql');
const BOOL_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bool-columns.json');
const SERVER_DATA = path.join(ROOT, 'server-data');
const RESOURCES_DIR = path.join(SERVER_DATA, 'resources');

function makeWave1Db() {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);
    const charId = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_w1_001', 'acct_w1_001', 'Ellie', 'Williams']
    );
    return { db, charId };
}

test('Wave 1: bs_skills & bs_character_perks (including 051_perk_inactive columns)', () => {
    const { db, charId } = makeWave1Db();
    db.update_async(
        'INSERT INTO `bs_character_skills` (`character_id`, `skill`, `level`, `xp`) VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE `level` = VALUES(`level`), `xp` = VALUES(`xp`)',
        [charId, 'survival', 3, 250]
    );
    db.update_async(
        'INSERT INTO `bs_character_perks` (`character_id`, `perk`, `rank`) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE `rank` = VALUES(`rank`), `inactive_reason` = NULL, `refunded_points` = 0, `inactive_at` = NULL',
        [charId, 'iron_gut', 2]
    );
    db.update_async(
        "UPDATE `bs_character_perks` SET `inactive_reason` = 'move_off', `refunded_points` = ?, `inactive_at` = NOW() WHERE `character_id` = ? AND `perk` = ?",
        [2, charId, 'iron_gut']
    );
    const perk = db.single_async(
        'SELECT `perk`, `rank`, `inactive_reason`, `refunded_points`, `inactive_at` FROM `bs_character_perks` WHERE `character_id` = ?',
        [charId]
    );
    assert.equal(perk.rank, 2);
    assert.equal(perk.inactive_reason, 'move_off');
    assert.equal(perk.refunded_points, 2);
    assert.ok(perk.inactive_at);
    db.close();
});

test('Wave 1: bs_character_weapons (including ammo + meta runtime columns)', () => {
    const { db, charId } = makeWave1Db();
    db.update_async(
        "INSERT INTO `bs_character_weapons` (`character_id`, `weapon`, `attachments`, `ammo`, `meta`) VALUES (?, ?, '{}', ?, ?) ON DUPLICATE KEY UPDATE `ammo` = VALUES(`ammo`), `meta` = VALUES(`meta`)",
        [charId, 'WEAPON_PISTOL', 12, JSON.stringify({ durability: 92 })]
    );
    const row = db.single_async(
        'SELECT `weapon`, `ammo`, `meta` FROM `bs_character_weapons` WHERE `character_id` = ?',
        [charId]
    );
    assert.equal(row.ammo, 12);
    assert.deepEqual(JSON.parse(row.meta), { durability: 92 });
    db.close();
});

test('Wave 1: bs_traders missions, TIMESTAMPDIFF, and JSON_EXTRACT overrides', () => {
    const { db, charId } = makeWave1Db();
    db.update_async(
        'INSERT INTO `bs_npc_mission_log` (`character_id`, `mission_id`, `completed_at`) VALUES (?, ?, ?)',
        [charId, 'clear_yard', '2026-01-01 00:00:00']
    );
    const elapsed = db.scalar_async(
        "SELECT TIMESTAMPDIFF(SECOND, `completed_at`, '2026-01-01 00:02:00') FROM `bs_npc_mission_log` WHERE `character_id` = ?",
        [charId]
    );
    assert.equal(elapsed, 120);

    db.update_async(
        'INSERT INTO `bs_npc_overrides` (`npc_id`, `data`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `data` = VALUES(`data`)',
        ['trader_sandy', JSON.stringify({ priceMult: 1.2, label: 'Sandy Trader' })]
    );
    const label = db.scalar_async(
        "SELECT JSON_EXTRACT(`data`, '$.label') FROM `bs_npc_overrides` WHERE `npc_id` = ?",
        ['trader_sandy']
    );
    assert.equal(label, 'Sandy Trader');
    db.close();
});

test('Wave 1: bs_stash, bs_crafting_known, bs_building, bs_character_medical, and cascade delete', () => {
    const { db, charId } = makeWave1Db();
    db.insert_async(
        'INSERT INTO `bs_stashes` (`owner_character_id`, `label`, `x`, `y`, `z`) VALUES (?, ?, ?, ?, ?)',
        [charId, 'Camp Hole', 100.5, 200.5, 30.0]
    );
    db.update_async(
        'INSERT INTO `bs_crafting_known` (`character_id`, `recipe`) VALUES (?, ?)',
        [charId, 'bandage']
    );
    db.update_async(
        'INSERT INTO `bs_build_bases` (`faction_id`) VALUES (?)',
        ['survivors']
    );
    db.update_async(
        'INSERT INTO `bs_character_medical` (`character_id`, `data`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `data` = VALUES(`data`)',
        [charId, JSON.stringify({ blood: 5000, bleeding: 0 })]
    );
    db.insert_async(
        'INSERT INTO `bs_zombie_kills` (`character_id`, `zombie_type`, `headshot`) VALUES (?, ?, ?)',
        [charId, 'walker', true]
    );
    const zRow = db.single_async('SELECT `headshot` FROM `bs_zombie_kills` WHERE `character_id` = ?', [charId]);
    assert.strictEqual(zRow.headshot, true);

    // Cascade delete via bs_fsx_char_map cleans child FK tables
    db.update_async('DELETE FROM `bs_fsx_char_map` WHERE `bs_char_id` = ?', [charId]);
    assert.equal(db.scalar_async('SELECT COUNT(*) FROM `bs_crafting_known` WHERE `character_id` = ?', [charId]), 0);
    assert.equal(db.scalar_async('SELECT COUNT(*) FROM `bs_character_medical` WHERE `character_id` = ?', [charId]), 0);
    db.close();
});

test('Deployment Integrity: server.cfg load order, dependencies, and @resource/path includes', () => {
    // 1. Index all resources under server-data/resources/
    const resMap = new Map();
    function scan(dir) {
        for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
            if (!e.isDirectory()) continue;
            const p = path.join(dir, e.name);
            if (e.name.startsWith('[')) {
                scan(p);
            } else {
                resMap.set(e.name, p);
            }
        }
    }
    scan(RESOURCES_DIR);

    // 2. Parse active `ensure <res>` lines from server.cfg
    const cfg = fs.readFileSync(path.join(SERVER_DATA, 'server.cfg'), 'utf8');
    const ensured = [];
    for (const line of cfg.split(/\r?\n/)) {
        const stripped = line.replace(/#.*$/, '').trim();
        const m = stripped.match(/^ensure\s+([a-zA-Z0-9_-]+)$/);
        if (m) ensured.push(m[1]);
    }
    assert.ok(ensured.length >= 30, `Expected >= 30 ensured resources, got ${ensured.length}`);

    const orderIdx = new Map();
    ensured.forEach((name, i) => orderIdx.set(name, i));

    // 3. Verify existence, dependency order, server_only safety, and @resource/path includes
    const missingRes = [];
    const badOrder = [];
    const badServerOnlyDeps = [];
    const missingIncludes = [];
    const manifests = new Map();
    for (const res of ensured) {
        const resDir = resMap.get(res);
        if (!resDir) {
            missingRes.push(res);
            continue;
        }
        const mfPath = path.join(resDir, 'fxmanifest.lua');
        assert.ok(fs.existsSync(mfPath), `${res} missing fxmanifest.lua`);
        manifests.set(res, fs.readFileSync(mfPath, 'utf8').replace(/--[^\n]*/g, ''));
    }

    for (const res of ensured) {
        const mfNoComments = manifests.get(res);
        if (!mfNoComments) continue;
        const hasClient = /\b(?:client_script|client_scripts|ui_page|shared_script|shared_scripts)\b/.test(mfNoComments);

        // Dependencies
        const depSet = new Set();
        for (const m of mfNoComments.matchAll(/\bdependency\s+['"]([^'"]+)['"]/g)) depSet.add(m[1]);
        for (const m of mfNoComments.matchAll(/\bdependencies\s*\{([\s\S]*?)\}/g)) {
            for (const q of m[1].matchAll(/['"]([^'"]+)['"]/g)) depSet.add(q[1]);
        }
        for (const dep of depSet) {
            if (dep.startsWith('/')) continue; // e.g. /onesync
            if (!orderIdx.has(dep) || orderIdx.get(dep) >= orderIdx.get(res)) {
                badOrder.push(`${res} requires ${dep} before it`);
            }
            const depMf = manifests.get(dep);
            if (hasClient && depMf && /\bserver_only\s+['"](?:yes|true)['"]/i.test(depMf)) {
                badServerOnlyDeps.push(`${res} (client-bearing) depends on server_only ${dep}`);
            }
        }

        // @resource/path includes
        for (const m of mfNoComments.matchAll(/['"]@([a-zA-Z0-9_-]+)\/([^'"]+)['"]/g)) {
            const targetRes = m[1];
            const relFile = m[2];
            const targetDir = resMap.get(targetRes);
            if (!targetDir) {
                missingIncludes.push(`${res}: @${targetRes}/${relFile} (resource missing)`);
                continue;
            }
            const fullPath = path.join(targetDir, relFile);
            if (!fs.existsSync(fullPath)) {
                missingIncludes.push(`${res}: @${targetRes}/${relFile} (file missing)`);
            }
        }
    }

    assert.deepEqual(missingRes, [], `Missing ensured resources: ${missingRes.join(', ')}`);
    assert.deepEqual(badOrder, [], `Dependency order violations: ${badOrder.join('; ')}`);
    assert.deepEqual(badServerOnlyDeps, [], `Client-bearing resources depend on server_only: ${badServerOnlyDeps.join('; ')}`);
    assert.deepEqual(missingIncludes, [], `Missing @includes: ${missingIncludes.join('; ')}`);
});

test('Character Creator Protection: deferred boot, needs compensation, idle cam reset, and bs_guard exemption', () => {
    const srcCore = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]', 'bs_core');
    const dstCore = path.join(RESOURCES_DIR, '[fsx_bs19_bridge]', 'bs_core');

    for (const base of [srcCore, dstCore]) {
        const svPlayer = fs.readFileSync(path.join(base, 'server', 'sv_player.lua'), 'utf8');
        assert.match(svPlayer, /fsx:choosing/, `${base}: sv_player.lua should defer on fsx:choosing`);
        assert.match(svPlayer, /fsx_characters:selected/, `${base}: sv_player.lua should handle fsx_characters:selected`);
        assert.match(svPlayer, /CompensateCreatorTime/, `${base}: sv_player.lua should call CompensateCreatorTime`);

        const svNeeds = fs.readFileSync(path.join(base, 'server', 'sv_needs.lua'), 'utf8');
        assert.match(svNeeds, /function Needs\.CompensateCreatorTime\b/, `${base}: sv_needs.lua should define Needs.CompensateCreatorTime`);

        const clBridge = fs.readFileSync(path.join(base, 'client', 'cl_bridge.lua'), 'utf8');
        assert.match(clBridge, /InvalidateIdleCam\(\)/, `${base}: cl_bridge.lua should call InvalidateIdleCam()`);
        assert.match(clBridge, /InvalidateVehicleIdleCam\(\)/, `${base}: cl_bridge.lua should call InvalidateVehicleIdleCam()`);
    }

    const guardCore = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave3]', 'bs_guard', 'server', 'sv_core.lua'), 'utf8');
    assert.match(guardCore, /fsx:choosing/, 'deployed bs_guard/server/sv_core.lua should check fsx:choosing');
    assert.match(guardCore, /fsx_characters:selected/, 'deployed bs_guard/server/sv_core.lua should handle fsx_characters:selected');

    const syncWave3 = fs.readFileSync(path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'tools', 'sync_wave3_resources.mjs'), 'utf8');
    assert.match(syncWave3, /bs_guard\/sv_core\.lua/, 'sync_wave3_resources.mjs should patch bs_guard/server/sv_core.lua');
});

test('Hybrid BS19 Architecture: native bs_inventory SQLite tables, FSX.money trade, native bs_ui, and horde fixes', () => {
    // 1. SQLite native BS19 inventory tables + grid columns + bool coercion
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);
    const invId = db.insert_async(
        "INSERT INTO `bs_inventories` (`owner_type`, `owner_id`, `label`) VALUES ('character', '1', 'Bag')"
    );
    const rowId = db.insert_async(
        "INSERT INTO `bs_inventory_items` (`inventory_id`, `item`, `amount`, `slot_x`, `slot_y`, `grid_x`, `grid_y`, `rotated`) VALUES (?, 'assault_rifle', 1, 41, 0, 1, 2, ?)",
        [invId, true]
    );
    const itemRow = db.single_async('SELECT `item`, `slot_x`, `grid_x`, `grid_y`, `rotated` FROM `bs_inventory_items` WHERE `id` = ?', [rowId]);
    assert.equal(itemRow.item, 'assault_rifle');
    assert.equal(itemRow.slot_x, 41);
    assert.equal(itemRow.grid_x, 1);
    assert.equal(itemRow.grid_y, 2);
    assert.strictEqual(itemRow.rotated, true);

    db.update_async(
        "INSERT INTO `bs_item_definitions` (`name`, `label`, `usable`) VALUES ('water_bottle', 'Water bottle', ?) ON DUPLICATE KEY UPDATE `usable` = VALUES(`usable`)",
        [true]
    );
    assert.strictEqual(db.scalar_async("SELECT `usable` FROM `bs_item_definitions` WHERE `name` = 'water_bottle'"), true);
    db.close();

    // 2. Deployed bs_ui has full native BS19 HUD enabled
    const uiCfg = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave1]', 'bs_ui', 'config', 'config_ui.lua'), 'utf8');
    assert.match(uiCfg, /hudEnabled\s*=\s*true,/, 'bs_ui hudEnabled must be true');
    assert.match(uiCfg, /hudProvider\s*=\s*'bs19',/, 'bs_ui hudProvider must be bs19');

    // 3. Native bs_inventory deployed cleanly (no duplicate bridge shim, zero bs_characters SQL in sv_trade.lua)
    assert.ok(fs.existsSync(path.join(RESOURCES_DIR, '[beyond_wave1]', 'bs_inventory', 'html', 'index.html')), 'native bs_inventory NUI missing');
    assert.ok(!fs.existsSync(path.join(RESOURCES_DIR, '[fsx_bs19_bridge]', 'bs_inventory')), 'stale bridge bs_inventory shim must be removed');
    assert.ok(!fs.existsSync(path.join(RESOURCES_DIR, '[fsx_bs19_bridge]', 'bs_fsx_items')), 'stale bs_fsx_items pack must be removed');
    const svTrade = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave1]', 'bs_inventory', 'server', 'sv_trade.lua'), 'utf8');
    assert.ok(!/bs_characters/i.test(svTrade), 'sv_trade.lua must not query or update bs_characters');
    assert.match(svTrade, /exports\.bs_core:GetMoney/, 'sv_trade.lua must read authoritative cash via exports.bs_core:GetMoney');

    // 4. Horde event targets and zhorde fallback patches active
    const evCfg = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave3]', 'bs_events', 'config', 'config_events.lua'), 'utf8');
    assert.ok(!/target = 'sandy_camp'/.test(evCfg), 'bs_events horde must not reference missing sandy_camp safezone');
    assert.ok(!/target = 'post_apocalyptic_airbase'/.test(evCfg), 'bs_events horde must not reference missing post_apocalyptic_airbase safezone');
    const evLua = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave3]', 'bs_events', 'server', 'sv_events.lua'), 'utf8');
    assert.match(evLua, /EV\.Kinds\.horde\s*=\s*\{[\s\S]*?atOk\s*=\s*true/, 'bs_events horde must set atOk = true');
    const dirLua = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave1]', 'bs_zombies', 'server', 'sv_director.lua'), 'utf8');
    assert.match(dirLua, /admin_horde/, 'bs_zombies zhorde must include admin_horde fallback');

    // 5. bs_core parity: GetMoney export, core:saveHudSettings callback, useFsxLibNotify = false
    const coreExports = fs.readFileSync(path.join(RESOURCES_DIR, '[fsx_bs19_bridge]', 'bs_core', 'server', 'sv_exports.lua'), 'utf8');
    assert.match(coreExports, /exports\('GetMoney'/, 'bs_core must export GetMoney');
    assert.match(coreExports, /core:saveHudSettings/, 'bs_core must register core:saveHudSettings callback');
    const bridgeCfg = fs.readFileSync(path.join(RESOURCES_DIR, '[fsx_bs19_bridge]', 'bs_core', 'shared', 'sh_bridge_config.lua'), 'utf8');
    assert.match(bridgeCfg, /useFsxLibNotify\s*=\s*false/, 'useFsxLibNotify must be false when native bs_ui runs');
});

test('Building Placement & Store: sparse Lua nil holes and SQLite DATETIME parseSqlTime', () => {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);

    // Simulate bs_building/server/sv_main.lua:671 INSERT with faction_id = nil
    const id = db.insert_async(
        'INSERT INTO `bs_build_pieces` (`piece`,`faction_id`,`owner_char`,`x`,`y`,`z`,`h`,`health`,`built`,`deposited`,`data`) VALUES (?,?,?,?,?,?,?,?,0,?,?)',
        { '1': 'wall', '3': 1, '4': -1450.5, '5': -1320.2, '6': 4.1, '7': 90.0, '8': 50, '9': '{}', '10': '{"tier":"wood"}' }
    );
    const row = db.single_async('SELECT * FROM `bs_build_pieces` WHERE `id` = ?', [id]);
    assert.equal(row.piece, 'wall');
    assert.strictEqual(row.faction_id, null);
    assert.equal(row.owner_char, 1);
    assert.equal(row.x, -1450.5);
    assert.equal(row.built, false);

    // Simulate Store.save UPDATE with code = nil and faction_id = nil
    db.update_async(
        'UPDATE `bs_build_pieces` SET `health`=?,`built`=?,`deposited`=?,`code`=?,`data`=?,`faction_id`=? WHERE `id`=?',
        { '1': 500, '2': 1, '3': '{}', '5': '{"tier":"stone"}', '7': id }
    );
    const upd = db.single_async('SELECT * FROM `bs_build_pieces` WHERE `id` = ?', [id]);
    assert.equal(upd.health, 500);
    assert.strictEqual(upd.built, true);
    assert.strictEqual(upd.code, null);
    assert.equal(upd.data, '{"tier":"stone"}');
    assert.strictEqual(upd.faction_id, null);
    db.close();

    // Deployed bs_building/server/sv_store.lua must include parseSqlTime for SQLite ISO DATETIME strings
    const svStore = fs.readFileSync(path.join(RESOURCES_DIR, '[beyond_wave1]', 'bs_building', 'server', 'sv_store.lua'), 'utf8');
    assert.match(svStore, /local function parseSqlTime\(/, 'bs_building/sv_store.lua must define parseSqlTime');
    assert.match(svStore, /placedAt = parseSqlTime\(row\.placed_at\)/, 'Store.fromRow must use parseSqlTime(row.placed_at)');
    assert.match(svStore, /Store\.bases\[row\.faction_id\] = parseSqlTime\(row\.last_visit\)/, 'bs_build_bases loader must use parseSqlTime(row.last_visit)');
});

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

    // 3. Verify existence, dependency order, and @resource/path includes
    const missingRes = [];
    const badOrder = [];
    const missingIncludes = [];

    for (const res of ensured) {
        const resDir = resMap.get(res);
        if (!resDir) {
            missingRes.push(res);
            continue;
        }
        const mfPath = path.join(resDir, 'fxmanifest.lua');
        assert.ok(fs.existsSync(mfPath), `${res} missing fxmanifest.lua`);
        const mfNoComments = fs.readFileSync(mfPath, 'utf8').replace(/--[^\n]*/g, '');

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
    assert.deepEqual(missingIncludes, [], `Missing @includes: ${missingIncludes.join('; ')}`);
});

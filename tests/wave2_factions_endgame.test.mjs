// SPDX-License-Identifier: Apache-2.0
// Onda 2 end-to-end tests: factions, faction bases, jobs, recycler, darkzone,
// operations, SQLite sqlite_master discovery, UPDATE IGNORE rename, and FIELD() ordering.

import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { requireOxmysql } from '../tools/resolve_oxmysql.mjs';

const { createOxmysqlSqlite } = requireOxmysql('server/index.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const SCHEMA_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bs19-sqlite-schema.sql');
const BOOL_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bool-columns.json');

function makeWave2Db() {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);
    const c1 = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_w2_owner', 'acct_w2_1', 'Arthur', 'Morgan']
    );
    const c2 = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_w2_member', 'acct_w2_2', 'Sadie', 'Adler']
    );
    return { db, c1, c2 };
}

test('Wave 2: bs_factions full lifecycle, JOIN bs_characters, FIELD() ordering, banks & ranks', () => {
    const { db, c1, c2 } = makeWave2Db();

    db.update_async(
        "INSERT INTO `bs_faction_registry` (`faction_id`, `label`, `short`, `owner_character_id`, `is_config`) VALUES (?, ?, ?, ?, ?)",
        ['rangers', 'Rangers', 'RNG', c1, true]
    );
    db.update_async('INSERT INTO `bs_faction_members` (`character_id`, `faction_id`, `rank`) VALUES (?, ?, ?)', [c1, 'rangers', 'owner']);
    db.update_async('INSERT INTO `bs_faction_members` (`character_id`, `faction_id`, `rank`) VALUES (?, ?, ?)', [c2, 'rangers', 'member']);

    // Roster JOIN against compatibility VIEW bs_characters + MySQL FIELD() ordering
    const roster = db.query_async(
        "SELECT m.character_id, m.rank, c.first_name, c.last_name FROM bs_faction_members m JOIN bs_characters c ON c.id = m.character_id WHERE m.faction_id = ? ORDER BY FIELD(m.rank, 'owner', 'officer', 'member'), c.first_name",
        ['rangers']
    );
    assert.equal(roster.length, 2);
    assert.equal(roster[0].first_name, 'Arthur');
    assert.equal(roster[1].first_name, 'Sadie');

    // Treasury balance + log
    db.update_async(
        'INSERT INTO `bs_faction_banks` (`faction_id`, `balance`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `balance` = `balance` + VALUES(`balance`)',
        ['rangers', 5000]
    );
    db.insert_async(
        "INSERT INTO `bs_faction_bank_log` (`faction_id`, `character_id`, `direction`, `amount`, `note`) VALUES (?, ?, 'deposit', ?, ?)",
        ['rangers', c1, 5000, 'seed']
    );
    assert.equal(db.scalar_async('SELECT `balance` FROM `bs_faction_banks` WHERE `faction_id` = ?', ['rangers']), 5000);

    // Ranks upsert + reputation + progress (including bonus_points)
    db.update_async(
        'INSERT INTO `bs_faction_ranks` (`faction_id`, `rank_id`, `label`, `sort`, `perms_json`, `daily_cap`) VALUES (?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE `label` = VALUES(`label`), `daily_cap` = VALUES(`daily_cap`)',
        ['rangers', 'owner', 'Leader', 1, '{}', 10000]
    );
    db.update_async(
        'INSERT INTO `bs_faction_reputation` (`character_id`, `faction_id`, `reputation`) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE `reputation` = VALUES(`reputation`)',
        [c1, 'rangers', 250]
    );
    db.update_async(
        'INSERT INTO `bs_faction_progress` (`faction_id`, `xp`, `colour`, `style`, `day_key`, `week_key`, `bonus_points`) VALUES (?, ?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE `xp` = VALUES(`xp`), `bonus_points` = VALUES(`bonus_points`)',
        ['rangers', 1200, '#c9a35a', 'banner', '2026-12-26', '2026-W52', 3]
    );
    assert.equal(db.scalar_async('SELECT `bonus_points` FROM `bs_faction_progress` WHERE `faction_id` = ?', ['rangers']), 3);

    // Patched sqlite_master faction_id table discovery
    const tables = db.query_async(
        "SELECT name AS TABLE_NAME FROM sqlite_master WHERE type = 'table' AND name LIKE 'bs_faction_%' AND sql LIKE '%faction_id%'"
    );
    assert.ok(tables.some(r => r.TABLE_NAME === 'bs_faction_members'));
    assert.ok(tables.some(r => r.TABLE_NAME === 'bs_faction_banks'));

    // UPDATE IGNORE rename migration pattern
    db.update_async("UPDATE IGNORE `bs_faction_members` SET `faction_id` = ? WHERE `faction_id` = ?", ['new_rangers', 'rangers']);
    assert.equal(db.scalar_async("SELECT COUNT(*) FROM `bs_faction_members` WHERE `faction_id` = 'new_rangers'"), 2);
    db.close();
});

test('Wave 2: bs_jobs, bs_darkzone, bs_operations, and bs_recycler schemas', () => {
    const { db, c1 } = makeWave2Db();

    // bs_jobs tables
    db.update_async(
        'INSERT INTO `bs_job_stats` (`character_id`, `faction_id`, `week`, `rep`, `contracts`) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE `rep` = VALUES(`rep`), `contracts` = VALUES(`contracts`)',
        [c1, 'rangers', '2026-W52', 400, 3]
    );
    assert.equal(db.scalar_async('SELECT `rep` FROM `bs_job_stats` WHERE `character_id` = ?', [c1]), 400);

    // bs_darkzone tables
    db.update_async(
        'INSERT INTO `bs_dz_state` (`k`, `v`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `v` = VALUES(`v`)',
        ['status', JSON.stringify({ active: true })]
    );
    assert.strictEqual(db.scalar_async("SELECT JSON_EXTRACT(`v`, '$.active') FROM `bs_dz_state` WHERE `k` = 'status'"), 1);

    // bs_operations tables
    db.update_async(
        'INSERT INTO `bs_ops_state` (`k`, `v`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `v` = VALUES(`v`)',
        ['power_holder', 'rangers']
    );
    assert.equal(db.scalar_async("SELECT `v` FROM `bs_ops_state` WHERE `k` = 'power_holder'"), 'rangers');

    // Cascade delete cleans bs_faction_members & bs_job_stats if FK attached
    db.update_async('INSERT INTO `bs_faction_members` (`character_id`, `faction_id`, `rank`) VALUES (?, ?, ?)', [c1, 'rangers', 'owner']);
    db.update_async('DELETE FROM `bs_fsx_char_map` WHERE `bs_char_id` = ?', [c1]);
    assert.equal(db.scalar_async('SELECT COUNT(*) FROM `bs_faction_members` WHERE `character_id` = ?', [c1]), 0);
    db.close();
});

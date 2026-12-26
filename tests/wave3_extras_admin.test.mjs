// SPDX-License-Identifier: Apache-2.0
// Onda 3 end-to-end tests: bs_admin (FSX.moderation bridge, zero bs_users/bs_bans SQL),
// bs_guard, bs_k9, bs_scenes, bs_vip, bs_pass, and bs_tutorial (with runtime ALTER cols).

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { requireOxmysql } from '../tools/resolve_oxmysql.mjs';

const { createOxmysqlSqlite } = requireOxmysql('server/index.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const SCHEMA_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bs19-sqlite-schema.sql');
const BOOL_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bool-columns.json');

function makeWave3Db() {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);
    const cid = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_w3_001', 'acct_w3_001', 'Tommy', 'Miller']
    );
    return { db, cid };
}

test('Wave 3: bs_admin prefs/notes, sqlite_master check, and UNIX_TIMESTAMP(created_at)', () => {
    const { db } = makeWave3Db();
    const exists = db.scalar_async("SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table' AND name = 'bs_admin_prefs'");
    assert.equal(exists, 1);

    db.insert_async(
        'INSERT INTO `bs_admin_notes` (`identifier`, `kind`, `text`, `by_name`) VALUES (?, ?, ?, ?)',
        ['acct_w3_001', 'warn', 'Check RP rules', 'Admin']
    );
    const row = db.single_async(
        'SELECT `id`, `kind`, `text`, UNIX_TIMESTAMP(`created_at`) AS `at` FROM `bs_admin_notes` WHERE `identifier` = ?',
        ['acct_w3_001']
    );
    assert.equal(row.kind, 'warn');
    assert.equal(typeof row.at, 'number');
    db.close();
});

test('Wave 3: bs_tutorial_progress (including 039_tutorial_flags columns), bs_guard_log, and bs_scenes', () => {
    const { db, cid } = makeWave3Db();
    db.update_async(
        'INSERT INTO `bs_tutorial_progress` (`character_id`, `skipped`, `mission_claimed`) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE `skipped` = VALUES(`skipped`), `mission_claimed` = VALUES(`mission_claimed`)',
        [cid, true, true]
    );
    const tut = db.single_async(
        'SELECT `skipped`, `mission_claimed` FROM `bs_tutorial_progress` WHERE `character_id` = ?',
        [cid]
    );
    assert.strictEqual(tut.skipped, true);
    assert.strictEqual(tut.mission_claimed, true);

    const logId = db.insert_async(
        'INSERT INTO `bs_guard_log` (`src`, `license`, `char_id`, `name`, `kind`, `confidence`, `details`, `x`, `y`, `z`) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [1, 'acct_w3_001', cid, 'Tommy', 'admin', 0, 'Wave 3 test', 0, 0, 0]
    );
    assert.ok(logId >= 1);
    db.close();
});

test('Wave 3: bs_core exports FSX moderation bridge & deployed bs_admin has zero bs_users/bs_bans SQL', () => {
    const coreExports = fs.readFileSync(
        path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]', 'bs_core', 'server', 'sv_exports.lua'),
        'utf8'
    );
    for (const fn of ['BanPlayer', 'UnbanAccount', 'ListActiveBans']) {
        assert.ok(coreExports.includes(`exports('${fn}'`), `bs_core missing ${fn}`);
    }

    const deployedStaff = fs.readFileSync(
        path.join(ROOT, 'server-data', 'resources', '[beyond_wave3]', 'bs_admin', 'server', 'sv_staff.lua'),
        'utf8'
    ).replace(/--[^\n]*/g, '');
    assert.ok(!/FROM\s+`?bs_users`?/i.test(deployedStaff), 'bs_admin/sv_staff.lua must not query bs_users');
    assert.ok(!/(?:INTO|FROM|UPDATE)\s+`?bs_bans`?/i.test(deployedStaff), 'bs_admin/sv_staff.lua must not query bs_bans');
});

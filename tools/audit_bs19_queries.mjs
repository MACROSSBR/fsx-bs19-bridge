// SPDX-License-Identifier: Apache-2.0
// Full static audit of real BS19 SQL queries against bs19-sqlite-schema.sql.
// 1. Applies bs19-sqlite-schema.sql to a fresh in-memory SQLite DB.
// 2. Checks PRAGMA foreign_key_check, triggers, and bs_fsx_char_map ON DELETE CASCADE.
// 3. Extracts literal SQL queries from ALL 59 resources in upstream/bs19/resources/[beyond],
//    translates each with translator.js, and validates sqlite.prepare().

import fs from 'node:fs';
import path from 'node:path';
import { requireOxmysql } from './resolve_oxmysql.mjs';

const { createOxmysqlSqlite } = requireOxmysql('server/index.js');
const { translateSql } = requireOxmysql('server/translator.js');
const { bindParams } = requireOxmysql('server/binder.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const SCHEMA_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bs19-sqlite-schema.sql');
const BOOL_PATH = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', 'bool-columns.json');
const BEYOND_DIR = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]');
const WAVE1_DEPLOYED_DIR = path.join(ROOT, 'server-data', 'resources', '[beyond_wave1]');
const WAVE2_DEPLOYED_DIR = path.join(ROOT, 'server-data', 'resources', '[beyond_wave2]');
const WAVE3_DEPLOYED_DIR = path.join(ROOT, 'server-data', 'resources', '[beyond_wave3]');
const EXCLUDED_RESOURCES = new Set(['bs_multichar', 'bs_ui', 'bs_esx_bridge', 'bs_fpdebug']);

const WAVES = {
    wave0: new Set(['bs_core', 'bs_inventory', 'bs_vehicles']),
    wave1: new Set([
        'bs_config', 'bs_interactions', 'bs_radial', 'bs_radio',
        'bs_world', 'bs_assets', 'nodes', 'bs_zombies', 'bs_zombiepeds', 'bs_zombiesfx',
        'bs_bodily', 'bs_medical', 'bs_economy', 'bs_stash', 'bs_crafting',
        'bs_building', 'bs_building_assets', 'bs_traders', 'bs_missions', 'bs_weapons', 'bs_skills',
    ]),
    wave2: new Set(['bs_factions', 'bs_faction_bases', 'bs_jobs', 'bs_menu', 'bs_mining', 'bs_drugs', 'bs_recycler', 'bs_extraction', 'bs_darkzone', 'bs_operations']),
};

function waveOf(res) {
    if (WAVES.wave0.has(res)) return 'wave0';
    if (WAVES.wave1.has(res)) return 'wave1';
    if (WAVES.wave2.has(res)) return 'wave2';
    return 'wave3';
}

function walkLua(dir, out = []) {
    if (!fs.existsSync(dir)) return out;
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory()) walkLua(p, out);
        else if (p.endsWith('.lua')) out.push(p);
    }
    return out;
}

/** Extract static SQL strings passed to oxmysql / BS.DB calls (skips dynamic `..` concats). */
function extractQueriesFromLua(text) {
    const queries = [];
    const callRe = /(?:exports\.oxmysql:(?:query|single|scalar|insert|update|execute|prepare|rawExecute)(?:_async)?|BS\.DB\.(?:Query|Single|Scalar|Insert|Update|Prepare)|(?:^|[^a-zA-Z0-9_])(?:q|one|x|exec))\s*\(\s*/g;
    let m;
    while ((m = callRe.exec(text)) !== null) {
        let i = m.index + m[0].length;
        let sql = null;
        if (text.startsWith('[[', i)) {
            const end = text.indexOf(']]', i + 2);
            if (end !== -1) {
                sql = text.slice(i + 2, end).trim();
                i = end + 2;
            }
        } else if (text[i] === "'" || text[i] === '"') {
            const q = text[i];
            let j = i + 1;
            while (j < text.length) {
                if (text[j] === '\\') { j += 2; continue; }
                if (text[j] === q) break;
                j++;
            }
            if (j < text.length) {
                sql = text.slice(i + 1, j).replace(/\\'/g, "'").replace(/\\"/g, '"').trim();
                i = j + 1;
            }
        }
        if (!sql) continue;
        // Skip partial SQL fragments concatenated dynamically with Lua `..`
        while (i < text.length && /\s/.test(text[i])) i++;
        if (text.startsWith('..', i)) continue;
        if (/^(?:SELECT|INSERT|UPDATE|DELETE|REPLACE|CREATE|ALTER|DROP|WITH)\b/i.test(sql)) {
            queries.push(sql);
        }
    }
    return queries;
}

function main() {
    const db = createOxmysqlSqlite(':memory:', { boolColumnsPath: BOOL_PATH });
    db.applySchemaFile(SCHEMA_PATH);

    // 1. Structural checks
    const fkViolations = db.engine.all('PRAGMA foreign_key_check');
    const tableCount = db.engine.all("SELECT count(*) AS c FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")[0].c;
    const triggerCount = db.engine.all("SELECT count(*) AS c FROM sqlite_master WHERE type='trigger'")[0].c;
    const viewCount = db.engine.all("SELECT count(*) AS c FROM sqlite_master WHERE type='view'")[0].c;

    // 2. Cascade delete verification via bs_fsx_char_map
    const charId = db.insert_async(
        'INSERT INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`) VALUES (?, ?, ?, ?)',
        ['char_test_001', 'acct_test_001', 'Test', 'Survivor']
    );
    db.insert_async('INSERT INTO `bs_character_progression` (`bs_char_id`, `level`, `xp`) VALUES (?, ?, ?)', [charId, 5, 420]);
    const joined = db.single_async('SELECT `id`, `first_name`, `level`, `xp` FROM `bs_characters` WHERE `id` = ?', [charId]);
    if (!joined || joined.level !== 5 || joined.first_name !== 'Test') {
        throw new Error('bs_characters compatibility VIEW check failed');
    }
    // Check updated_at trigger
    db.update_async("UPDATE `bs_character_progression` SET `updated_at` = '2020-01-01 00:00:00' WHERE `bs_char_id` = ?", [charId]);
    db.update_async('UPDATE `bs_character_progression` SET `xp` = 500 WHERE `bs_char_id` = ?', [charId]);
    const newTs = db.scalar_async('SELECT `updated_at` FROM `bs_character_progression` WHERE `bs_char_id` = ?', [charId]);
    const triggerWorks = newTs !== '2020-01-01 00:00:00';
    // Delete bs_fsx_char_map row -> cascade must delete bs_character_progression
    db.update_async('DELETE FROM `bs_fsx_char_map` WHERE `bs_char_id` = ?', [charId]);
    const remainingProg = db.scalar_async('SELECT COUNT(*) FROM `bs_character_progression` WHERE `bs_char_id` = ?', [charId]);

    // 3. Static SQL query audit across ALL 59 resources
    const stats = {
        wave0: { total: 0, passed: 0, failed: [] },
        wave1: { total: 0, passed: 0, failed: [] },
        wave2: { total: 0, passed: 0, failed: [] },
        wave3: { total: 0, passed: 0, failed: [] },
    };

    const resources = fs.readdirSync(BEYOND_DIR).filter(d => fs.statSync(path.join(BEYOND_DIR, d)).isDirectory()).sort();
    for (const res of resources) {
        if (EXCLUDED_RESOURCES.has(res)) continue;
        const wave = waveOf(res);
        // Audit DEPLOYED Wave 1 / Wave 2 / Wave 3 resources (post-patch) when present!
        const deployedWave1 = path.join(WAVE1_DEPLOYED_DIR, res);
        const deployedWave2 = path.join(WAVE2_DEPLOYED_DIR, res);
        const deployedWave3 = path.join(WAVE3_DEPLOYED_DIR, res);
        let serverDir = path.join(BEYOND_DIR, res);
        let baseForRel = BEYOND_DIR;
        if (wave === 'wave1' && fs.existsSync(deployedWave1)) {
            serverDir = deployedWave1;
            baseForRel = WAVE1_DEPLOYED_DIR;
        } else if (wave === 'wave2' && fs.existsSync(deployedWave2)) {
            serverDir = deployedWave2;
            baseForRel = WAVE2_DEPLOYED_DIR;
        } else if (wave === 'wave3' && fs.existsSync(deployedWave3)) {
            serverDir = deployedWave3;
            baseForRel = WAVE3_DEPLOYED_DIR;
        }
        for (const f of walkLua(serverDir)) {
            if (!f.includes(`${path.sep}server${path.sep}`) && !path.basename(f).startsWith('server')) continue;
            const text = fs.readFileSync(f, 'utf8');
            const queries = extractQueriesFromLua(text);
            const rel = path.relative(baseForRel, f).replace(/\\/g, '/');

            for (const rawSql of queries) {
                stats[wave].total++;
                try {
                    const tr = translateSql(rawSql, db.schemaMeta);
                    if (tr.skipped || tr.statements.length === 0) {
                        stats[wave].passed++;
                        continue;
                    }
                    // Skip DDL queries in static prepare check (tables already in baseline)
                    if (tr.isDdl) {
                        stats[wave].passed++;
                        continue;
                    }
                    // Replace unexpanded named/positional placeholders safely for prepare check
                    const prepared = bindParams(tr.statements[0], []);
                    // If query contained IN (?) we expanded to NULL; prepare compiles cleanly
                    db.engine.db.prepare(prepared.sql);
                    stats[wave].passed++;
                } catch (err) {
                    stats[wave].failed.push({
                        resource: res,
                        file: rel,
                        error: err.message,
                        sql: rawSql.replace(/\s+/g, ' ').slice(0, 140),
                    });
                }
            }
        }
    }

    const report = {
        schema: {
            tableCount,
            triggerCount,
            viewCount,
            fkViolations: fkViolations.length,
            cascadeDeletePassed: remainingProg === 0,
            updatedAtTriggerPassed: triggerWorks,
        },
        waves: {
            wave0: { total: stats.wave0.total, passed: stats.wave0.passed, failedCount: stats.wave0.failed.length },
            wave1: { total: stats.wave1.total, passed: stats.wave1.passed, failedCount: stats.wave1.failed.length },
            wave2: { total: stats.wave2.total, passed: stats.wave2.passed, failedCount: stats.wave2.failed.length },
            wave3: { total: stats.wave3.total, passed: stats.wave3.passed, failedCount: stats.wave3.failed.length },
        },
        sampleFailures: {
            wave0: stats.wave0.failed.slice(0, 10),
            wave1: stats.wave1.failed.slice(0, 15),
            wave2: stats.wave2.failed.slice(0, 15),
            wave3: stats.wave3.failed.slice(0, 10),
        },
    };

    console.log(JSON.stringify(report, null, 2));
    db.close();

    if (fkViolations.length > 0 || remainingProg !== 0 || !triggerWorks) {
        process.exit(1);
    }
}

main();

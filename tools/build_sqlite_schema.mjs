// SPDX-License-Identifier: Apache-2.0
// Builds packages/fsx_bs19_bridge/sql/bs19-sqlite-schema.sql and bool-columns.json
// from upstream BS19 SQL + runtime CREATE TABLE statements discovered in Lua files.

import fs from 'node:fs';
import path from 'node:path';
import { requireOxmysql } from './resolve_oxmysql.mjs';

const { translateCreateTable, translateAlterTable, splitTopLevelComma } = requireOxmysql('server/translator.js');

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_ROOT = path.join(ROOT, 'upstream', 'bs19');
const OUT_DIR = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql');

// Core tables owned authoritatively by fsx-core (excluded as real writable tables;
// `bs_characters` is provided as a read-only SQLite VIEW over bs_fsx_char_map +
// bs_character_progression so BS19 JOINs keep working with zero state duplication).
// Native BS19 inventory tables (`bs_inventories`, `bs_inventory_items`,
// `bs_item_definitions`) live in SQLite so 2D grid, backpacks, magazines,
// clothing, medical tab, and attachments work identically to upstream BS19 while
// FSX Core stays authoritative for identity, money, needs, vehicles, groups, and bans.
const EXCLUDED_TABLES = new Set([
    'bs_migrations',
    'bs_users',
    'bs_characters',
    'bs_bans',
    'bs_transactions',
]);

function walkLua(dir, out = []) {
    if (!fs.existsSync(dir)) return out;
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory()) walkLua(p, out);
        else if (p.endsWith('.lua')) out.push(p);
    }
    return out;
}

/** Extract complete CREATE TABLE (...) statements from SQL text. */
function extractCreateTables(text, sourceLabel) {
    const results = [];
    const re = /CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?`?([a-zA-Z0-9_]+)`?\s*\(/gi;
    let m;
    while ((m = re.exec(text)) !== null) {
        const name = m[1];
        if (name.toUpperCase() === 'IF') continue;
        const openIdx = text.indexOf('(', m.index);
        if (openIdx === -1) continue;
        let depth = 0;
        let inSingle = false;
        let inBacktick = false;
        let closeIdx = -1;
        for (let i = openIdx; i < text.length; i++) {
            const ch = text[i];
            const prev = i > 0 ? text[i - 1] : '';
            if (!inBacktick && ch === "'" && prev !== '\\') {
                if (inSingle && text[i + 1] === "'") { i++; continue; }
                inSingle = !inSingle;
            } else if (!inSingle && ch === '`') {
                inBacktick = !inBacktick;
            } else if (!inSingle && !inBacktick) {
                if (ch === '(') depth++;
                else if (ch === ')') {
                    depth--;
                    if (depth === 0) {
                        closeIdx = i;
                        break;
                    }
                }
            }
        }
        if (closeIdx === -1) continue;
        const stmt = text.slice(m.index, closeIdx + 1);
        results.push({ name, sql: stmt, source: sourceLabel });
    }
    return results;
}

/**
 * Re-anchors foreign keys that pointed to bs_characters(id) -> bs_fsx_char_map(bs_char_id)
 * and strips/converts foreign keys pointing to excluded core tables (bs_users, etc.).
 */
function reanchorForeignKeys(createSql) {
    return createSql
        .replace(
            /REFERENCES\s+`?bs_characters`?\s*\(\s*`?id`?\s*\)/gi,
            'REFERENCES `bs_fsx_char_map` (`bs_char_id`)'
        )
        // Drop FK constraints pointing to excluded tables like bs_users / bs_inventories / bs_item_definitions
        .replace(
            /,?\s*(?:CONSTRAINT\s+`?[a-zA-Z0-9_]+`?\s+)?FOREIGN\s+KEY\s*\([^)]+\)\s*REFERENCES\s+`?(?:bs_users|bs_inventories|bs_inventory_items|bs_item_definitions|bs_bans|bs_transactions)`?\s*\([^)]+\)(?:\s+ON\s+(?:DELETE|UPDATE)\s+(?:CASCADE|SET\s+NULL|RESTRICT|NO\s+ACTION))*/gi,
            ''
        )
        // Clean any stray double commas or trailing comma before closing paren
        .replace(/,\s*,/g, ',')
        .replace(/,(\s*\)\s*;?)/g, '$1');
}

function normalizeCreateHeader(sql) {
    return sql.replace(/^CREATE\s+TABLE\s+(?!IF\s+NOT\s+EXISTS)/i, 'CREATE TABLE IF NOT EXISTS ');
}

async function main() {
    fs.mkdirSync(OUT_DIR, { recursive: true });

    const manualSqlPath = path.join(BS19_ROOT, 'SQL', 'bs19-manual-install.sql');
    const manualSql = fs.readFileSync(manualSqlPath, 'utf8');
    const manualTables = extractCreateTables(manualSql, 'bs19-manual-install.sql');

    const seen = new Map();
    for (const t of manualTables) {
        if (!seen.has(t.name.toLowerCase())) seen.set(t.name.toLowerCase(), t);
    }

    // Discover runtime CREATE TABLE statements in Lua files
    const beyondDir = path.join(BS19_ROOT, 'resources', '[beyond]');
    const runtimeAdded = [];
    for (const f of walkLua(beyondDir)) {
        const content = fs.readFileSync(f, 'utf8');
        const rel = path.relative(beyondDir, f).replace(/\\/g, '/');
        for (const t of extractCreateTables(content, rel)) {
            const key = t.name.toLowerCase();
            if (!seen.has(key)) {
                seen.set(key, t);
                runtimeAdded.push(t.name);
            }
        }
    }

    const boolColumnsByTable = {};
    const chunks = [];

    chunks.push(`-- ============================================================================
-- BS19 -> FSX Framework SQLite Baseline Schema (v1.2.1)
-- Generated automatically by packages/fsx_bs19_bridge/tools/build_sqlite_schema.mjs
-- DO NOT EDIT MANUALLY. Re-run the generator after updating upstream/bs19.
--
-- Core tables owned by fsx-core (world.sqlite3) are excluded here:
--   ${[...EXCLUDED_TABLES].join(', ')}
-- Compatibility VIEW \`bs_characters\` exposes read-only projections over
-- \`bs_fsx_char_map\` + \`bs_character_progression\` for BS19 SQL JOINs.
-- ============================================================================

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS \`bs_sqlite_migrations\` (
    \`id\` INTEGER PRIMARY KEY AUTOINCREMENT,
    \`version\` TEXT NOT NULL UNIQUE,
    \`checksum\` TEXT NULL,
    \`applied_at\` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Canonical bridge key map: FSX TEXT character_id <-> BS19 INTEGER bs_char_id.
-- Deleting a row here (on FSX \`character.deleted\`) cascades through all BS19 child tables.
CREATE TABLE IF NOT EXISTS \`bs_fsx_char_map\` (
    \`bs_char_id\` INTEGER PRIMARY KEY AUTOINCREMENT,
    \`fsx_char_id\` TEXT NOT NULL UNIQUE,
    \`fsx_account_id\` TEXT NOT NULL,
    \`first_name\` TEXT NOT NULL DEFAULT '',
    \`last_name\` TEXT NOT NULL DEFAULT '',
    \`gender\` TEXT NOT NULL DEFAULT 'male',
    \`dob\` TEXT NULL,
    \`deleted_at\` TEXT NULL,
    \`created_at\` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    \`last_played\` TEXT NULL
);
CREATE INDEX IF NOT EXISTS \`idx_bs_fsx_char_map_account\` ON \`bs_fsx_char_map\` (\`fsx_account_id\`);

-- BS19-specific RPG progression & UI prefs (NOT duplicating FSX money/needs/inventory).
CREATE TABLE IF NOT EXISTS \`bs_character_progression\` (
    \`bs_char_id\` INTEGER PRIMARY KEY,
    \`class\` TEXT NOT NULL DEFAULT 'survivor',
    \`level\` INTEGER NOT NULL DEFAULT 1 CHECK (\`level\` >= 1),
    \`xp\` INTEGER NOT NULL DEFAULT 0 CHECK (\`xp\` >= 0),
    \`skill_points\` INTEGER NOT NULL DEFAULT 0 CHECK (\`skill_points\` >= 0),
    \`hud_settings\` TEXT NULL,
    \`appearance\` TEXT NULL,
    \`metadata\` TEXT NULL,
    \`outfit\` TEXT NULL,
    \`pending_equip\` TEXT NULL,
    \`pos_x\` REAL NULL,
    \`pos_y\` REAL NULL,
    \`pos_z\` REAL NULL,
    \`heading\` REAL NULL,
    \`playtime\` INTEGER NOT NULL DEFAULT 0 CHECK (\`playtime\` >= 0),
    \`updated_at\` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (\`bs_char_id\`) REFERENCES \`bs_fsx_char_map\` (\`bs_char_id\`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS \`trg_bs_character_progression_updated_at\`
AFTER UPDATE ON \`bs_character_progression\`
WHEN NEW.\`updated_at\` = OLD.\`updated_at\`
BEGIN
    UPDATE \`bs_character_progression\` SET \`updated_at\` = CURRENT_TIMESTAMP WHERE \`bs_char_id\` = NEW.\`bs_char_id\`;
END;

-- BS19 DayZ auxiliary vehicle state anchored to FSX.vehicles (plate / fsx_vehicle_id).
CREATE TABLE IF NOT EXISTS \`bs_vehicle_dayz_state\` (
    \`id\` INTEGER PRIMARY KEY AUTOINCREMENT,
    \`fsx_vehicle_id\` TEXT NULL UNIQUE,
    \`plate\` TEXT NOT NULL UNIQUE,
    \`fuel\` REAL NOT NULL DEFAULT 100.0,
    \`body_health\` REAL NOT NULL DEFAULT 1000.0,
    \`engine_health\` REAL NOT NULL DEFAULT 1000.0,
    \`tank_health\` REAL NOT NULL DEFAULT 1000.0,
    \`parts\` TEXT NULL,
    \`missing\` TEXT NULL,
    \`mods\` TEXT NULL,
    \`tyres_burst\` TEXT NULL,
    \`props\` TEXT NULL,
    \`position\` TEXT NULL,
    \`locked\` INTEGER NOT NULL DEFAULT 0,
    \`scrapped\` INTEGER NOT NULL DEFAULT 0,
    \`world_spawn\` INTEGER NOT NULL DEFAULT 0,
    \`updated_at\` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TRIGGER IF NOT EXISTS \`trg_bs_vehicle_dayz_state_updated_at\`
AFTER UPDATE ON \`bs_vehicle_dayz_state\`
WHEN NEW.\`updated_at\` = OLD.\`updated_at\`
BEGIN
    UPDATE \`bs_vehicle_dayz_state\` SET \`updated_at\` = CURRENT_TIMESTAMP WHERE \`id\` = NEW.\`id\`;
END;

-- Read-only projection view so upstream BS19 SQL JOINs against \`bs_characters\` keep working
-- without duplicating FSX-authoritative money, needs, or identity tables.
CREATE VIEW IF NOT EXISTS \`bs_characters\` AS
SELECT
    m.\`bs_char_id\` AS \`id\`,
    m.\`fsx_account_id\` AS \`user_id\`,
    m.\`fsx_char_id\` AS \`fsx_char_id\`,
    m.\`first_name\` AS \`first_name\`,
    m.\`last_name\` AS \`last_name\`,
    m.\`gender\` AS \`gender\`,
    m.\`dob\` AS \`dob\`,
    COALESCE(p.\`class\`, 'survivor') AS \`class\`,
    COALESCE(p.\`level\`, 1) AS \`level\`,
    COALESCE(p.\`xp\`, 0) AS \`xp\`,
    COALESCE(p.\`skill_points\`, 0) AS \`skill_points\`,
    COALESCE(p.\`playtime\`, 0) AS \`playtime\`,
    p.\`pos_x\` AS \`pos_x\`,
    p.\`pos_y\` AS \`pos_y\`,
    p.\`pos_z\` AS \`pos_z\`,
    p.\`heading\` AS \`heading\`,
    p.\`appearance\` AS \`appearance\`,
    p.\`metadata\` AS \`metadata\`,
    p.\`hud_settings\` AS \`hud_settings\`,
    m.\`created_at\` AS \`created_at\`,
    m.\`last_played\` AS \`last_played\`,
    m.\`deleted_at\` AS \`deleted_at\`
FROM \`bs_fsx_char_map\` m
LEFT JOIN \`bs_character_progression\` p ON p.\`bs_char_id\` = m.\`bs_char_id\`;
`);

    boolColumnsByTable['bs_vehicle_dayz_state'] = ['locked', 'scrapped', 'world_spawn'];

    let convertedCount = 0;
    let triggerCount = 2; // progression + vehicle_dayz_state
    const failedTables = [];

    for (const [, entry] of seen) {
        if (EXCLUDED_TABLES.has(entry.name.toLowerCase())) continue;

        const withIfne = normalizeCreateHeader(entry.sql);
        let reanchored = reanchorForeignKeys(withIfne);
        // Add missing ON DELETE CASCADE FK for tables upstream BS19 forgot to link
        if (entry.name.toLowerCase() === 'bs_character_medical' && !/FOREIGN\s+KEY/i.test(reanchored)) {
            reanchored = reanchored.replace(
                /\)\s*$/,
                ', FOREIGN KEY (`character_id`) REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE)'
            );
        }
        const translated = translateCreateTable(reanchored);
        if (!translated) {
            failedTables.push(`${entry.name} (${entry.source})`);
            continue;
        }
        convertedCount++;
        if (translated.boolColumns.length > 0) {
            boolColumnsByTable[entry.name.toLowerCase()] = [...new Set(translated.boolColumns.map(c => c.toLowerCase()))];
        }
        const trigFound = translated.statements.some(s => /^CREATE\s+TRIGGER\b/i.test(s));
        if (trigFound) triggerCount++;

        chunks.push(`-- Source: ${entry.source}\n${translated.statements.join('\n')}\n`);
    }

    // Extract ALL ALTER TABLE ... ADD COLUMN statements across bs_core/sql/*.sql (via
    // semicolon splitting so multi-line & multi-ADD clauses are preserved) + runtime Lua.
    const alterCandidates = [];
    const pushAlterStatement = (rawStmt, sourceLabel) => {
        const cleaned = rawStmt.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ').trim().replace(/;+$/, '');
        const head = cleaned.match(/^ALTER\s+TABLE\s+`?([a-zA-Z0-9_]+)`?\s+([\s\S]+)$/i);
        if (!head) return;
        const tbl = head[1];
        if (EXCLUDED_TABLES.has(tbl.toLowerCase()) || !seen.has(tbl.toLowerCase())) return;
        const actions = splitTopLevelComma(head[2]);
        for (const act of actions) {
            const m = act.trim().match(/^ADD\s+(?:COLUMN\s+)?(?:IF\s+NOT\s+EXISTS\s+)?`?([a-zA-Z0-9_]+)`?\s+([\s\S]+)$/i);
            if (!m) continue;
            const col = m[1];
            if (/^(?:INDEX|KEY|UNIQUE|PRIMARY|CONSTRAINT|FOREIGN)$/i.test(col)) continue;
            alterCandidates.push({
                table: tbl,
                col,
                raw: `ALTER TABLE \`${tbl}\` ADD COLUMN \`${col}\` ${m[2].trim()}`,
                source: sourceLabel,
            });
        }
    };

    const sqlDir = path.join(beyondDir, 'bs_core', 'sql');
    if (fs.existsSync(sqlDir)) {
        for (const sf of fs.readdirSync(sqlDir).filter(f => f.endsWith('.sql')).sort()) {
            const content = fs.readFileSync(path.join(sqlDir, sf), 'utf8').replace(/--[^\n]*/g, '');
            for (const stmt of content.split(';')) {
                if (/\bALTER\s+TABLE\b/i.test(stmt)) {
                    pushAlterStatement(stmt, `bs_core/sql/${sf}`);
                }
            }
        }
    }
    const luaAlterRe = /ALTER\s+TABLE\s+`?[a-zA-Z0-9_]+`?\s+ADD\s+(?:COLUMN\s+)?(?:IF\s+NOT\s+EXISTS\s+)?`?[a-zA-Z0-9_]+`?\s+[^'";]+/gi;
    for (const f of walkLua(beyondDir)) {
        const rel = path.relative(beyondDir, f).replace(/\\/g, '/');
        const text = fs.readFileSync(f, 'utf8');
        let am;
        luaAlterRe.lastIndex = 0;
        while ((am = luaAlterRe.exec(text)) !== null) {
            pushAlterStatement(am[0], rel);
        }
    }

    // Load generated baseline into a temp in-memory SQLite DB to deduplicate existing columns cleanly
    const { DatabaseSync } = await import('node:sqlite');
    const tmpDb = new DatabaseSync(':memory:');
    tmpDb.exec(chunks.join('\n'));
    const existingCols = new Map();
    const getCols = (tbl) => {
        const k = tbl.toLowerCase();
        if (existingCols.has(k)) return existingCols.get(k);
        const rows = tmpDb.prepare(`PRAGMA table_info("${tbl}")`).all();
        const set = new Set(rows.map(r => String(r.name).toLowerCase()));
        existingCols.set(k, set);
        return set;
    };

    const alterChunks = [];
    let runtimeAltersAdded = 0;
    for (const alt of alterCandidates) {
        const cols = getCols(alt.table);
        if (cols.has(alt.col.toLowerCase())) continue;
        // Skip SQLite-incompatible non-constant defaults via translateAlterTable
        const translatedAlt = translateAlterTable(alt.raw, null);
        if (translatedAlt.skip || !translatedAlt.statements.length) continue;
        const stmt = translatedAlt.statements[0];
        try {
            tmpDb.exec(stmt);
            cols.add(alt.col.toLowerCase());
            if (/TINYINT\s*\(\s*1\s*\)/i.test(alt.raw)) {
                const tk = alt.table.toLowerCase();
                boolColumnsByTable[tk] = [...new Set([...(boolColumnsByTable[tk] || []), alt.col.toLowerCase()])];
            }
            alterChunks.push(`-- Runtime ALTER from ${alt.source}\n${stmt}`);
            runtimeAltersAdded++;
        } catch {
            // Skip malformed regex-captured ALTER fragments
        }
    }
    tmpDb.close();

    if (alterChunks.length > 0) {
        chunks.push(`-- ============================================================================\n-- Runtime ALTER TABLE ADD COLUMN statements consolidated from BS19 v1.2.1\n-- ============================================================================\n${alterChunks.join('\n')}\n`);
    }

    chunks.push(`INSERT OR IGNORE INTO \`bs_sqlite_migrations\` (\`version\`, \`checksum\`) VALUES ('bs19-v1.2.1-sqlite-baseline', 'generated');\n`);

    const schemaOutPath = path.join(OUT_DIR, 'bs19-sqlite-schema.sql');
    const boolOutPath = path.join(OUT_DIR, 'bool-columns.json');
    fs.writeFileSync(schemaOutPath, chunks.join('\n'), 'utf8');
    fs.writeFileSync(boolOutPath, JSON.stringify(boolColumnsByTable, null, 2) + '\n', 'utf8');

    console.log(JSON.stringify({
        ok: failedTables.length === 0,
        manualTables: manualTables.length,
        runtimeTablesAdded: runtimeAdded.length,
        runtimeNames: runtimeAdded,
        runtimeAltersAdded,
        excludedCoreTables: EXCLUDED_TABLES.size,
        convertedTables: convertedCount,
        triggersGenerated: triggerCount,
        boolTablesCount: Object.keys(boolColumnsByTable).length,
        failedTables,
        schemaPath: schemaOutPath,
        boolPath: boolOutPath,
    }, null, 2));

    if (failedTables.length > 0) process.exit(1);
}

main();

// SPDX-License-Identifier: Apache-2.0
// Reproducibly deploys Onda 2 BS19 resources (factions, bases, jobs, menu,
// mining, drugs, recycler, extraction, darkzone, operations) into
// server-data/resources/[beyond_wave2]/ without mutating upstream/bs19.

import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_BEYOND = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]');
const SERVER_RES = path.join(ROOT, 'server-data', 'resources');

const WAVE2_BEYOND = [
    'bs_factions',
    'bs_faction_bases',
    'bs_jobs',
    'bs_menu',
    'bs_mining',
    'bs_drugs',
    'bs_recycler',
    'bs_extraction',
    'bs_darkzone',
    'bs_operations',
];

function copyDirClean(src, dst) {
    fs.rmSync(dst, { recursive: true, force: true });
    fs.mkdirSync(path.dirname(dst), { recursive: true });
    fs.cpSync(src, dst, { recursive: true });
}

function patchFile(filePath, label, transform) {
    if (!fs.existsSync(filePath)) throw new Error(`Patch target missing: ${filePath}`);
    const orig = fs.readFileSync(filePath, 'utf8');
    const next = transform(orig);
    if (next === orig) return { label, applied: false, reason: 'already patched or pattern not found' };
    fs.writeFileSync(filePath, next, 'utf8');
    return { label, applied: true };
}

function main() {
    const patches = [];

    // 1. Re-sync updated oxmysql & bs_core into server-data/resources/
    copyDirClean(
        path.join(ROOT, 'packages', 'fsx_oxmysql_sqlite'),
        path.join(SERVER_RES, 'oxmysql')
    );
    copyDirClean(
        path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]', 'bs_core'),
        path.join(SERVER_RES, '[fsx_bs19_bridge]', 'bs_core')
    );

    // 2. Deploy all 10 Wave 2 resources into server-data/resources/[beyond_wave2]/
    const wave2Dir = path.join(SERVER_RES, '[beyond_wave2]');
    fs.mkdirSync(wave2Dir, { recursive: true });
    for (const res of WAVE2_BEYOND) {
        const src = path.join(BS19_BEYOND, res);
        if (!fs.existsSync(src)) throw new Error(`Missing upstream Wave 2 resource: ${src}`);
        copyDirClean(src, path.join(wave2Dir, res));
    }

    // 3. Surgical patches on deployed copy of bs_factions/server/sv_service.lua
    const facServicePath = path.join(wave2Dir, 'bs_factions', 'server', 'sv_service.lua');

    // 3a. Replace MySQL information_schema.COLUMNS lookup with SQLite sqlite_master query
    patches.push(patchFile(
        facServicePath,
        'bs_factions/sv_service.lua -> sqlite_master faction_id discovery',
        content => content.replace(
            /local cols = q\(\[\[SELECT TABLE_NAME FROM information_schema\.COLUMNS[\s\S]*?\]\]\)/,
            `local cols = q([[SELECT name AS TABLE_NAME FROM sqlite_master WHERE type = 'table' AND name LIKE 'bs_faction_%' AND sql LIKE '%faction_id%']])`
        )
    ));

    // 3b. Mirror faction membership into FSX.groups whenever sync(src) runs
    patches.push(patchFile(
        facServicePath,
        'bs_factions/sv_service.lua -> SyncFactionMembership()',
        content => content.replace(
            /(TriggerClientEvent\('bs:factions:sync',src,\{[^\n]+\}\))/,
            `$1\n pcall(function() exports.bs_core:SyncFactionMembership(src, s.id, s.rank == 'owner' and 2 or (s.rank == 'officer' and 1 or 0)) end)`
        )
    ));

    console.log(JSON.stringify({
        ok: true,
        wave2Deployed: WAVE2_BEYOND.length,
        resources: WAVE2_BEYOND,
        patches,
    }, null, 2));
}

main();

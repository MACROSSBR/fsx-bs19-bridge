// SPDX-License-Identifier: Apache-2.0
// Reproducibly deploys Onda 0 bridge resources + Onda 1 BS19 survival resources
// (plus transitive hard deps) into server-data/resources/.
// NEVER mutates upstream/bs19 or upstream/fsx-*.

import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_BEYOND = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]');
const BS19_PROTOS = path.join(ROOT, 'upstream', 'bs19', 'resources', '[prototypes]');
const SERVER_RES = path.join(ROOT, 'server-data', 'resources');

const WAVE1_BEYOND = [
    // Transitive hard dependencies declared by Wave 1 fxmanifest.lua
    'bs_config',
    'bs_interactions',
    'bs_radial',
    'bs_voice',
    'bs_radio',
    // Wave 1 asset packs
    'bs_assets',
    'bs_building_assets',
    'bs_zombiepeds',
    'bs_zombiesfx',
    // Wave 1 gameplay resources
    'bs_world',
    'bs_zombies',
    'nodes',
    'bs_bodily',
    'bs_medical',
    'bs_economy',
    'bs_stash',
    'bs_crafting',
    'bs_building',
    'bs_traders',
    'bs_missions',
    'bs_weapons',
    'bs_skills',
];

const WAVE1_PROTOTYPES = [
    'bs_attachment_prototypes',
    'bs_attachment_set_02',
    'bs_attachment_factory_03',
];

function copyDirClean(src, dst) {
    fs.rmSync(dst, { recursive: true, force: true });
    fs.mkdirSync(path.dirname(dst), { recursive: true });
    fs.cpSync(src, dst, { recursive: true });
}

function patchFile(filePath, label, transform) {
    if (!fs.existsSync(filePath)) {
        throw new Error(`Patch target missing: ${filePath}`);
    }
    const orig = fs.readFileSync(filePath, 'utf8');
    const next = transform(orig);
    if (next === orig) {
        return { label, applied: false, reason: 'already patched or pattern not found' };
    }
    fs.writeFileSync(filePath, next, 'utf8');
    return { label, applied: true };
}

function main() {
    const patches = [];

    // 1. Re-sync Onda 0 bridge resources + oxmysql + schema files
    copyDirClean(
        path.join(ROOT, 'packages', 'fsx_oxmysql_sqlite'),
        path.join(SERVER_RES, 'oxmysql')
    );
    for (const res of ['bs_core', 'bs_inventory', 'bs_vehicles']) {
        copyDirClean(
            path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]', res),
            path.join(SERVER_RES, '[fsx_bs19_bridge]', res)
        );
    }
    for (const file of ['bs19-sqlite-schema.sql', 'bool-columns.json']) {
        fs.copyFileSync(
            path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', file),
            path.join(ROOT, 'server-data', 'data', file)
        );
    }

    // 2. Deploy Wave 1 [beyond] resources into server-data/resources/[beyond_wave1]/
    const wave1Dir = path.join(SERVER_RES, '[beyond_wave1]');
    fs.mkdirSync(wave1Dir, { recursive: true });
    for (const res of WAVE1_BEYOND) {
        const src = path.join(BS19_BEYOND, res);
        if (!fs.existsSync(src)) throw new Error(`Missing upstream resource: ${src}`);
        copyDirClean(src, path.join(wave1Dir, res));
    }

    // 3. Deploy Wave 1 [prototypes] weapon attachment packs
    const protoDir = path.join(SERVER_RES, '[prototypes]');
    fs.mkdirSync(protoDir, { recursive: true });
    for (const res of WAVE1_PROTOTYPES) {
        const src = path.join(BS19_PROTOS, res);
        if (!fs.existsSync(src)) throw new Error(`Missing upstream prototype pack: ${src}`);
        copyDirClean(src, path.join(protoDir, res));
    }

    // 4. Surgical FSX bridge patches on deployed copies ONLY
    // 4a. bs_medical/server/sv_corpse.lua: replace raw bs_inventory_items / bs_inventories SQL cleanup
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_medical', 'server', 'sv_corpse.lua'),
        'bs_medical/sv_corpse.lua -> CleanupCorpseStashes()',
        content => content.replace(
            /exports\.oxmysql:update_async\(\[\[\r?\n\s*DELETE i FROM `bs_inventory_items` i[\s\S]*?owner_id` LIKE 'corpse:%'"\)/,
            `if GetResourceState('bs_inventory') == 'started' then\n            exports.bs_inventory:CleanupCorpseStashes()\n        end`
        )
    ));

    // 4b. bs_medical/server/sv_main.lua: mirror dead/downed state into FSX.session.setState
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_medical', 'server', 'sv_main.lua'),
        'bs_medical/sv_main.lua -> SetSessionDeadState()',
        content => content.replace(
            /local function setDead\(src, value\)\r?\n(\s*Dead\[src\] = value or nil\r?\n\s*DeadAt\[src\] = value and os\.time\(\) or nil\r?\n\s*Player\(src\)\.state:set\('bsDead', value and true or false, true\)\r?\n\s*syncRevivable\(src\))/,
            `local function setDead(src, value)\n$1\n    pcall(function() exports.bs_core:SetSessionDeadState(src, value == true, Down[src] ~= nil) end)`
        )
    ));

    console.log(JSON.stringify({
        ok: true,
        beyondDeployed: WAVE1_BEYOND.length,
        prototypesDeployed: WAVE1_PROTOTYPES.length,
        bridgeSynced: ['oxmysql', 'bs_core', 'bs_inventory', 'bs_vehicles'],
        patches,
    }, null, 2));
}

main();

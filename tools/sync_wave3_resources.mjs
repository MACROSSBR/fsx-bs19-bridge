// SPDX-License-Identifier: Apache-2.0
// Reproducibly deploys Onda 3 BS19 resources (20 active [beyond] + 2 [third-party])
// into server-data/resources/ without mutating upstream/bs19.
//
// Explicitly excluded (4):
//   - bs_multichar  (replaced by fsx_characters + fsx_appearance)
//   - bs_ui         (replaced by fsx_hud + fsx_lib)
//   - bs_esx_bridge (legacy ESX inbound shim)
//   - bs_fpdebug    (dev-only debug tool)

import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_BEYOND = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]');
const BS19_THIRD = path.join(ROOT, 'upstream', 'bs19', 'resources', '[third-party]');
const SERVER_RES = path.join(ROOT, 'server-data', 'resources');

const WAVE3_BEYOND = [
    'bs_admin',
    'bs_guard',
    'bs_k9',
    'bs_events',
    'bs_boosters',
    'bs_scenes',
    'bs_parkour',
    'bs_gadgets',
    'bs_emotes',
    'bs_chat',
    'bs_atlas',
    'bs_cinecam',
    'bs_vip',
    'bs_pass',
    'bs_scoreboard',
    'bs_tutorial',
    'bs_pause',
    'bs_loading',
    'bs_survivor',
    'bs_survivor_link',
];

const THIRD_PARTY = [
    'chadada_apocalypse_cars',
    'nutria_crawl_anims',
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

    // 2. Deploy all 20 active Wave 3 resources into server-data/resources/[beyond_wave3]/
    const wave3Dir = path.join(SERVER_RES, '[beyond_wave3]');
    fs.mkdirSync(wave3Dir, { recursive: true });
    for (const res of WAVE3_BEYOND) {
        const src = path.join(BS19_BEYOND, res);
        if (!fs.existsSync(src)) throw new Error(`Missing upstream Wave 3 resource: ${src}`);
        copyDirClean(src, path.join(wave3Dir, res));
    }

    // 3. Deploy optional third-party packs
    const thirdDir = path.join(SERVER_RES, '[third-party]');
    fs.mkdirSync(thirdDir, { recursive: true });
    for (const res of THIRD_PARTY) {
        const src = path.join(BS19_THIRD, res);
        if (!fs.existsSync(src)) throw new Error(`Missing upstream third-party pack: ${src}`);
        copyDirClean(src, path.join(thirdDir, res));
    }

    // 4. Surgical FSX bridge patches on deployed copies of bs_admin ONLY
    // 4a. bs_admin/server/sv_prefs.lua: information_schema.tables -> sqlite_master
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_admin', 'server', 'sv_prefs.lua'),
        'bs_admin/sv_prefs.lua -> sqlite_master bs_admin_prefs check',
        content => content.replace(
            /"SELECT COUNT\(\*\) AS n FROM information_schema\.tables "\s*\r?\n\s*\.\.\s*"WHERE table_schema = DATABASE\(\) AND table_name = 'bs_admin_prefs'"/,
            `"SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table' AND name = 'bs_admin_prefs'"`
        )
    ));

    // 4b. bs_admin/server/sv_staff.lua: route all bs_users / bs_bans SQL through FSX.moderation
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_admin', 'server', 'sv_staff.lua'),
        'bs_admin/sv_staff.lua -> FSX.moderation (zero bs_users/bs_bans SQL)',
        content => content
            .replace(
                /local function userIdOf\(identifier\)[\s\S]*?return row and tonumber\(row\.id\) or nil\r?\nend/,
                `local function userIdOf(identifier)\n    return identifier\nend`
            )
            .replace(
                /function actions\.ban\(src, args\)[\s\S]*?return \{ ok = true \}\r?\nend/,
                `function actions.ban(src, args)\n    local target = online(args.target)\n    if not target or target == src then return fail(src, 'admin.u.pick_other') end\n    local hours = math.max(0, math.min(24 * 365, math.floor(tonumber(args.hours) or 0)))\n    local reason = tostring(args.reason or ''):gsub('%c', ''):sub(1, 200)\n    if reason == '' then reason = 'Banned by staff' end\n    return exports.bs_core:BanPlayer(src, target, reason, hours)\nend`
            )
            .replace(
                /function actions\.unban\(src, args\)[\s\S]*?return \{ ok = true \}\r?\nend/,
                `function actions.unban(src, args)\n    local id = tostring(args.id or '')\n    if id == '' then return fail(src, 'admin.u.bad_input') end\n    return exports.bs_core:UnbanAccount(src, id, 'admin_unban')\nend`
            )
            .replace(
                /function actions\.bans\(src\)[\s\S]*?return \{ ok = true, bans = rows \}\r?\nend|function actions\.bans\(\)[\s\S]*?return \{ ok = true, bans = rows \}\r?\nend/,
                `function actions.bans(src)\n    local rows = exports.bs_core:ListActiveBans(src) or {}\n    return { ok = true, bans = rows }\nend`
            )
            .replace(
                /local bans = uid and q\('SELECT ' \.\. BAN_COLS \.\. ' FROM `bs_bans` b WHERE b\.`user_id` = \? ORDER BY b\.`id` DESC LIMIT 10', \{ uid \}\) or \{\}\r?\n\s*for _, r in ipairs\(bans\) do r\.active = tonumber\(r\.active\) == 1 end/,
                `local bans = exports.bs_core:ListActiveBans(src) or {}`
            )
            .replace(
                /local active = q\('SELECT COUNT\(\*\) AS `n` FROM `bs_bans` WHERE `expires_at` IS NULL OR `expires_at` > NOW\(\)'\)\[1\]/,
                `local activeList = exports.bs_core:ListActiveBans(src) or {}\n    local active = { n = #activeList }`
            )
    ));

    console.log(JSON.stringify({
        ok: true,
        wave3Deployed: WAVE3_BEYOND.length,
        thirdPartyDeployed: THIRD_PARTY.length,
        excluded: ['bs_multichar', 'bs_ui', 'bs_esx_bridge', 'bs_fpdebug'],
        patches,
    }, null, 2));
}

main();

// SPDX-License-Identifier: Apache-2.0
// Reproducibly deploys Onda 3 BS19 resources (20 active [beyond] + 2 [third-party])
// into server-data/resources/ without mutating upstream/bs19.
//
// Explicitly excluded (3):
//   - bs_multichar  (replaced by fsx_characters + fsx_appearance)
//   - bs_esx_bridge (legacy ESX inbound shim)
//   - bs_fpdebug    (dev-only debug tool)
// Note: bs_ui is deployed in Wave 1 with external-HUD mode so nodes & BS19 menus share i18n/assets while fsx_hud stays active.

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

    // 1. Re-sync updated oxmysql (preserving oxmysql/data/*.sqlite3*) & bs_core into server-data/resources/
    const oxSrc = path.join(ROOT, 'packages', 'fsx_oxmysql_sqlite');
    const oxDst = path.join(SERVER_RES, 'oxmysql');
    fs.mkdirSync(oxDst, { recursive: true });
    fs.copyFileSync(path.join(oxSrc, 'fxmanifest.lua'), path.join(oxDst, 'fxmanifest.lua'));
    for (const sub of ['lib', 'server', 'tests']) {
        const s = path.join(oxSrc, sub);
        if (fs.existsSync(s)) copyDirClean(s, path.join(oxDst, sub));
    }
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

    // 4c. bs_admin/config/config_admin.lua: expand unified F10 vehicle catalog for full server testing
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_admin', 'config', 'config_admin.lua'),
        'bs_admin/config_admin.lua -> expanded 46-vehicle catalog across 7 categories',
        content => content.replace(
            /Admin\.Vehicles = \{[\s\S]*?\r?\n\}\r?\n\r?\n-- Flat model to entry lookup/,
            `Admin.Vehicles = {
    {
        label = 'Off-road & Survival',
        items = {
            { label = 'Sandking',     model = 'sandking'  },
            { label = 'Kamacho',      model = 'kamacho'   },
            { label = 'Rebel',        model = 'rebel'     },
            { label = 'Bodhi',        model = 'bodhi'     },
            { label = 'Mesa (Off-road)', model = 'mesa3'  },
            { label = 'Dubsta 6x6',   model = 'dubsta3'   },
            { label = 'Caracara 4x4', model = 'caracara2' },
            { label = 'Brawler',      model = 'brawler'   },
            { label = 'Riata',        model = 'riata'     },
            { label = 'Blazer ATV',   model = 'blazer'    },
        },
    },
    {
        label = 'Apocalyptic (Chadada Pack)',
        items = {
            { label = 'Bodhi (apoc)',           model = 'bodhi2'      },
            { label = 'Flatbed (apoc)',         model = 'flatbed'     },
            { label = 'Wastelander (apoc)',     model = 'wastelander' },
            { label = 'Dozer / Dloader (apoc)', model = 'dloader'     },
        },
    },
    {
        label = 'Motorcycles & Dirtbikes',
        items = {
            { label = 'Sanchez',  model = 'sanchez'  },
            { label = 'BF400',    model = 'bf400'    },
            { label = 'Manchez',  model = 'manchez'  },
            { label = 'Enduro',   model = 'enduro'   },
            { label = 'Bati 801', model = 'bati'     },
            { label = 'Hakuchou', model = 'hakuchou' },
        },
    },
    {
        label = 'Civilian, Sports & Muscle',
        items = {
            { label = 'Kuruma',         model = 'kuruma'    },
            { label = 'Kuruma (Armored)', model = 'kuruma2' },
            { label = 'Sultan',         model = 'sultan'    },
            { label = 'Elegy RH8',      model = 'elegy'     },
            { label = 'Dominator',      model = 'dominator' },
            { label = 'Duke O\\'Death',  model = 'dukes2'    },
            { label = 'Buffalo S',      model = 'buffalo2'  },
            { label = 'Jester',         model = 'jester'    },
        },
    },
    {
        label = 'SUVs, Vans & Utility',
        items = {
            { label = 'Granger',      model = 'granger'  },
            { label = 'Dubsta',       model = 'dubsta'   },
            { label = 'Patriot',      model = 'patriot'  },
            { label = 'Rumpo Custom', model = 'rumpo3'   },
            { label = 'Burrito',      model = 'burrito3' },
            { label = 'Mule Truck',   model = 'mule'     },
        },
    },
    {
        label = 'Emergency & Military',
        items = {
            { label = 'Insurgent',        model = 'insurgent'  },
            { label = 'Insurgent Pickup', model = 'insurgent2' },
            { label = 'Ambulance',        model = 'ambulance'  },
            { label = 'Police Cruiser',   model = 'police'     },
            { label = 'FIB Granger',      model = 'fbi2'       },
            { label = 'Barracks',         model = 'barracks'   },
            { label = 'Crusader',         model = 'crusader'   },
        },
    },
    {
        label = 'Helicopters & Boats',
        items = {
            { label = 'Buzzard (Unarmed)', model = 'buzzard2' },
            { label = 'Frogger',           model = 'frogger'  },
            { label = 'Maverick',          model = 'maverick' },
            { label = 'Dinghy',            model = 'dinghy'   },
            { label = 'Seashark',          model = 'seashark' },
        },
    },
}

-- Flat model to entry lookup`
        )
    ));

    // 4d. bs_guard/server/sv_core.lua: exempt players while fsx:choosing is active and grant grace on fsx_characters:selected
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_guard', 'server', 'sv_core.lua'),
        'bs_guard/sv_core.lua -> exempt fsx:choosing and grant grace on fsx_characters:selected',
        content => content
            .replace(
                /function G\.inGrace\(src\)\r?\n\s*local j = G\.joinedAt\[src\]\r?\n\s*return j ~= nil and now\(\) - j < \(Guard\.Settings\.joinGraceMs or 20000\)\r?\nend/,
                `local function isChoosing(src)\n    local ok, v = pcall(function()\n        local p = Player(src)\n        return p and p.state and p.state['fsx:choosing'] == true\n    end)\n    return ok and v == true\nend\n\nfunction G.inGrace(src)\n    if isChoosing(src) then return true end\n    local j = G.joinedAt[src]\n    return j ~= nil and now() - j < (Guard.Settings.joinGraceMs or 20000)\nend`
            )
            .replace(
                /if G\.isExempt\(src\) then return false end/,
                `if G.isExempt(src) then return false end\n    if isChoosing(src) then return false end`
            )
            .replace(
                /RegisterNetEvent\('bs:characters:spawned', function\(\)\r?\n\s*local s = source\r?\n\s*G\.joinedAt\[s\] = now\(\)\r?\n\s*G\.Allow\(s, 'teleport', Guard\.Settings\.joinGraceMs or 20000\)\r?\nend\)/,
                `RegisterNetEvent('bs:characters:spawned', function()\n    local s = source\n    G.joinedAt[s] = now()\n    G.Allow(s, 'teleport', Guard.Settings.joinGraceMs or 20000)\nend)\nAddEventHandler('fsx_characters:selected', function(src)\n    local s = tonumber(src)\n    if not s then return end\n    G.joinedAt[s] = now()\n    G.Allow(s, 'teleport', Guard.Settings.joinGraceMs or 20000)\nend)`
            )
    ));

    // 4e. bs_events/config/config_events.lua: map Horde targets to real safezone IDs present in bs_zombies/config/config_zones.lua
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_events', 'config', 'config_events.lua'),
        'bs_events/config_events.lua -> map horde targets to real safezones',
        content => content
            .replace(/target = 'sandy_camp'/, "target = 'military'")
            .replace(/target = 'post_apocalyptic_airbase'/, "target = 'rebels'")
    ));

    // 4f. bs_events/server/sv_events.lua: enable atOk=true on horde and fallback cleanly when safezone ID is missing
    patches.push(patchFile(
        path.join(wave3Dir, 'bs_events', 'server', 'sv_events.lua'),
        'bs_events/sv_events.lua -> horde atOk=true and safezone fallback',
        content => content.replace(
            /EV\.Kinds\.horde = \{\r?\n\s*usesCrates = false,\r?\n\s*start = function\(ev\)\r?\n\s*local cfg = Events\.Horde\r?\n\s*if not cfg\.enabled then return false, 'disabled' end\r?\n\s*if not zombiesUp\(\) then return false, 'bs_zombies is not running' end\r?\n\s*local region = pick\(cfg\.regions\)\r?\n\s*local zone\r?\n\s*for _, z in ipairs\(EV\.SafeZones\(\)\) do if z\.id == region\.target then zone = z end end\r?\n\s*if not zone then return false, 'safe zone ' \.\. tostring\(region\.target\) \.\. ' not found' end\r?\n\r?\n\s*local dx, dy = region\.from\.x - zone\.x, region\.from\.y - zone\.y\r?\n\s*local len = math\.max\(1\.0, math\.sqrt\(dx \* dx \+ dy \* dy\)\)\r?\n\s*local edge = \(zone\.padded or zone\.radius\) \+ \(cfg\.outskirts or 30\.0\)\r?\n\s*ev\.target = \{ x = zone\.x \+ dx \/ len \* edge, y = zone\.y \+ dy \/ len \* edge, z = region\.from\.z \}\r?\n\s*ev\.from = region\.from\r?\n\s*ev\.label = region\.label\r?\n\s*ev\.zoneLabel = zone\.label/,
            `EV.Kinds.horde = {
    usesCrates = false,
    atOk = true,
    start = function(ev, opts)
        local cfg = Events.Horde
        if not cfg.enabled then return false, 'disabled' end
        if not zombiesUp() then return false, 'bs_zombies is not running' end
        local region, zone
        if opts and opts.at then
            local a = math.random() * math.pi * 2
            local fromPos = vector3(opts.at.x + math.cos(a) * 120.0, opts.at.y + math.sin(a) * 120.0, opts.at.z)
            ev.target = { x = opts.at.x, y = opts.at.y, z = opts.at.z }
            ev.from = fromPos
            ev.label = 'loc:ev.admin_pos'
            ev.zoneLabel = 'loc:ev.admin_pos'
            region = { from = fromPos, label = 'loc:ev.admin_pos' }
            zone = { label = 'loc:ev.admin_pos' }
        else
            region = pick(cfg.regions)
            local zones = EV.SafeZones() or {}
            for _, z in ipairs(zones) do if z.id == region.target then zone = z end end
            if not zone then zone = zones[1] end
            if not zone then return false, 'safe zone ' .. tostring(region.target) .. ' not found' end
            local dx, dy = region.from.x - zone.x, region.from.y - zone.y
            local len = math.max(1.0, math.sqrt(dx * dx + dy * dy))
            local edge = (zone.padded or zone.radius) + (cfg.outskirts or 30.0)
            ev.target = { x = zone.x + dx / len * edge, y = zone.y + dy / len * edge, z = region.from.z }
            ev.from = region.from
            ev.label = region.label
            ev.zoneLabel = zone.label
        end`
        )
    ));

    console.log(JSON.stringify({
        ok: true,
        wave3Deployed: WAVE3_BEYOND.length,
        thirdPartyDeployed: THIRD_PARTY.length,
        excluded: ['bs_multichar', 'bs_esx_bridge', 'bs_fpdebug'],
        patches,
    }, null, 2));
}

main();

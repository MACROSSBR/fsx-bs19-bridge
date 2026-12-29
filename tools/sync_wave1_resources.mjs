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
    'bs_ui',
    'bs_interactions',
    'bs_radial',
    'bs_voice',
    'bs_radio',
    'bs_inventory',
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

    // 1. Re-sync Onda 0 bridge resources + oxmysql (preserving oxmysql/data/*.sqlite3*) + schema files
    const oxSrc = path.join(ROOT, 'packages', 'fsx_oxmysql_sqlite');
    const oxDst = path.join(SERVER_RES, 'oxmysql');
    fs.mkdirSync(oxDst, { recursive: true });
    fs.copyFileSync(path.join(oxSrc, 'fxmanifest.lua'), path.join(oxDst, 'fxmanifest.lua'));
    for (const sub of ['lib', 'server', 'tests']) {
        const s = path.join(oxSrc, sub);
        if (fs.existsSync(s)) copyDirClean(s, path.join(oxDst, sub));
    }
    for (const res of ['bs_core', 'bs_vehicles']) {
        copyDirClean(
            path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'resources', '[fsx_bs19_bridge]', res),
            path.join(SERVER_RES, '[fsx_bs19_bridge]', res)
        );
    }
    // Remove superseded FSX inventory shim / item pack so native BS19 bs_inventory is unambiguous.
    for (const stale of ['bs_inventory', 'bs_fsx_items']) {
        fs.rmSync(path.join(SERVER_RES, '[fsx_bs19_bridge]', stale), { recursive: true, force: true });
    }
    const oxDataDir = path.join(oxDst, 'data');
    fs.mkdirSync(oxDataDir, { recursive: true });
    for (const file of ['bs19-sqlite-schema.sql', 'bool-columns.json']) {
        fs.copyFileSync(
            path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'sql', file),
            path.join(oxDataDir, file)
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
    // 4a. bs_medical/server/sv_corpse.lua: replace MySQL multi-table DELETE JOIN with SQLite-safe two-statement delete
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_medical', 'server', 'sv_corpse.lua'),
        'bs_medical/sv_corpse.lua -> SQLite corpse stash cleanup',
        content => content.replace(
            /exports\.oxmysql:update_async\(\[\[\r?\n\s*DELETE i FROM `bs_inventory_items` i[\s\S]*?owner_id` LIKE 'corpse:%'"\)/,
            `exports.oxmysql:update_async("DELETE FROM \`bs_inventory_items\` WHERE \`inventory_id\` IN (SELECT \`id\` FROM \`bs_inventories\` WHERE \`owner_type\` = 'container' AND \`owner_id\` LIKE 'corpse:%')")\n        exports.oxmysql:update_async("DELETE FROM \`bs_inventories\` WHERE \`owner_type\` = 'container' AND \`owner_id\` LIKE 'corpse:%'")`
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

    // 4c. bs_ui/config/config_ui.lua: enable full native BS19 HUD (medical, bodily, infection, XP, stamina, audio)
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_ui', 'config', 'config_ui.lua'),
        'bs_ui/config/config_ui.lua -> native BS19 HUD enabled',
        content => content
            .replace(/hudEnabled(\s*)=\s*false,/, 'hudEnabled$1= true,')
            .replace(/hudProvider(\s*)=\s*'external',/, "hudProvider$1= 'bs19',")
            .replace(/hudProvider(\s*)=\s*'auto',/, "hudProvider$1= 'bs19',")
    ));

    // 4d. bs_zombies/client/cl_execute.lua: sync ground finisher kill to real animation phase
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_zombies', 'client', 'cl_execute.lua'),
        'bs_zombies/client/cl_execute.lua -> sync ground finisher to anim phase',
        content => content.replace(
            /local length = math\.max\(500, math\.min\(3000, Zombies\.TakedownClipMs\(anim\.dict, anim\.clip\)\)\)[\s\S]*?sendKill\(entry\)\r?\n\s*end\r?\n\s*end/,
            `local length = math.max(500, math.min(3000, Zombies.TakedownClipMs(anim.dict, anim.clip)))
    -- Clear lingering melee swing so the stomp starts immediately instead of queueing behind recovery
    if IsPedPerformingMeleeAction(player) then
        ClearPedTasks(player)
        Wait(0)
    end
    if anim.clip:find('on_spot', 1, true) then
        -- The angled clips already strike toward the body; the on-the-spot one needs us to face it
        local zAt, at = GetEntityCoords(entry.ped), GetEntityCoords(player)
        SetEntityHeading(player, GetHeadingFromVector_2d(zAt.x - at.x, zAt.y - at.y))
    end
    TaskPlayAnim(player, anim.dict, anim.clip, 8.0, -8.0, length, 0, 0.0, false, false, false)
    dbg('takedown ground walker %s clip=%s/%s', tostring(entry.id), anim.dict, anim.clip)
    local startWait = GetGameTimer()
    while GetGameTimer() - startWait < 400 and not IsEntityPlayingAnim(player, anim.dict, anim.clip, 3) do
        Wait(0)
        if refused[entry.id] or not canTakedown() then break end
    end
    local hitAt = tonumber(M().stompHitAt) or 0.50
    local started, sent = GetGameTimer(), false
    while GetGameTimer() - started < length + 200 do
        Wait(0)
        if refused[entry.id] or not canTakedown() then break end
        local elapsed = GetGameTimer() - started
        local playing = IsEntityPlayingAnim(player, anim.dict, anim.clip, 3)
        local ph = playing and GetEntityAnimCurrentTime(player, anim.dict, anim.clip) or (elapsed / length)
        if not sent and (ph >= hitAt or (not playing and elapsed >= 300)) then
            sent = true
            if DoesEntityExist(entry.ped) then
                TriggerEvent('bs:z:localImpact', entry.id, true, true, GetPedBoneCoords(entry.ped, 31086, 0.0, 0.0, 0.0), entry.ped)
            end
            if Zombies.Growl then Zombies.Growl(entry, 'death'); entry.deathGrowled = true end
            sendKill(entry)
        end
        if not playing and sent then break end
    end`
        )
    ));

    // 4e. bs_zombies/client/cl_shove.lua: sync crawler stomp kill to real animation phase
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_zombies', 'client', 'cl_shove.lua'),
        'bs_zombies/client/cl_shove.lua -> sync crawler stomp to anim phase',
        content => content.replace(
            /local length = math\.max\(500, math\.min\(3000, ms\)\)[\s\S]*?if not DoesEntityExist\(entry\.ped\) or entry\.dying or IsEntityDead\(PlayerPedId\(\)\) then return end\r?\n\s*end/,
            `local length = math.max(500, math.min(3000, ms))
    -- Clear lingering melee swing so the stomp starts immediately instead of queueing behind recovery
    if IsPedPerformingMeleeAction(player) then
        ClearPedTasks(player)
        Wait(0)
    end
    if anim.clip:find('on_spot', 1, true) then
        local zAt, at = GetEntityCoords(entry.ped), GetEntityCoords(player)
        SetEntityHeading(player, GetHeadingFromVector_2d(zAt.x - at.x, zAt.y - at.y))
    end
    TaskPlayAnim(player, anim.dict, anim.clip, 8.0, -8.0, length, 0, 0.0, false, false, false)
    dbg('stomp walker %s clip=%s/%s', tostring(entry.id), anim.dict, anim.clip)
    local startWait = GetGameTimer()
    while GetGameTimer() - startWait < 400 and not IsEntityPlayingAnim(player, anim.dict, anim.clip, 3) do
        Wait(0)
        if not DoesEntityExist(entry.ped) or entry.dying or IsEntityDead(PlayerPedId()) then return end
    end
    local hitAt = tonumber(cfg.stompHitAt) or 0.50
    local t0 = GetGameTimer()
    while GetGameTimer() - t0 < length do
        Wait(0)
        if not DoesEntityExist(entry.ped) or entry.dying or IsEntityDead(PlayerPedId()) then return end
        local elapsed = GetGameTimer() - t0
        local playing = IsEntityPlayingAnim(player, anim.dict, anim.clip, 3)
        local ph = playing and GetEntityAnimCurrentTime(player, anim.dict, anim.clip) or (elapsed / length)
        if ph >= hitAt or (not playing and elapsed >= 300) then break end
    end`
        )
    ));

    // 4f. bs_inventory/server/sv_trade.lua: route all trade cash validation & settlement through FSX Core (exports.bs_core)
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_inventory', 'server', 'sv_trade.lua'),
        'bs_inventory/sv_trade.lua -> FSX.money authoritative cash (zero bs_characters.cash SQL)',
        content => content
            .replace(
                /pb = \{ charId = s\.charB, accounts = \{ cash = tonumber\(MySQL\.scalar\.await\('SELECT cash FROM bs_characters WHERE id = \?', \{ s\.charB \}\)\) or 0 \} \}/,
                `pb = { charId = s.charB, accounts = { cash = 0 } }`
            )
            .replace(
                /local cashA = pa\.accounts and tonumber\(pa\.accounts\.cash\) or 0\r?\n\s*local cashB = pb\.accounts and tonumber\(pb\.accounts\.cash\) or 0/,
                `local liveB = not isLink(s.b)\n    local cashA = tonumber(exports.bs_core:GetMoney(s.a, 'cash')) or 0\n    local cashB = liveB and (tonumber(exports.bs_core:GetMoney(s.b, 'cash')) or 0) or 0`
            )
            .replace(
                /local balances = MySQL\.query\.await\('SELECT id, cash FROM bs_characters WHERE id IN \(\?, \?\)',\s*\r?\n\s*\{ s\.charA, s\.charB \}\)\r?\n\s*if type\(balances\) ~= 'table' or #balances ~= 2 then return fail\('characters missing'\) end\r?\n\s*local dbCash = \{\}\r?\n\s*for _, r in ipairs\(balances\) do dbCash\[r\.id\] = tonumber\(r\.cash\) or 0 end\r?\n\s*if \(dbCash\[s\.charA\] or 0\) < s\.cash\[s\.a\] or \(dbCash\[s\.charB\] or 0\) < s\.cash\[s\.b\] then\r?\n\s*return fail\('not enough cash in db'\)\r?\n\s*end/,
                `-- Cash authority lives in FSX Core (anti-duping durable ledger); re-check live balances right before commit.\n        cashA = tonumber(exports.bs_core:GetMoney(s.a, 'cash')) or 0\n        cashB = liveB and (tonumber(exports.bs_core:GetMoney(s.b, 'cash')) or 0) or 0\n        if cashA < s.cash[s.a] or cashB < s.cash[s.b] then\n            return fail('not enough cash in fsx core')\n        end`
            )
            .replace(
                /if s\.cash\[s\.a\] > 0 or s\.cash\[s\.b\] > 0 then\r?\n\s*local nextA = cashA - s\.cash\[s\.a\] \+ s\.cash\[s\.b\]\r?\n\s*local nextB = cashB - s\.cash\[s\.b\] \+ s\.cash\[s\.a\]\r?\n\s*if nextA < 0 or nextB < 0 then return fail\('negative cash'\) end\r?\n\s*queries\[#queries \+ 1\] = \{ query = 'UPDATE bs_characters SET cash = \? WHERE id = \?', values = \{ nextA, s\.charA \} \}\r?\n\s*queries\[#queries \+ 1\] = \{ query = 'UPDATE bs_characters SET cash = \? WHERE id = \?', values = \{ nextB, s\.charB \} \}\r?\n\s*end/,
                `-- Cash transfers are settled via FSX.money below; SQLite transaction only atomically swaps item ownership.\n        if not liveB and s.cash[s.b] > 0 then return fail('offline companion cash trade disabled') end`
            )
            .replace(
                /if not MySQL\.transaction\.await\(queries\) then return fail\('transaction rolled back'\) end/,
                `if #queries > 0 and not MySQL.transaction.await(queries) then return fail('transaction rolled back') end`
            )
            .replace(
                /local liveB = not isLink\(s\.b\)\r?\n\s*if s\.cash\[s\.a\] > 0 then\r?\n\s*exports\.bs_core:RemoveMoney\(s\.a, 'cash', s\.cash\[s\.a\], 'player trade'\)\r?\n\s*if liveB then exports\.bs_core:AddMoney\(s\.b, 'cash', s\.cash\[s\.a\], 'player trade'\) end\r?\n\s*end\r?\n\s*if s\.cash\[s\.b\] > 0 then\r?\n\s*if liveB then exports\.bs_core:RemoveMoney\(s\.b, 'cash', s\.cash\[s\.b\], 'player trade'\) end\r?\n\s*exports\.bs_core:AddMoney\(s\.a, 'cash', s\.cash\[s\.b\], 'player trade'\)\r?\n\s*end/,
                `if s.cash[s.a] > 0 then\n        if exports.bs_core:RemoveMoney(s.a, 'cash', s.cash[s.a], 'player trade') and liveB then\n            exports.bs_core:AddMoney(s.b, 'cash', s.cash[s.a], 'player trade')\n        end\n    end\n    if s.cash[s.b] > 0 and liveB then\n        if exports.bs_core:RemoveMoney(s.b, 'cash', s.cash[s.b], 'player trade') then\n            exports.bs_core:AddMoney(s.a, 'cash', s.cash[s.b], 'player trade')\n        end\n    end`
            )
    ));

    // 4g. bs_zombies/server/sv_director.lua: allow zhorde to trigger near invoking admin or first online player if outside Zones.Spawn
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_zombies', 'server', 'sv_director.lua'),
        'bs_zombies/sv_director.lua -> zhorde fallback to player position',
        content => content.replace(
            /RegisterCommand\('zhorde', function\(src, args\)\r?\n\s*if src ~= 0 and not IsPlayerAceAllowed\(src, 'bs\.admin'\) then return end\r?\n\r?\n\s*local zoneId = args\[1\]\r?\n\s*for _, zone in ipairs\(Zones\.Spawn or \{\}\) do\r?\n\s*if not zoneId or zone\.id == zoneId then\r?\n\s*local players = playersInZone\(zone\)\r?\n\s*if #players > 0 then return startHorde\(zone, players\) end\r?\n\s*end\r?\n\s*end\r?\n\s*print\('\^3\[BS ZOMBIES\]\^7 nobody is standing in that zone'\)\r?\nend, false\)/,
            `RegisterCommand('zhorde', function(src, args)
    if src ~= 0 and not IsPlayerAceAllowed(src, 'bs.admin') then return end

    local zoneId = args[1]
    for _, zone in ipairs(Zones.Spawn or {}) do
        if not zoneId or zone.id == zoneId then
            local players = playersInZone(zone)
            if #players > 0 then return startHorde(zone, players) end
        end
    end
    -- Fallback for admin panel / players outside configured Zones.Spawn: trigger around target player
    local target = (src ~= 0 and GetPlayerPed(src) ~= 0) and src or nil
    if not target then
        for _, id in ipairs(GetPlayers()) do
            local p = tonumber(id)
            if p and GetPlayerPed(p) ~= 0 then target = p break end
        end
    end
    if target then
        local at = GetEntityCoords(GetPlayerPed(target))
        local synthetic = { id = 'admin_horde', label = 'Admin Horde', coords = at, radius = 300.0, difficulty = 1.0 }
        return startHorde(synthetic, { { src = target, coords = at } })
    end
    print('^3[BS ZOMBIES]^7 nobody is online to trigger a horde')
end, false)`
        )
    ));

    // 4h. bs_building/server/sv_store.lua: parse SQLite ISO DATETIME strings as unix seconds (ms fallback preserved)
    patches.push(patchFile(
        path.join(wave1Dir, 'bs_building', 'server', 'sv_store.lua'),
        'bs_building/sv_store.lua -> parseSqlTime for placed_at and last_visit',
        content => content
            .replace(
                /function Store\.fromRow\(row\)\r?\n\s*return \{\r?\n\s*id = tonumber\(row\.id\), piece = row\.piece, fac = row\.faction_id, owner = tonumber\(row\.owner_char\),\r?\n\s*x = tonumber\(row\.x\), y = tonumber\(row\.y\), z = tonumber\(row\.z\), h = tonumber\(row\.h\) or 0\.0,\r?\n\s*health = tonumber\(row\.health\) or 100, built = row\.built == true or tonumber\(row\.built\) == 1,\r?\n\s*dep = decode\(row\.deposited\), code = row\.code, data = decode\(row\.data\),\r?\n\s*-- oxmysql hands DATETIME back as ms\r?\n\s*placedAt = math\.floor\(\(tonumber\(row\.placed_at\) or \(os\.time\(\) \* 1000\)\) \/ 1000\),\r?\n\s*\}\r?\nend/,
                `local function parseSqlTime(v)
    local n = tonumber(v)
    if n then return math.floor(n / 1000) end
    if type(v) == 'string' then
        local y, mo, d, h, mi, s = v:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)[ T](%d%d):(%d%d):(%d%d)')
        if y then
            return os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
                             hour = tonumber(h), min = tonumber(mi), sec = tonumber(s) })
        end
    end
    return os.time()
end

function Store.fromRow(row)
    return {
        id = tonumber(row.id), piece = row.piece, fac = row.faction_id, owner = tonumber(row.owner_char),
        x = tonumber(row.x), y = tonumber(row.y), z = tonumber(row.z), h = tonumber(row.h) or 0.0,
        health = tonumber(row.health) or 100, built = row.built == true or tonumber(row.built) == 1,
        dep = decode(row.deposited), code = row.code, data = decode(row.data),
        placedAt = parseSqlTime(row.placed_at),
    }
end`
            )
            .replace(
                /Store\.bases\[row\.faction_id\] = math\.floor\(\(tonumber\(row\.last_visit\) or os\.time\(\) \* 1000\) \/ 1000\)/,
                `Store.bases[row.faction_id] = parseSqlTime(row.last_visit)`
            )
    ));

    console.log(JSON.stringify({
        ok: true,
        beyondDeployed: WAVE1_BEYOND.length,
        prototypesDeployed: WAVE1_PROTOTYPES.length,
        bridgeSynced: ['oxmysql', 'bs_core', 'bs_vehicles'],
        patches,
    }, null, 2));
}

main();

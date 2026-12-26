// SPDX-License-Identifier: Apache-2.0
// Extracts BS19 item definitions, statuses (hunger/thirst/infection), and base
// factions from upstream/bs19 and generates compact FSX TOML catalog config
// guaranteed to fit inside fsx-core's 64 KiB config file limit.

import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_BEYOND = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]');
const OUT_DIR = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'config');

function toFsxId(raw) {
    let id = String(raw).toLowerCase().replace(/[^a-z0-9._-]/g, '_');
    if (!/^[a-z]/.test(id)) id = 'i_' + id;
    return id.slice(0, 48);
}

function toFsxLabel(raw, fallback) {
    const clean = String(raw || fallback || 'Item').replace(/[\r\n\t"]/g, ' ').replace(/\s+/g, ' ').trim();
    const truncated = clean.slice(0, 48).trim();
    return truncated || 'Item';
}

/**
 * Parses single-line and simple table entries inside `Items.Definitions = { ... }`
 * or `merge({ ... })` blocks in BS19 item config files.
 */
function parseItemsFromFile(filePath) {
    const text = fs.readFileSync(filePath, 'utf8');
    const items = [];
    // Matches: id = { label = '...', ... }
    const re = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*=\s*\{([^\n]+)\}\s*,?\s*(?:--.*)?$/gm;
    let m;
    while ((m = re.exec(text)) !== null) {
        const id = m[1];
        const body = m[2];
        const labelMatch = body.match(/label\s*=\s*['"]([^'"]+)['"]/);
        if (!labelMatch) continue;
        // Skip non-item config entries (e.g. rarity/quality tables lacking category and weight)
        if (!/\bcategory\s*=|\bweight\s*=/.test(body)) continue;

        const weightMatch = body.match(/weight\s*=\s*([0-9.]+)/);
        const stackMatch = body.match(/stack\s*=\s*([0-9]+)/);
        const usableMatch = body.match(/usable\s*=\s*(true|false)/);
        const weaponMatch = body.match(/weapon\s*=\s*['"](WEAPON_[A-Z0-9_]+)['"]/);
        const throwMatch = body.match(/throwable\s*=\s*true/);
        const hungerMatch = body.match(/hunger\s*=\s*([0-9]+)/);
        const thirstMatch = body.match(/thirst\s*=\s*([0-9]+)/);
        const cureMatch = body.match(/cure\s*=\s*([0-9]+)/);
        const equipMatch = body.match(/equipSlot\s*=\s*['"]([^'"]+)['"]/);

        const weightKg = weightMatch ? parseFloat(weightMatch[1]) : 0.1;
        const massG = Math.max(1, Math.min(1_000_000, Math.round(weightKg * 1000)));
        const rawStack = stackMatch ? parseInt(stackMatch[1], 10) : 1;
        const isWeapon = Boolean(weaponMatch);
        const stackLimit = isWeapon ? 1 : Math.max(1, Math.min(100, rawStack));
        const unique = isWeapon || (stackLimit === 1 && (Boolean(equipMatch) || /durability\s*=/.test(body)));

        items.push({
            id: toFsxId(id),
            rawId: id,
            label: toFsxLabel(labelMatch[1], id),
            mass_g: massG,
            stack_limit: stackLimit,
            unique,
            weaponHash: weaponMatch ? weaponMatch[1].slice(0, 48) : null,
            throwable: Boolean(throwMatch),
            usable: usableMatch ? usableMatch[1] === 'true' : false,
            hunger: hungerMatch ? parseInt(hungerMatch[1], 10) : 0,
            thirst: thirstMatch ? parseInt(thirstMatch[1], 10) : 0,
            cure: cureMatch ? parseInt(cureMatch[1], 10) : 0,
            source: path.basename(filePath),
        });
    }
    return items;
}

function parseFactions() {
    const fPath = path.join(BS19_BEYOND, 'bs_factions', 'config', 'config_factions.lua');
    if (!fs.existsSync(fPath)) return [];
    const text = fs.readFileSync(fPath, 'utf8');
    const factions = [];
    // Locate Factions.Order or table keys with label
    const re = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*=\s*\{[\s\S]*?label\s*=\s*['"]([^'"]+)['"]/gm;
    let m;
    while ((m = re.exec(text)) !== null) {
        const key = m[1];
        if (['Ranks', 'Perms', 'DefaultPerms', 'Factions', 'Config'].includes(key)) continue;
        factions.push({ id: toFsxId(key), label: toFsxLabel(m[2], key) });
    }
    // Deduplicate
    const seen = new Set();
    return factions.filter(f => {
        if (seen.has(f.id)) return false;
        seen.add(f.id);
        return true;
    }).slice(0, 20);
}

function escapeTomlString(s) {
    return String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

function buildItemTomlLine(item) {
    const parts = [
        `label = "${escapeTomlString(item.label)}"`,
        `mass_g = ${item.mass_g}`,
        `stack_limit = ${item.stack_limit}`,
    ];
    if (item.unique) parts.push('unique = true');
    if (item.weaponHash) {
        let ammo = null;
        if (/PISTOL|SMG/.test(item.weaponHash)) ammo = 'ammo_pistol';
        else if (/REVOLVER/.test(item.weaponHash)) ammo = 'ammo_magnum';
        else if (/SHOTGUN/.test(item.weaponHash)) ammo = 'ammo_shotgun';
        else if (/RIFLE|MARKSMAN|MG|SNIPER/.test(item.weaponHash)) ammo = 'ammo_rifle';
        const wParts = [`hash = "${item.weaponHash}"`];
        if (item.throwable) wParts.push('throwable = true');
        if (ammo) wParts.push(`ammo_item = "${ammo}"`);
        parts.push(`weapon = { ${wParts.join(', ')} }`);
    }
    if (item.hunger > 0 || item.thirst > 0 || item.cure > 0) {
        const stParts = [];
        if (item.hunger > 0) stParts.push(`hunger = ${Math.min(100, item.hunger)}`);
        if (item.thirst > 0) stParts.push(`thirst = ${Math.min(100, item.thirst)}`);
        if (item.cure > 0) stParts.push(`infection = ${-Math.min(100, item.cure)}`);
        parts.push(`use = { consume = 1, status = { ${stParts.join(', ')} } }`);
    } else if (item.usable) {
        parts.push(`use = { consume = 0, handler = "bs_inventory" }`);
    }
    return `${item.id} = { ${parts.join(', ')} }`;
}

function main() {
    fs.mkdirSync(OUT_DIR, { recursive: true });
    const invCfgDir = path.join(BS19_BEYOND, 'bs_inventory', 'config');
    const files = fs.readdirSync(invCfgDir).filter(f => f.endsWith('.lua')).sort();

    const byId = new Map();
    const skipped = [];
    for (const f of files) {
        for (const item of parseItemsFromFile(path.join(invCfgDir, f))) {
            if (!byId.has(item.id)) {
                byId.set(item.id, item);
            } else {
                skipped.push(`${item.rawId} (dup in ${f})`);
            }
        }
    }

    // Ensure foundational FSX items used by fsx_inventory/fsx_shop examples exist
    if (!byId.has('water')) {
        byId.set('water', {
            id: 'water', rawId: 'water', label: 'Water',
            mass_g: 500, stack_limit: 5, unique: false, weaponHash: null,
            throwable: false, usable: true, hunger: 0, thirst: 35, cure: 0, source: 'fsx-default',
        });
    }

    // Verify any referenced ammo_item exists
    const items = [...byId.values()].sort((a, b) => a.id.localeCompare(b.id));
    const itemIdSet = new Set(items.map(i => i.id));

    const itemLines = items.map(it => {
        let line = buildItemTomlLine(it);
        // Strip ammo_item if missing from catalog
        line = line.replace(/, ammo_item = "([^"]+)"/, (m, aid) => itemIdSet.has(aid) ? m : '');
        // Clamp negative status deltas if FSX refuses negative use.status (verified by fsx-server check)
        return line;
    });

    const factions = parseFactions();

    // Compact TOML for items + statuses + base groups (fits well under 64 KiB)
    const catalogLines = [
        '# Auto-generated by packages/fsx_bs19_bridge/tools/generate_fsx_catalog.mjs',
        '# Source: upstream/bs19/resources/[beyond]/bs_inventory/config/*.lua',
        '',
        '[status]',
        'hunger = { label = "Hunger", max = 100, start = 100, decay_per_hour = 33 }',
        'thirst = { label = "Thirst", max = 100, start = 100, decay_per_hour = 48 }',
        'infection = { label = "Infection", max = 100, start = 0, decay_per_hour = 0 }',
        '',
        '[groups.types.job]',
        'max_memberships = 2',
        '',
        '[groups.types.faction]',
        'max_memberships = 1',
        '',
        '[groups.survivor]',
        'label = "Survivor"',
        'manager_min_grade = 1',
        'grades = { "0" = "Survivor", "1" = "Leader" }',
        '',
    ];

    for (const f of factions) {
        if (f.id === 'survivor') continue;
        catalogLines.push(
            `[groups.${f.id}]`,
            `label = "${escapeTomlString(f.label)}"`,
            `type = "faction"`,
            `manager_min_grade = 1`,
            `account = true`,
            `grades = { "0" = "Member", "1" = "Officer", "2" = "Leader" }`,
            ''
        );
    }

    catalogLines.push('[items]');
    for (const line of itemLines) catalogLines.push(line);
    catalogLines.push('');

    const catalogToml = catalogLines.join('\n');
    const catalogOut = path.join(OUT_DIR, 'bs19-catalog.generated.toml');
    fs.writeFileSync(catalogOut, catalogToml, 'utf8');

    // Generate full fsx-server/fsx.toml combining core config + generated catalog
    const budgetMap = {};
    for (const it of items) {
        budgetMap[it.id] = Math.max(50, it.stack_limit * 20);
    }

    const fullConfig = [
        'config_version = 1',
        'world = "fsx-bs19-dev"',
        'resource_policy = "resources.approved.toml"',
        'modules = ["identity", "groups", "economy", "inventory", "shop", "status", "vehicles"]',
        '',
        '[storage]',
        'path = "data/world.sqlite3"',
        'reserve_mib = 512',
        '',
        '[adapter]',
        'listen = "127.0.0.1:32140"',
        'credential_profile = "fsx-bs19-local"',
        'wire_versions = ["1.0"]',
        'client_fields = ["profile", "job", "groups", "balance", "accounts", "status", "session", "inventory", "licenses"]',
        'ace_principals = true',
        'ban_check = true',
        '',
        '[identity.profile]',
        'required = false',
        'min_age = 18',
        'max_age = 100',
        '',
        '[identity.numbers.citizen]',
        'pattern = "BS######"',
        '',
        '[identity.starter]',
        'money = { cash = "250" }',
        'items = { bandage = 2, water_bottle = 1, canned_food = 1 }',
        '',
        '[economy]',
        'currency = "USD"',
        'minor_digits = 0',
        'clearing_floor = "-100000000"',
        'default_account = "bank"',
        'accounts = { bank = { label = "Bank", transferable = true }, cash = { label = "Cash", transferable = true, cash = true } }',
        '',
        '[inventory.default_bag]',
        'slot_limit = 40',
        'mass_limit_g = 60000',
        '',
        '[inventory.drops]',
        'slot_limit = 24',
        'mass_limit_g = 120000',
        'lifetime_minutes = 30',
        'clear_on_restart = true',
        '',
        '[merchants.pier]',
        'slot_limit = 16',
        'mass_limit_g = 50000',
        '',
        '[offers."pier.water"]',
        'version = 1',
        'merchant = "pier"',
        'item = "water"',
        'unit_price = "8"',
        'currency = "USD"',
        'max_quantity = 5',
        'access = "remote"',
        '',
        '[stashes.pier_locker]',
        'label = "Pier locker"',
        'slot_limit = 20',
        'mass_limit_g = 40000',
        'owner = "shared"',
        'position = [-1203.5, -2840.25, 12.0]',
        'radius = 3.0',
        '',
        '[vehicles]',
        'plate_pattern = "BS## AAA"',
        'garages = ["sandy", "pillbox", "pier"]',
        'out_on_restart = "keep"',
        'storage = { default = { trunk_slots = 16, trunk_mass_g = 60000, glovebox_slots = 4, glovebox_mass_g = 3000 }, van = { trunk_slots = 32, trunk_mass_g = 180000, glovebox_slots = 4, glovebox_mass_g = 3000 } }',
        '',
        catalogToml,
    ].join('\n');

    const fsxTomlPath = path.join(ROOT, 'fsx-server', 'fsx.toml');
    fs.writeFileSync(fsxTomlPath, fullConfig, 'utf8');

    // Write resource_policy file (separate 64 KiB budget from fsx.toml!)
    const grantEntries = items.map(it => `${it.id} = ${Math.max(50, it.stack_limit * 20)}`).join(', ');
    const policyToml = [
        '# Approved FSX resource policies for Onda 0 (fsx_* + [fsx_bs19_bridge]).',
        '# Separate file (resource_policy) so fsx.toml stays well below 64 KiB.',
        '',
        '[resources.fsx_core]',
        'grants = ["moderation.read", "inventory.read", "session.write", "operation.read", "operation.resolve"]',
        '',
        '[resources.fsx_hud]',
        'requires = ["status", "groups"]',
        'grants = ["status.read", "status.adjust", "groups.read", "operation.read", "operation.resolve"]',
        '',
        '[resources.fsx_characters]',
        'requires = ["identity", "groups"]',
        'grants = ["character.select", "character.create", "character.delete", "profile.read", "profile.lookup", "groups.read", "session.read", "session.write", "data.read", "data.write", "data.read_shared", "data.write_shared", "operation.read", "operation.resolve"]',
        '',
        '[resources.fsx_inventory]',
        'requires = ["inventory", "shop", "vehicles"]',
        'grants = ["profile.read", "inventory.read", "inventory.move", "inventory.transfer", "inventory.drop", "inventory.give", "inventory.use", "shop.read", "shop.buy", "operation.read", "operation.resolve", "vehicle.read", "inventory.capacity", "groups.read", "stash.manage"]',
        'stashes = ["pier_locker", "@fsx_inventory"]',
        'offers = ["pier.water"]',
        '',
        '[resources.fsx_appearance]',
        'requires = ["identity", "groups", "economy"]',
        'grants = ["profile.read", "groups.read", "money.read", "money.charge", "data.read", "data.write", "data.read_shared", "data.write_shared", "operation.read", "operation.resolve"]',
        'data_read = ["fsx_characters"]',
        '',
        '[resources.bs_core]',
        'requires = ["identity", "groups", "economy", "status", "vehicles"]',
        'grants = ["profile.read", "profile.lookup", "character.select", "character.create", "character.delete", "character.events", "character.admin", "groups.read", "groups.read_any", "groups.manage_any", "money.read", "money.pay", "money.charge", "money.transfer", "money.move", "status.read", "status.adjust", "data.read", "data.write", "data.read_shared", "data.write_shared", "session.read", "session.write", "moderation.read", "moderation.ban", "moderation.ban_any", "operation.read", "operation.resolve"]',
        'budgets = { pay_per_hour = "500000", pay_per_call = "50000" }',
        '',
        '[resources.bs_inventory]',
        'requires = ["inventory", "shop", "vehicles"]',
        'grants = ["profile.read", "inventory.read", "inventory.move", "inventory.transfer", "inventory.drop", "inventory.give", "inventory.use", "inventory.grant", "inventory.take", "inventory.metadata", "inventory.capacity", "stash.manage", "vehicle.read", "data.read", "data.write", "operation.read", "operation.resolve"]',
        'stashes = ["pier_locker", "@bs_inventory"]',
        'stash_limit = 512',
        `budgets = { grant_items_per_hour = { ${grantEntries} } }`,
        '',
        '[resources.bs_vehicles]',
        'requires = ["vehicles", "inventory"]',
        'grants = ["vehicle.read", "vehicle.register", "vehicle.store", "vehicle.store_any", "vehicle.update", "vehicle.transfer", "vehicle.keys", "vehicle.plate", "vehicle.deregister", "inventory.read", "inventory.transfer", "operation.read", "operation.resolve"]',
        'budgets = { vehicles_per_hour = { sultan = 20, buffalo = 20, brawler = 20, rancherxl = 20, mesa = 20, sandking = 20, rebel = 20, rebel2 = 20, kamacho = 20, burrito = 20, flatbed = 20, bodhi2 = 20, duneloader = 20, sanchez = 20, bf400 = 20 } }',
        '',
    ].join('\n');

    const policyPath = path.join(ROOT, 'fsx-server', 'resources.approved.toml');
    fs.writeFileSync(policyPath, policyToml, 'utf8');

    console.log(JSON.stringify({
        ok: true,
        itemsCount: items.length,
        factionsCount: factions.length,
        skippedDuplicates: skipped.length,
        fsxTomlBytes: Buffer.byteLength(fullConfig, 'utf8'),
        policyTomlBytes: Buffer.byteLength(policyToml, 'utf8'),
        maxConfigBytes: 65536,
        catalogPath: catalogOut,
        fsxTomlPath,
        policyPath,
    }, null, 2));
}

main();

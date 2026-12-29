// SPDX-License-Identifier: Apache-2.0
// Generates server-data/resources/[fsx_bs19_bridge]/bs_fsx_items/ — an official
// FSX `fsx_items` pack providing BS19 item icons (PNG), categories, rarities,
// descriptions, and eating/drinking/medical/drug use animations for fsx_inventory.
//
// Keeps third-party PNGs out of Git-tracked packages/ while remaining 100%
// reproducible from upstream/bs19 (which is never modified).

import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(import.meta.dirname, '../../..');
const BS19_UI_IMG = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]', 'bs_ui', 'html', 'img');
const BS19_ICONS_JS = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]', 'bs_ui', 'html', 'js', 'icons.js');
const BS19_INV_CFG = path.join(ROOT, 'upstream', 'bs19', 'resources', '[beyond]', 'bs_inventory', 'config');
const CATALOG_TOML = path.join(ROOT, 'packages', 'fsx_bs19_bridge', 'config', 'bs19-catalog.generated.toml');
const OUT_DIR = path.join(ROOT, 'server-data', 'resources', '[fsx_bs19_bridge]', 'bs_fsx_items');
const OUT_IMG_DIR = path.join(OUT_DIR, 'images');

const IMG_SEARCH_DIRS = [
    'xanderp/items',
    'items',
    'xanderp/weapons',
    'weapons',
    'custom_attachments',
    'xanderp/clothing',
];

function toFsxId(raw) {
    let id = String(raw).toLowerCase().replace(/[^a-z0-9._-]/g, '_');
    if (!/^[a-z]/.test(id)) id = 'i_' + id;
    return id.slice(0, 48);
}

function luaQuote(str) {
    return "'" + String(str).replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/[\r\n]/g, ' ') + "'";
}

/** Parse item IDs declared in packages/fsx_bs19_bridge/config/bs19-catalog.generated.toml */
function parseCatalogItemIds() {
    const text = fs.readFileSync(CATALOG_TOML, 'utf8');
    const items = [];
    const re = /^([a-z][a-z0-9._-]*)\s*=\s*\{([^}]+)\}/gm;
    let inItems = false;
    for (const line of text.split(/\r?\n/)) {
        const trimmed = line.trim();
        if (trimmed.startsWith('[')) {
            inItems = trimmed === '[items]';
            continue;
        }
        if (!inItems) continue;
        const m = trimmed.match(/^([a-z][a-z0-9._-]*)\s*=\s*\{([\s\S]*)\}$/);
        if (!m) continue;
        const id = m[1];
        const body = m[2];
        const labelM = body.match(/label\s*=\s*"([^"]*)"/);
        const usable = /\buse\s*=\s*\{/.test(body);
        const isWeapon = /\bweapon\s*=\s*\{/.test(body);
        const hungerM = body.match(/\bhunger\s*=\s*(-?\d+)/);
        const thirstM = body.match(/\bthirst\s*=\s*(-?\d+)/);
        const cureM = body.match(/\binfection\s*=\s*(-?\d+)/);
        items.push({
            id,
            label: labelM ? labelM[1] : id,
            usable,
            isWeapon,
            hunger: hungerM ? parseInt(hungerM[1], 10) : 0,
            thirst: thirstM ? parseInt(thirstM[1], 10) : 0,
            cure: cureM ? -parseInt(cureM[1], 10) : 0,
        });
    }
    return items;
}

/** Parse BS19 metadata (category, value, heal, cure, equipSlot, etc.) from upstream config_items*.lua */
function parseBs19ItemMeta() {
    const map = new Map();
    const files = fs.readdirSync(BS19_INV_CFG)
        .filter(f => f.startsWith('config_items') && f.endsWith('.lua'));
    for (const f of files) {
        const text = fs.readFileSync(path.join(BS19_INV_CFG, f), 'utf8');
        const re = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*=\s*\{([^\n]+)\}\s*,?\s*(?:--.*)?$/gm;
        let m;
        while ((m = re.exec(text)) !== null) {
            const rawId = m[1];
            const body = m[2];
            if (!/\bcategory\s*=|\bweight\s*=/.test(body)) continue;
            const catM = body.match(/\bcategory\s*=\s*['"]([^'"]+)['"]/);
            const valM = body.match(/\bvalue\s*=\s*([0-9]+)/);
            const healM = body.match(/\bheal\s*=\s*([0-9]+)/);
            const hungerM = body.match(/\bhunger\s*=\s*([0-9]+)/);
            const thirstM = body.match(/\bthirst\s*=\s*([0-9]+)/);
            const cureM = body.match(/\bcure\s*=\s*([0-9]+)/);
            const usableM = body.match(/\busable\s*=\s*(true|false)/);
            const weaponM = body.match(/\bweapon\s*=\s*['"](WEAPON_[A-Z0-9_]+)['"]/);
            const attM = body.match(/\battachment\s*=\s*['"]([^'"]+)['"]/);
            const id = toFsxId(rawId);
            map.set(id, {
                rawId,
                category: catM ? catM[1].toLowerCase() : null,
                value: valM ? parseInt(valM[1], 10) : 0,
                heal: healM ? parseInt(healM[1], 10) : 0,
                hunger: hungerM ? parseInt(hungerM[1], 10) : 0,
                thirst: thirstM ? parseInt(thirstM[1], 10) : 0,
                cure: cureM ? parseInt(cureM[1], 10) : 0,
                usable: usableM ? usableM[1] === 'true' : false,
                weapon: weaponM ? weaponM[1] : null,
                attachment: attM ? attM[1] : null,
            });
        }
    }
    return map;
}

/** Parse IMG mapping from upstream bs_ui/html/js/icons.js */
function parseIconsJsImgMap() {
    const out = new Map();
    if (!fs.existsSync(BS19_ICONS_JS)) return out;
    const text = fs.readFileSync(BS19_ICONS_JS, 'utf8');
    const start = text.indexOf('const IMG = {');
    if (start === -1) return out;
    const end = text.indexOf('};', start);
    if (end === -1) return out;
    const block = text.slice(start, end);
    const re = /^\s*([a-zA-Z0-9_]+)\s*:\s*['"]([^'"]+\.png)['"]/gm;
    let m;
    while ((m = re.exec(block)) !== null) {
        out.set(m[1].toLowerCase(), m[2]);
    }
    return out;
}

/** Index all PNG files under bs_ui/html/img/<subdir> for fast fuzzy matching */
function buildImageIndex() {
    const byDir = new Map();
    for (const dir of IMG_SEARCH_DIRS) {
        const full = path.join(BS19_UI_IMG, dir);
        if (!fs.existsSync(full)) continue;
        const files = fs.readdirSync(full).filter(f => f.toLowerCase().endsWith('.png'));
        byDir.set(dir, files);
    }
    return byDir;
}

function findIconFile(id, rawId, imgMap, indexByDir) {
    const candidates = [...new Set([rawId, id].filter(Boolean).map(s => s.toLowerCase()))];

    // 1. Exact bs_ui/html/js/icons.js IMG table lookup
    for (const key of candidates) {
        const rel = imgMap.get(key);
        if (rel) {
            const p = path.join(BS19_UI_IMG, rel);
            if (fs.existsSync(p)) return { path: p, source: rel };
        }
    }

    // 2. Direct & normalized filename match across bs_ui/html/img subdirs
    for (const key of candidates) {
        for (const [dir, files] of indexByDir.entries()) {
            const exact = files.find(f => f.toLowerCase() === `${key}.png`);
            if (exact) return { path: path.join(BS19_UI_IMG, dir, exact), source: `${dir}/${exact}` };
            const inv = files.find(f => f.toLowerCase() === `${key}-inventory.png`);
            if (inv) return { path: path.join(BS19_UI_IMG, dir, inv), source: `${dir}/${inv}` };
            const dated = files.find(f => f.toLowerCase().startsWith(`${key}-bs19-`));
            if (dated) return { path: path.join(BS19_UI_IMG, dir, dated), source: `${dir}/${dated}` };
        }
    }

    // 3. Common BS19 aliases where PNG uses a slightly different name
    const aliases = {
        fuel_can: 'items/jerry_can.png',
        scrap_metal: 'items/metalscrap.png',
        water_bottle: 'xanderp/items/water.png',
        hunting_knife: 'weapons/short_bladed_melee_01.png',
        repair_kit: 'items/repairkit.png',
        radio_advanced: 'xanderp/items/radio.png',
        radio_military: 'xanderp/items/radio.png',
        electronics: 'xanderp/items/circuit_board.png',
        wires: 'xanderp/items/wire.png',
        electrical_wire: 'xanderp/items/wire.png',
        armour_plate: 'items/armor.png',
        wood_plank: 'xanderp/items/wood.png',
        zombie_teeth: 'xanderp/items/bone.png',
        reinforced_bat: 'weapons/blunt_melee_01.png',
        ammo_pistol: 'xanderp/items/ammo_9mm.png',
        ammo_magnum: 'xanderp/items/ammo_44_caliber.png',
        ammo_shotgun: 'xanderp/items/ammo_shotgun.png',
        ammo_rifle: 'xanderp/items/ammo_rifle.png',
    };
    const aliasRel = aliases[id];
    if (aliasRel) {
        const p = path.join(BS19_UI_IMG, aliasRel);
        if (fs.existsSync(p)) return { path: p, source: aliasRel };
    }

    // 4. Prefix match for att_custom_* / att_factory_* / weapon_* variants
    if (id.startsWith('att_')) {
        const stripped = id.replace(/^att_/, '');
        const customFiles = indexByDir.get('custom_attachments') || [];
        const hit = customFiles.find(f => f.toLowerCase().replace(/\.png$/, '') === id || f.toLowerCase().includes(stripped));
        if (hit) return { path: path.join(BS19_UI_IMG, 'custom_attachments', hit), source: `custom_attachments/${hit}` };
    }

    return null;
}

function mapCategory(bsCat, id, isWeapon) {
    if (isWeapon || bsCat === 'weapon' || id.startsWith('weapon_')) return 'weapons';
    if (bsCat === 'ammo' || id.startsWith('ammo_') || id.startsWith('rnd_') || id.startsWith('mag_')) return 'ammo';
    if (bsCat === 'attachment' || id.startsWith('att_')) return 'attachments';
    if (bsCat === 'medical') return 'medical';
    if (bsCat === 'food' || bsCat === 'drink') return 'food';
    if (bsCat === 'tool' || bsCat === 'vehicle' || bsCat === 'gear') return 'tools';
    if (bsCat === 'material' || bsCat === 'construction') return 'materials';
    if (bsCat === 'trophy' || bsCat === 'currency') return 'valuables';
    return 'other';
}

function mapRarity(value, cat) {
    if (value >= 1200) return 'epic';
    if (value >= 400) return 'rare';
    if (value >= 120 || cat === 'medical') return 'uncommon';
    return 'common';
}

function fallbackIcon(cat, id) {
    if (cat === 'food') return /water|drink|soda|juice|milk|coffee|tea|beer/.test(id) ? 'water' : 'bread';
    if (cat === 'medical') return 'bandage';
    if (/radio/.test(id)) return 'radio';
    if (/phone/.test(id)) return 'phone';
    if (/wallet/.test(id)) return 'wallet';
    return null;
}

function buildUseSpec(catItem, meta, cat) {
    if (!catItem.usable && !meta?.usable) return null;
    const id = catItem.id;
    const hunger = catItem.hunger || meta?.hunger || 0;
    const thirst = catItem.thirst || meta?.thirst || 0;
    const heal = meta?.heal || 0;
    const cure = catItem.cure || meta?.cure || 0;
    const bsCat = meta?.category || '';

    // Drinks
    if (thirst > 0 || bsCat === 'drink' || /water|soda|juice|milk|coffee|tea|energy|cola|beer|whiskey|vodka|wine/.test(id)) {
        const propModel = /can|soda|cola|beer|energy/.test(id) ? 'prop_ld_can_01' : 'prop_ld_flow_bottle';
        return {
            preset: 'DRINK',
            prop: propModel,
            propZ: propModel === 'prop_ld_can_01' ? -0.02 : -0.05,
            duration: 3000,
            label: 'Drinking',
            health: heal > 0 ? Math.min(200, heal) : 0,
        };
    }

    // Food (including canned_food!)
    if (hunger > 0 || bsCat === 'food' || /food|bread|meat|fish|apple|berry|berries|mushroom|ration|soup|stew|chocolate|candy|chips|burger|pizza|taco|donut|beans/.test(id)) {
        const isCan = /canned|can|beans|soup|stew/.test(id);
        return {
            preset: 'EAT',
            prop: isCan ? 'prop_cs_burger_01' : 'prop_cs_burger_01',
            propZ: -0.02,
            duration: 3500,
            label: 'Eating',
            health: heal > 0 ? Math.min(200, heal) : 0,
        };
    }

    // Smoking / Drugs
    if (/cigarette|cigar|joint|weed/.test(id)) {
        return {
            preset: 'SMOKE',
            prop: 'prop_cs_ciggy_01',
            propZ: 0.0,
            duration: 5000,
            label: 'Smoking',
            screen: /weed|joint/.test(id) ? { effect: 'DrugsDrivingIn', seconds: 35 } : null,
        };
    }
    if (/cocaine|coke|amphetamine|meth/.test(id)) {
        return {
            preset: 'SNORT',
            prop: null,
            duration: 3000,
            label: 'Using',
            screen: { effect: 'DrugsTrevorClownsFight', seconds: 25 },
        };
    }
    if (/morphine/.test(id)) {
        return {
            preset: 'MEND',
            prop: null,
            duration: 3500,
            label: 'Injecting',
            health: heal > 0 ? Math.min(200, heal) : 20,
            screen: { effect: 'DrugsMichaelAliensFight', seconds: 20 },
        };
    }

    // Medical / Cure
    if (heal > 0 || cure > 0 || cat === 'medical') {
        const isMedkit = /medkit|surgical|transfusion|defibrillator/.test(id);
        const isPills = /antibiotics|painkillers|antiviral|pills/.test(id);
        return {
            preset: isPills ? 'DRINK' : 'MEND',
            prop: null,
            duration: isMedkit ? 6000 : isPills ? 2500 : 3500,
            label: isMedkit ? 'Treating wounds' : isPills ? 'Taking medicine' : 'Bandaging',
            health: heal > 0 ? Math.min(200, heal) : 0,
        };
    }

    return null;
}

function formatUseLua(spec) {
    const parts = [`anim = ${spec.preset}`];
    if (spec.prop) {
        parts.push(`prop = hold(${luaQuote(spec.prop)}, ${spec.propZ.toFixed(2)})`);
    }
    parts.push(`duration = ${spec.duration}`);
    parts.push(`label = ${luaQuote(spec.label)}`);
    if (spec.health > 0) parts.push(`health = ${spec.health}`);
    if (spec.screen) {
        parts.push(`screen = { effect = ${luaQuote(spec.screen.effect)}, seconds = ${spec.screen.seconds} }`);
    }
    return `{ ${parts.join(', ')} }`;
}

function main() {
    fs.rmSync(OUT_IMG_DIR, { recursive: true, force: true });
    fs.mkdirSync(OUT_IMG_DIR, { recursive: true });

    const catalogItems = parseCatalogItemIds();
    const metaMap = parseBs19ItemMeta();
    const imgMap = parseIconsJsImgMap();
    const imgIndex = buildImageIndex();

    const lines = [
        '-- SPDX-License-Identifier: Apache-2.0',
        '-- Auto-generated by packages/fsx_bs19_bridge/tools/generate_fsx_item_pack.mjs',
        '-- Provides BS19 PNG icons, categories, rarities, and use animations to fsx_inventory.',
        '',
        "local EAT   = { dict = 'mp_player_inteat@burger', clip = 'mp_player_int_eat_burger', flag = 49 }",
        "local DRINK = { dict = 'mp_player_intdrink', clip = 'loop_bottle', flag = 49 }",
        "local SMOKE = { dict = 'amb@world_human_aa_smoke@male@idle_a', clip = 'idle_c', flag = 49 }",
        "local SNORT = { dict = 'anim@mp_player_intcelebrationmale@face_palm', clip = 'face_palm', flag = 49 }",
        "local MEND  = { dict = 'missmic4', clip = 'michael_tux_fidget', flag = 49 }",
        '',
        'local function hold(model, z)',
        '    return { model = model, bone = 28422, pos = { x = 0.0, y = 0.0, z = z or -0.02 }, rot = { x = 0.0, y = 0.0, z = 0.0 } }',
        'end',
        '',
        'Config.items = Config.items or {}',
        '',
    ];

    let iconsCopied = 0;
    let usableAnimsConfigured = 0;
    const missingIcons = [];

    for (const item of catalogItems) {
        const meta = metaMap.get(item.id) || null;
        const cat = mapCategory(meta?.category || null, item.id, item.isWeapon);
        const rarity = mapRarity(meta?.value || 0, cat);
        const iconMatch = findIconFile(item.id, meta?.rawId || item.id, imgMap, imgIndex);

        const fields = [
            `category = ${luaQuote(cat)}`,
            `rarity = ${luaQuote(rarity)}`,
        ];

        if (iconMatch) {
            const dst = path.join(OUT_IMG_DIR, `${item.id}.png`);
            fs.copyFileSync(iconMatch.path, dst);
            iconsCopied++;
        } else {
            missingIcons.push(item.id);
            const fb = fallbackIcon(cat, item.id);
            if (fb) fields.push(`icon = ${luaQuote(fb)}`);
        }

        const useSpec = buildUseSpec(item, meta, cat);
        if (useSpec) {
            fields.push(`use = ${formatUseLua(useSpec)}`);
            usableAnimsConfigured++;
        }

        lines.push(`Config.items[${luaQuote(item.id)}] = { ${fields.join(', ')} }`);
    }

    lines.push('');
    fs.writeFileSync(path.join(OUT_DIR, 'items.lua'), lines.join('\n'), 'utf8');

    const manifest = [
        '-- SPDX-License-Identifier: Apache-2.0',
        '-- Auto-generated by packages/fsx_bs19_bridge/tools/generate_fsx_item_pack.mjs',
        "fx_version 'cerulean'",
        "game 'gta5'",
        '',
        "name 'bs_fsx_items'",
        "author 'FSX Community Bridge'",
        "description 'Generated BS19 item icons, categories, rarities, and use animations for fsx_inventory'",
        "version '0.1.0'",
        '',
        "fsx_items 'items.lua'",
        '',
        'files {',
        "    'items.lua',",
        "    'images/*.png',",
        '}',
        '',
    ].join('\n');
    fs.writeFileSync(path.join(OUT_DIR, 'fxmanifest.lua'), manifest, 'utf8');

    console.log(JSON.stringify({
        ok: true,
        outDir: OUT_DIR,
        totalItems: catalogItems.length,
        iconsCopied,
        usableAnimsConfigured,
        missingIconsCount: missingIcons.length,
        missingIconsSample: missingIcons.slice(0, 25),
    }, null, 2));
}

main();

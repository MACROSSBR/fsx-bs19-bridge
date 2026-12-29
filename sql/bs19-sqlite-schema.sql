-- ============================================================================
-- BS19 -> FSX Framework SQLite Baseline Schema (v1.2.1)
-- Generated automatically by packages/fsx_bs19_bridge/tools/build_sqlite_schema.mjs
-- DO NOT EDIT MANUALLY. Re-run the generator after updating upstream/bs19.
--
-- Core tables owned by fsx-core (world.sqlite3) are excluded here:
--   bs_migrations, bs_users, bs_characters, bs_bans, bs_transactions
-- Compatibility VIEW `bs_characters` exposes read-only projections over
-- `bs_fsx_char_map` + `bs_character_progression` for BS19 SQL JOINs.
-- ============================================================================

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS `bs_sqlite_migrations` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `version` TEXT NOT NULL UNIQUE,
    `checksum` TEXT NULL,
    `applied_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Canonical bridge key map: FSX TEXT character_id <-> BS19 INTEGER bs_char_id.
-- Deleting a row here (on FSX `character.deleted`) cascades through all BS19 child tables.
CREATE TABLE IF NOT EXISTS `bs_fsx_char_map` (
    `bs_char_id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `fsx_char_id` TEXT NOT NULL UNIQUE,
    `fsx_account_id` TEXT NOT NULL,
    `first_name` TEXT NOT NULL DEFAULT '',
    `last_name` TEXT NOT NULL DEFAULT '',
    `gender` TEXT NOT NULL DEFAULT 'male',
    `dob` TEXT NULL,
    `deleted_at` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `last_played` TEXT NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_fsx_char_map_account` ON `bs_fsx_char_map` (`fsx_account_id`);

-- BS19-specific RPG progression & UI prefs (NOT duplicating FSX money/needs/inventory).
CREATE TABLE IF NOT EXISTS `bs_character_progression` (
    `bs_char_id` INTEGER PRIMARY KEY,
    `class` TEXT NOT NULL DEFAULT 'survivor',
    `level` INTEGER NOT NULL DEFAULT 1 CHECK (`level` >= 1),
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    `skill_points` INTEGER NOT NULL DEFAULT 0 CHECK (`skill_points` >= 0),
    `hud_settings` TEXT NULL,
    `appearance` TEXT NULL,
    `metadata` TEXT NULL,
    `outfit` TEXT NULL,
    `pending_equip` TEXT NULL,
    `pos_x` REAL NULL,
    `pos_y` REAL NULL,
    `pos_z` REAL NULL,
    `heading` REAL NULL,
    `playtime` INTEGER NOT NULL DEFAULT 0 CHECK (`playtime` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (`bs_char_id`) REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_character_progression_updated_at`
AFTER UPDATE ON `bs_character_progression`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_character_progression` SET `updated_at` = CURRENT_TIMESTAMP WHERE `bs_char_id` = NEW.`bs_char_id`;
END;

-- BS19 DayZ auxiliary vehicle state anchored to FSX.vehicles (plate / fsx_vehicle_id).
CREATE TABLE IF NOT EXISTS `bs_vehicle_dayz_state` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `fsx_vehicle_id` TEXT NULL UNIQUE,
    `plate` TEXT NOT NULL UNIQUE,
    `fuel` REAL NOT NULL DEFAULT 100.0,
    `body_health` REAL NOT NULL DEFAULT 1000.0,
    `engine_health` REAL NOT NULL DEFAULT 1000.0,
    `tank_health` REAL NOT NULL DEFAULT 1000.0,
    `parts` TEXT NULL,
    `missing` TEXT NULL,
    `mods` TEXT NULL,
    `tyres_burst` TEXT NULL,
    `props` TEXT NULL,
    `position` TEXT NULL,
    `locked` INTEGER NOT NULL DEFAULT 0,
    `scrapped` INTEGER NOT NULL DEFAULT 0,
    `world_spawn` INTEGER NOT NULL DEFAULT 0,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vehicle_dayz_state_updated_at`
AFTER UPDATE ON `bs_vehicle_dayz_state`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vehicle_dayz_state` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Read-only projection view so upstream BS19 SQL JOINs against `bs_characters` keep working
-- without duplicating FSX-authoritative money, needs, or identity tables.
CREATE VIEW IF NOT EXISTS `bs_characters` AS
SELECT
    m.`bs_char_id` AS `id`,
    m.`fsx_account_id` AS `user_id`,
    m.`fsx_char_id` AS `fsx_char_id`,
    m.`first_name` AS `first_name`,
    m.`last_name` AS `last_name`,
    m.`gender` AS `gender`,
    m.`dob` AS `dob`,
    COALESCE(p.`class`, 'survivor') AS `class`,
    COALESCE(p.`level`, 1) AS `level`,
    COALESCE(p.`xp`, 0) AS `xp`,
    COALESCE(p.`skill_points`, 0) AS `skill_points`,
    COALESCE(p.`playtime`, 0) AS `playtime`,
    p.`pos_x` AS `pos_x`,
    p.`pos_y` AS `pos_y`,
    p.`pos_z` AS `pos_z`,
    p.`heading` AS `heading`,
    p.`appearance` AS `appearance`,
    p.`metadata` AS `metadata`,
    p.`hud_settings` AS `hud_settings`,
    m.`created_at` AS `created_at`,
    m.`last_played` AS `last_played`,
    m.`deleted_at` AS `deleted_at`
FROM `bs_fsx_char_map` m
LEFT JOIN `bs_character_progression` p ON p.`bs_char_id` = m.`bs_char_id`;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_logs` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `channel` TEXT NOT NULL,
    `character_id` INTEGER NULL CHECK (`character_id` >= 0),
    `message` TEXT NOT NULL,
    `data` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_logs_ix_bs_logs_channel` ON `bs_logs` (`channel`, `created_at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_character_skills` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `skill` TEXT NOT NULL,
    `level` INTEGER NOT NULL DEFAULT 0 CHECK (`level` >= 0),
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`character_id`, `skill`),
    CONSTRAINT `fk_bs_skills_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_character_skills_updated_at` AFTER UPDATE ON `bs_character_skills`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_character_skills` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_character_perks` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `perk` TEXT NOT NULL,
    `rank` INTEGER NOT NULL DEFAULT 1 CHECK (`rank` >= 0),
    `unlocked_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`character_id`, `perk`),
    CONSTRAINT `fk_bs_perks_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_character_stats` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `zombie_kills` INTEGER NOT NULL DEFAULT 0 CHECK (`zombie_kills` >= 0),
    `player_kills` INTEGER NOT NULL DEFAULT 0 CHECK (`player_kills` >= 0),
    `deaths` INTEGER NOT NULL DEFAULT 0 CHECK (`deaths` >= 0),
    `items_crafted` INTEGER NOT NULL DEFAULT 0 CHECK (`items_crafted` >= 0),
    `distance_run` INTEGER NOT NULL DEFAULT 0 CHECK (`distance_run` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`),
    CONSTRAINT `fk_bs_stats_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_character_stats_updated_at` AFTER UPDATE ON `bs_character_stats`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_character_stats` SET `updated_at` = CURRENT_TIMESTAMP WHERE `character_id` = NEW.`character_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_inventories` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `owner_type` TEXT NOT NULL,
    `owner_id` TEXT NOT NULL,
    `label` TEXT NULL,
    `grid_width` INTEGER NOT NULL DEFAULT 10 CHECK (`grid_width` >= 0),
    `grid_height` INTEGER NOT NULL DEFAULT 6 CHECK (`grid_height` >= 0),
    `max_weight` REAL NOT NULL DEFAULT 40,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`owner_type`, `owner_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_inventory_items` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `inventory_id` INTEGER NOT NULL CHECK (`inventory_id` >= 0),
    `item` TEXT NOT NULL,
    `amount` INTEGER NOT NULL DEFAULT 1 CHECK (`amount` >= 0),
    `slot_x` INTEGER NOT NULL DEFAULT 0 CHECK (`slot_x` >= 0),
    `slot_y` INTEGER NOT NULL DEFAULT 0 CHECK (`slot_y` >= 0),
    `rotated` INTEGER NOT NULL DEFAULT 0,
    `durability` REAL NULL,
    `metadata` TEXT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_inventory_items_ix_bs_items_inventory` ON `bs_inventory_items` (`inventory_id`);
CREATE INDEX IF NOT EXISTS `idx_bs_inventory_items_ix_bs_items_item` ON `bs_inventory_items` (`item`);
CREATE TRIGGER IF NOT EXISTS `trg_bs_inventory_items_updated_at` AFTER UPDATE ON `bs_inventory_items`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_inventory_items` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_item_definitions` (
    `name` TEXT NOT NULL,
    `label` TEXT NOT NULL,
    `category` TEXT NOT NULL DEFAULT 'misc',
    `weight` REAL NOT NULL DEFAULT 0.5,
    `grid_w` INTEGER NOT NULL DEFAULT 1 CHECK (`grid_w` >= 0),
    `grid_h` INTEGER NOT NULL DEFAULT 1 CHECK (`grid_h` >= 0),
    `stack_size` INTEGER NOT NULL DEFAULT 1 CHECK (`stack_size` >= 0),
    `usable` INTEGER NOT NULL DEFAULT 0,
    `base_value` INTEGER NOT NULL DEFAULT 0 CHECK (`base_value` >= 0),
    `icon` TEXT NULL,
    `data` TEXT NULL,
    PRIMARY KEY (`name`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_item_definitions_ix_bs_itemdef_category` ON `bs_item_definitions` (`category`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_crafting_known` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `recipe` TEXT NOT NULL,
    `learned_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`character_id`, `recipe`),
    CONSTRAINT `fk_bs_craft_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vendor_stock` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `vendor` TEXT NOT NULL,
    `item` TEXT NOT NULL,
    `stock` INTEGER NOT NULL DEFAULT -1,
    `price` INTEGER NOT NULL DEFAULT 0 CHECK (`price` >= 0),
    `restock_at` TEXT NULL DEFAULT NULL,
    UNIQUE (`vendor`, `item`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_zombie_kills` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `zombie_type` TEXT NOT NULL DEFAULT 'walker',
    `weapon` TEXT NULL,
    `headshot` INTEGER NOT NULL DEFAULT 0,
    `zone` TEXT NULL,
    `xp_awarded` INTEGER NOT NULL DEFAULT 0 CHECK (`xp_awarded` >= 0),
    `money_awarded` INTEGER NOT NULL DEFAULT 0 CHECK (`money_awarded` >= 0),
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_zombie_kills_ix_bs_zkills_char` ON `bs_zombie_kills` (`character_id`, `created_at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_loot_points` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `zone` TEXT NOT NULL,
    `loot_table` TEXT NOT NULL,
    `pos_x` REAL NOT NULL,
    `pos_y` REAL NOT NULL,
    `pos_z` REAL NOT NULL,
    `looted_by` INTEGER NULL CHECK (`looted_by` >= 0),
    `looted_at` TEXT NULL DEFAULT NULL,
    `respawn_at` TEXT NULL DEFAULT NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_loot_points_ix_bs_loot_zone` ON `bs_loot_points` (`zone`);
CREATE INDEX IF NOT EXISTS `idx_bs_loot_points_ix_bs_loot_respawn` ON `bs_loot_points` (`respawn_at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_world_objects` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `object_type` TEXT NOT NULL,
    `model` TEXT NOT NULL,
    `owner_char` INTEGER NULL CHECK (`owner_char` >= 0),
    `pos_x` REAL NOT NULL,
    `pos_y` REAL NOT NULL,
    `pos_z` REAL NOT NULL,
    `rot_x` REAL NOT NULL DEFAULT 0,
    `rot_y` REAL NOT NULL DEFAULT 0,
    `rot_z` REAL NOT NULL DEFAULT 0,
    `health` REAL NOT NULL DEFAULT 100,
    `metadata` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_world_objects_ix_bs_world_type` ON `bs_world_objects` (`object_type`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_zone_state` (
    `zone` TEXT NOT NULL,
    `difficulty` REAL NOT NULL DEFAULT 1,
    `heat` REAL NOT NULL DEFAULT 0,
    `last_horde` TEXT NULL DEFAULT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`zone`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_zone_state_updated_at` AFTER UPDATE ON `bs_zone_state`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_zone_state` SET `updated_at` = CURRENT_TIMESTAMP WHERE `zone` = NEW.`zone`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_character_weapons` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `weapon` TEXT NOT NULL,
    `attachments` TEXT NULL,
    `rounds_fired` INTEGER NOT NULL DEFAULT 0 CHECK (`rounds_fired` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`character_id`, `weapon`),
    CONSTRAINT `fk_bs_charweap_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_character_weapons_updated_at` AFTER UPDATE ON `bs_character_weapons`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_character_weapons` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vehicles` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `plate` TEXT NOT NULL,
    `model` TEXT NOT NULL,
    `owner_character_id` INTEGER NULL CHECK (`owner_character_id` >= 0),
    `fuel` REAL NOT NULL DEFAULT 60,
    `body_health` REAL NOT NULL DEFAULT 1000,
    `engine_health` REAL NOT NULL DEFAULT 1000,
    `tank_health` REAL NOT NULL DEFAULT 1000,
    `parts` TEXT NULL,
    `props` TEXT NULL,
    `position` TEXT NULL,
    `locked` INTEGER NOT NULL DEFAULT 1,
    `stored` INTEGER NOT NULL DEFAULT 0,
    `scrapped` INTEGER NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`plate`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_vehicles_ix_bs_vehicles_owner` ON `bs_vehicles` (`owner_character_id`);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vehicles_updated_at` AFTER UPDATE ON `bs_vehicles`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vehicles` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vehicle_keys` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `vehicle_id` INTEGER NOT NULL CHECK (`vehicle_id` >= 0),
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `granted_by` INTEGER NULL CHECK (`granted_by` >= 0),
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`vehicle_id`, `character_id`),
    CONSTRAINT `fk_bs_vehicle_keys_vehicle`
        FOREIGN KEY (`vehicle_id`) REFERENCES `bs_vehicles` (`id`) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS `idx_bs_vehicle_keys_ix_bs_vehicle_keys_char` ON `bs_vehicle_keys` (`character_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_scenes` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `author` TEXT NOT NULL,
    `text` TEXT NOT NULL,
    `kind` TEXT NOT NULL DEFAULT 'note',
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `heading` REAL NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `expires_at` TEXT NULL DEFAULT NULL,
    CONSTRAINT `fk_bs_scenes_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS `idx_bs_scenes_ix_bs_scenes_char` ON `bs_scenes` (`character_id`);
CREATE INDEX IF NOT EXISTS `idx_bs_scenes_ix_bs_scenes_expires` ON `bs_scenes` (`expires_at`);
CREATE INDEX IF NOT EXISTS `idx_bs_scenes_ix_bs_scenes_pos` ON `bs_scenes` (`x`, `y`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_members` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `faction_id` TEXT NOT NULL,
    `joined_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`),
    CONSTRAINT `fk_bs_faction_members_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_members_ix_bs_faction_members_faction` ON `bs_faction_members` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_reputation` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `faction_id` TEXT NOT NULL,
    `reputation` INTEGER NOT NULL DEFAULT 0,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`, `faction_id`),
    CONSTRAINT `fk_bs_faction_rep_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_faction_reputation_updated_at` AFTER UPDATE ON `bs_faction_reputation`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_faction_reputation` SET `updated_at` = CURRENT_TIMESTAMP WHERE `character_id` = NEW.`character_id` AND `faction_id` = NEW.`faction_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_unlocks` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `faction_id` TEXT NOT NULL,
    `unlock_id` TEXT NOT NULL,
    `unlocked_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`, `faction_id`, `unlock_id`),
    CONSTRAINT `fk_bs_faction_unlocks_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vip_members` (
    `identifier` TEXT NOT NULL,
    `tier` TEXT NOT NULL,
    `granted_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `expires_at` TEXT NULL DEFAULT NULL,
    PRIMARY KEY (`identifier`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_vip_members_ix_bs_vip_members_expires` ON `bs_vip_members` (`expires_at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vip_unlocks` (
    `identifier` TEXT NOT NULL,
    `unlock_id` TEXT NOT NULL,
    `tier` TEXT NOT NULL,
    `granted_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`identifier`, `unlock_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vip_crate_claims` (
    `identifier` TEXT NOT NULL,
    `claim_date` TEXT NOT NULL,
    PRIMARY KEY (`identifier`, `claim_date`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_stashes` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `owner_character_id` INTEGER NOT NULL CHECK (`owner_character_id` >= 0),
    `label` TEXT NOT NULL DEFAULT 'Stash',
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `buried_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_stashes_idx_bs_stashes_owner` ON `bs_stashes` (`owner_character_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_registry` (
    `faction_id` TEXT NOT NULL,
    `label` TEXT NOT NULL,
    `short` TEXT NOT NULL DEFAULT '',
    `owner_character_id` INTEGER NULL CHECK (`owner_character_id` >= 0),
    `created_by` INTEGER NULL CHECK (`created_by` >= 0),
    `is_config` INTEGER NOT NULL DEFAULT 0,
    `description` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`faction_id`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_registry_ix_bs_faction_registry_owner` ON `bs_faction_registry` (`owner_character_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_zombie_campaign` (
    `id` INTEGER NOT NULL DEFAULT 1 CHECK (`id` >= 0),
    `seed` INTEGER NOT NULL CHECK (`seed` >= 0),
    `sim_time_ms` INTEGER NOT NULL DEFAULT 0 CHECK (`sim_time_ms` >= 0),
    `status` TEXT NOT NULL DEFAULT 'running',
    `victory` INTEGER NOT NULL DEFAULT 0,
    `total_population` INTEGER NOT NULL DEFAULT 0 CHECK (`total_population` >= 0),
    `global_cap` INTEGER NOT NULL CHECK (`global_cap` >= 0),
    `settings` TEXT NOT NULL,
    `atlas_version` INTEGER NOT NULL DEFAULT 1 CHECK (`atlas_version` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_zombie_campaign_updated_at` AFTER UPDATE ON `bs_zombie_campaign`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_zombie_campaign` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_zombie_spatial_memory` (
    `spatial_key` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `last_observed_sim_ms` INTEGER NOT NULL DEFAULT -1,
    `visit_heat` REAL NOT NULL DEFAULT 0,
    `kill_pressure` REAL NOT NULL DEFAULT 0,
    `pressure_at_sim_ms` INTEGER NOT NULL DEFAULT 0,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`spatial_key`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_zombie_spatial_memory_updated_at` AFTER UPDATE ON `bs_zombie_spatial_memory`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_zombie_spatial_memory` SET `updated_at` = CURRENT_TIMESTAMP WHERE `spatial_key` = NEW.`spatial_key`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_admin_prefs` (
    `identifier` TEXT NOT NULL,
    `toggles` TEXT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`identifier`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_admin_prefs_updated_at` AFTER UPDATE ON `bs_admin_prefs`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_admin_prefs` SET `updated_at` = CURRENT_TIMESTAMP WHERE `identifier` = NEW.`identifier`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_npc_missions` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `mission_id` TEXT NOT NULL,
    `npc_id` TEXT NOT NULL,
    `progress` INTEGER NOT NULL DEFAULT 0 CHECK (`progress` >= 0),
    `accepted_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`, `mission_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_npc_mission_log` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `mission_id` TEXT NOT NULL,
    `completed_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_npc_mission_log_ix_bs_npc_mission_log_lookup` ON `bs_npc_mission_log` (`character_id`, `mission_id`, `completed_at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_npc_overrides` (
    `npc_id` TEXT NOT NULL,
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`npc_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_npc_overrides_updated_at` AFTER UPDATE ON `bs_npc_overrides`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_npc_overrides` SET `updated_at` = CURRENT_TIMESTAMP WHERE `npc_id` = NEW.`npc_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_npc_mission_overrides` (
    `mission_id` TEXT NOT NULL,
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`mission_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_npc_mission_overrides_updated_at` AFTER UPDATE ON `bs_npc_mission_overrides`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_npc_mission_overrides` SET `updated_at` = CURRENT_TIMESTAMP WHERE `mission_id` = NEW.`mission_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_squads` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `name` TEXT NOT NULL,
    `faction_id` TEXT NOT NULL,
    `leader_char` INTEGER NOT NULL CHECK (`leader_char` >= 0),
    `ranks` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_squads_ix_bs_squads_faction` ON `bs_squads` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_squad_members` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `squad_id` INTEGER NOT NULL CHECK (`squad_id` >= 0),
    `rank_id` INTEGER NOT NULL DEFAULT 3 CHECK (`rank_id` >= 0),
    `name` TEXT NOT NULL DEFAULT '',
    `joined_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`),
    CONSTRAINT `fk_bs_squad_members_squad` FOREIGN KEY (`squad_id`)
        REFERENCES `bs_squads` (`id`) ON DELETE CASCADE,
    CONSTRAINT `fk_bs_squad_members_char` FOREIGN KEY (`character_id`)
        REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS `idx_bs_squad_members_ix_bs_squad_members_squad` ON `bs_squad_members` (`squad_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_sanctions` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NULL,
    `character_id` INTEGER NULL CHECK (`character_id` >= 0),
    `template_id` TEXT NOT NULL,
    `effects_json` TEXT NOT NULL,
    `reason` TEXT NULL,
    `issued_by` INTEGER NULL CHECK (`issued_by` >= 0),
    `issued_by_name` TEXT NULL,
    `issued_admin` INTEGER NOT NULL DEFAULT 0,
    `created_at` INTEGER NOT NULL,
    `ends_at` INTEGER NOT NULL,
    `fine_due` INTEGER NOT NULL DEFAULT 0,
    `lifted_at` INTEGER NULL,
    `lifted_by` INTEGER NULL CHECK (`lifted_by` >= 0)
);
CREATE INDEX IF NOT EXISTS `idx_bs_sanctions_ix_bs_sanctions_char` ON `bs_sanctions` (`character_id`);
CREATE INDEX IF NOT EXISTS `idx_bs_sanctions_ix_bs_sanctions_faction` ON `bs_sanctions` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_jails` (
    `scope` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `h` REAL NOT NULL DEFAULT 0,
    `radius` REAL NOT NULL DEFAULT 25,
    `exit_x` REAL NULL,
    `exit_y` REAL NULL,
    `exit_z` REAL NULL,
    `exit_h` REAL NULL,
    PRIMARY KEY (`scope`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_jail_cells` (
    `scope` TEXT NOT NULL,
    `n` INTEGER NOT NULL CHECK (`n` >= 0),
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `h` REAL NOT NULL DEFAULT 0,
    PRIMARY KEY (`scope`, `n`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_jail_inmates` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `sanction_id` INTEGER NULL CHECK (`sanction_id` >= 0),
    `scope` TEXT NOT NULL,
    `cell` INTEGER NOT NULL CHECK (`cell` >= 0),
    `remaining` INTEGER NOT NULL,
    PRIMARY KEY (`character_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_rank_perms` (
    `faction_id` TEXT NOT NULL,
    `rank` TEXT NOT NULL,
    `perms_json` TEXT NOT NULL,
    `daily_cap` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`faction_id`, `rank`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_bank_daily` (
    `faction_id` TEXT NOT NULL,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `day` TEXT NOT NULL,
    `amount` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`faction_id`, `character_id`, `day`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_progress` (
    `faction_id` TEXT NOT NULL,
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    `colour` TEXT NOT NULL DEFAULT 'amber',
    `style` TEXT NOT NULL DEFAULT 'plain',
    `day_key` INTEGER NOT NULL DEFAULT -1,
    `week_key` INTEGER NOT NULL DEFAULT -1,
    PRIMARY KEY (`faction_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_skills` (
    `faction_id` TEXT NOT NULL,
    `skill_id` TEXT NOT NULL,
    `rank` INTEGER NOT NULL DEFAULT 0 CHECK (`rank` >= 0),
    PRIMARY KEY (`faction_id`, `skill_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_missions` (
    `faction_id` TEXT NOT NULL,
    `period` TEXT NOT NULL,
    `slot` INTEGER NOT NULL CHECK (`slot` >= 0),
    `mission_id` TEXT NOT NULL,
    `target` INTEGER NOT NULL CHECK (`target` >= 0),
    `progress` INTEGER NOT NULL DEFAULT 0 CHECK (`progress` >= 0),
    `done` INTEGER NOT NULL DEFAULT 0,
    `xp_reward` INTEGER NOT NULL DEFAULT 0 CHECK (`xp_reward` >= 0),
    `money_reward` INTEGER NOT NULL DEFAULT 0 CHECK (`money_reward` >= 0),
    PRIMARY KEY (`faction_id`, `period`, `slot`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_donations` (
    `faction_id` TEXT NOT NULL,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `day` TEXT NOT NULL,
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    PRIMARY KEY (`faction_id`, `character_id`, `day`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vip_prefs` (
    `identifier` TEXT NOT NULL,
    `prefs` TEXT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`identifier`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vip_prefs_updated_at` AFTER UPDATE ON `bs_vip_prefs`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vip_prefs` SET `updated_at` = CURRENT_TIMESTAMP WHERE `identifier` = NEW.`identifier`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vip_appearance` (
    `identifier` TEXT NOT NULL,
    `last_free_month` TEXT NULL DEFAULT NULL,
    `tickets` INTEGER NOT NULL DEFAULT 0 CHECK (`tickets` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`identifier`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vip_appearance_updated_at` AFTER UPDATE ON `bs_vip_appearance`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vip_appearance` SET `updated_at` = CURRENT_TIMESTAMP WHERE `identifier` = NEW.`identifier`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_config_profiles` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `name` TEXT NOT NULL,
    `data` TEXT NOT NULL,
    `created_by` TEXT NULL,
    `updated_by` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (`name`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_config_profiles_updated_at` AFTER UPDATE ON `bs_config_profiles`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_config_profiles` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_config_state` (
    `k` TEXT NOT NULL,
    `v` TEXT NULL,
    PRIMARY KEY (`k`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_config_audit` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `actor` TEXT NULL,
    `actor_ident` TEXT NULL,
    `action` TEXT NOT NULL DEFAULT 'set',
    `profile` TEXT NULL,
    `setting` TEXT NULL,
    `old_value` TEXT NULL,
    `new_value` TEXT NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_config_audit_idx_bs_config_audit_at` ON `bs_config_audit` (`at`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_guard_log` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `src` INTEGER NULL,
    `license` TEXT NULL,
    `char_id` INTEGER NULL,
    `name` TEXT NULL,
    `kind` TEXT NOT NULL,
    `confidence` INTEGER NOT NULL DEFAULT 50 CHECK (`confidence` >= 0),
    `details` TEXT NULL,
    `x` REAL NULL,
    `y` REAL NULL,
    `z` REAL NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_guard_log_idx_bs_guard_log_at` ON `bs_guard_log` (`created_at`);
CREATE INDEX IF NOT EXISTS `idx_bs_guard_log_idx_bs_guard_log_license` ON `bs_guard_log` (`license`);
CREATE INDEX IF NOT EXISTS `idx_bs_guard_log_idx_bs_guard_log_kind` ON `bs_guard_log` (`kind`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_build_pieces` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `piece` TEXT NOT NULL,
    `faction_id` TEXT NULL,
    `owner_char` INTEGER NULL CHECK (`owner_char` >= 0),
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `h` REAL NOT NULL DEFAULT 0,
    `health` REAL NOT NULL DEFAULT 100,
    `built` INTEGER NOT NULL DEFAULT 0,
    `deposited` TEXT NULL,
    `code` TEXT NULL,
    `data` TEXT NULL,
    `placed_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_build_pieces_ix_bs_build_faction` ON `bs_build_pieces` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_build_bases` (
    `faction_id` TEXT NOT NULL,
    `last_visit` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`faction_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_craft_stations` (
    `piece_id` INTEGER NOT NULL CHECK (`piece_id` >= 0),
    `type` TEXT NOT NULL,
    `data` TEXT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`piece_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_craft_stations_updated_at` AFTER UPDATE ON `bs_craft_stations`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_craft_stations` SET `updated_at` = CURRENT_TIMESTAMP WHERE `piece_id` = NEW.`piece_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_craft_traps` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `kind` TEXT NOT NULL,
    `owner_char` INTEGER NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `h` REAL NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_craft_traps_idx_bs_craft_traps_owner` ON `bs_craft_traps` (`owner_char`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_craft_refunds` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `char_id` INTEGER NOT NULL,
    `items` TEXT NOT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_craft_refunds_idx_bs_craft_refunds_char` ON `bs_craft_refunds` (`char_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_recycler_points` (
    `id` TEXT NOT NULL,
    `label` TEXT NOT NULL DEFAULT 'Recycler',
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `h` REAL NOT NULL DEFAULT 0,
    `fuel` REAL NOT NULL DEFAULT 0,
    PRIMARY KEY (`id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_character_medical` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`),
    FOREIGN KEY (`character_id`) REFERENCES `bs_fsx_char_map` (`bs_char_id`) ON DELETE CASCADE
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_character_medical_updated_at` AFTER UPDATE ON `bs_character_medical`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_character_medical` SET `updated_at` = CURRENT_TIMESTAMP WHERE `character_id` = NEW.`character_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_flags` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `kind` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `heading` REAL NOT NULL DEFAULT 0,
    `radius` REAL NOT NULL,
    `created_by` INTEGER NULL CHECK (`created_by` >= 0),
    `status` TEXT NOT NULL DEFAULT 'active',
    `reclaim_by` TEXT NULL,
    `reclaim_ends` INTEGER NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_flags_faction_id` ON `bs_faction_flags` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_build_raids` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `attacker_id` TEXT NOT NULL,
    `target_id` TEXT NOT NULL,
    `declared_by` INTEGER NULL CHECK (`declared_by` >= 0),
    `declared_at` INTEGER NOT NULL,
    `ends_at` INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_build_raids_attacker_id` ON `bs_build_raids` (`attacker_id`);
CREATE INDEX IF NOT EXISTS `idx_bs_build_raids_target_id` ON `bs_build_raids` (`target_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_members` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `faction_id` TEXT NOT NULL,
    `job_id` TEXT NOT NULL,
    `status` TEXT NOT NULL DEFAULT 'pending',
    `applied_at` INTEGER NOT NULL DEFAULT 0,
    `joined_at` INTEGER NOT NULL DEFAULT 0,
    `approved_by` INTEGER NULL CHECK (`approved_by` >= 0),
    PRIMARY KEY (`character_id`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_job_members_ix_bs_job_members_faction` ON `bs_job_members` (`faction_id`, `job_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_cooldowns` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `until_ts` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`character_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_stats` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `faction_id` TEXT NOT NULL,
    `week` INTEGER NOT NULL CHECK (`week` >= 0),
    `rep` INTEGER NOT NULL DEFAULT 0,
    `contracts` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`character_id`, `faction_id`, `week`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_job_stats_ix_bs_job_stats_faction` ON `bs_job_stats` (`faction_id`, `week`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_contracts` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `job_id` TEXT NOT NULL,
    `template` TEXT NOT NULL,
    `data` TEXT NULL,
    `status` TEXT NOT NULL DEFAULT 'open',
    `taken_by` INTEGER NULL CHECK (`taken_by` >= 0),
    `taken_at` INTEGER NOT NULL DEFAULT 0,
    `progress` INTEGER NOT NULL DEFAULT 0,
    `expires_at` INTEGER NOT NULL DEFAULT 0,
    `created_at` INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS `idx_bs_job_contracts_ix_bs_job_contracts_board` ON `bs_job_contracts` (`faction_id`, `status`);
CREATE INDEX IF NOT EXISTS `idx_bs_job_contracts_ix_bs_job_contracts_taker` ON `bs_job_contracts` (`taken_by`, `status`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_faction_picks` (
    `faction_id` TEXT NOT NULL,
    `job_id` TEXT NOT NULL,
    `picked_at` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`faction_id`, `job_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_stations` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `heading` REAL NOT NULL DEFAULT 0,
    `placed_by` INTEGER NULL CHECK (`placed_by` >= 0),
    `created_at` INTEGER NOT NULL DEFAULT 0,
    UNIQUE (`faction_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_job_vehicle_mods` (
    `plate` TEXT NOT NULL,
    `paint` TEXT NULL,
    `props` TEXT NULL,
    `updated_at` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`plate`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_pass_season` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `started_at` INTEGER NOT NULL CHECK (`started_at` >= 0),
    `ends_at` INTEGER NOT NULL CHECK (`ends_at` >= 0),
    `closed` INTEGER NOT NULL DEFAULT 0
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_pass_progress` (
    `char_id` INTEGER NOT NULL CHECK (`char_id` >= 0),
    `season` INTEGER NOT NULL CHECK (`season` >= 0),
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    `tokens` INTEGER NOT NULL DEFAULT 0 CHECK (`tokens` >= 0),
    `claimed` TEXT NOT NULL DEFAULT '',
    `day_key` INTEGER NOT NULL DEFAULT 0,
    `day_xp` INTEGER NOT NULL DEFAULT 0 CHECK (`day_xp` >= 0),
    `rerolls` INTEGER NOT NULL DEFAULT 0 CHECK (`rerolls` >= 0),
    `week_key` INTEGER NOT NULL DEFAULT 0,
    `dailies` TEXT NULL,
    `weeklies` TEXT NULL,
    `spins` INTEGER NOT NULL DEFAULT 0 CHECK (`spins` >= 0),
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`char_id`)
);
CREATE INDEX IF NOT EXISTS `idx_bs_pass_progress_idx_bs_pass_rank` ON `bs_pass_progress` (`season`, `xp`);
CREATE TRIGGER IF NOT EXISTS `trg_bs_pass_progress_updated_at` AFTER UPDATE ON `bs_pass_progress`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_pass_progress` SET `updated_at` = CURRENT_TIMESTAMP WHERE `char_id` = NEW.`char_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_pass_pending` (
    `char_id` INTEGER NOT NULL CHECK (`char_id` >= 0),
    `cash` INTEGER NOT NULL DEFAULT 0 CHECK (`cash` >= 0),
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    PRIMARY KEY (`char_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_pass_vehicles` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `char_id` INTEGER NOT NULL CHECK (`char_id` >= 0),
    `plate` TEXT NOT NULL,
    `model` TEXT NOT NULL,
    `delivered` INTEGER NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_pass_vehicles_idx_bs_pass_veh_char` ON `bs_pass_vehicles` (`char_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_vehicle_stats` (
    `plate` TEXT NOT NULL,
    `stats` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`plate`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vehicle_stats_updated_at` AFTER UPDATE ON `bs_vehicle_stats`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vehicle_stats` SET `updated_at` = CURRENT_TIMESTAMP WHERE `plate` = NEW.`plate`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_tutorial_progress` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `needs_pick` INTEGER NOT NULL DEFAULT 0,
    `offered` INTEGER NOT NULL DEFAULT 0,
    `chapters` TEXT NULL,
    `completed` INTEGER NOT NULL DEFAULT 0,
    `kit_given` INTEGER NOT NULL DEFAULT 0,
    `mission` TEXT NULL,
    `mission_done` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`character_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_convoy_routes` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `name` TEXT NOT NULL,
    `points` TEXT NOT NULL,
    `enabled` INTEGER NOT NULL DEFAULT 1,
    `created_by` TEXT NOT NULL DEFAULT '',
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_build_zones` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `kind` TEXT NOT NULL DEFAULT 'block',
    `label` TEXT NOT NULL DEFAULT '',
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL DEFAULT 0,
    `radius` REAL NOT NULL DEFAULT 50,
    `created_by` TEXT NOT NULL DEFAULT '',
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_ops_state` (
    `k` TEXT NOT NULL,
    `v` TEXT NOT NULL,
    PRIMARY KEY (`k`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_ops_points` (
    `id` TEXT NOT NULL,
    `faction` TEXT NULL DEFAULT NULL,
    `captured_at` INTEGER NOT NULL DEFAULT 0 CHECK (`captured_at` >= 0),
    PRIMARY KEY (`id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_ops_defs` (
    `kind` TEXT NOT NULL,
    `id` TEXT NOT NULL,
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`kind`, `id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_ops_defs_updated_at` AFTER UPDATE ON `bs_ops_defs`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_ops_defs` SET `updated_at` = CURRENT_TIMESTAMP WHERE `kind` = NEW.`kind` AND `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_ops_runs` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `chain_id` TEXT NOT NULL,
    `step` INTEGER NOT NULL DEFAULT 1 CHECK (`step` >= 0),
    `progress` INTEGER NOT NULL DEFAULT 0,
    `started_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_ops_chain_log` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `chain_id` TEXT NOT NULL,
    `tier` TEXT NOT NULL DEFAULT 'story',
    `completed_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_ops_chain_log_ix_bs_ops_log_char` ON `bs_ops_chain_log` (`character_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_dz_state` (
    `k` TEXT NOT NULL,
    `v` TEXT NOT NULL,
    PRIMARY KEY (`k`)
);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_dz_zones` (
    `id` TEXT NOT NULL,
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_dz_zones_updated_at` AFTER UPDATE ON `bs_dz_zones`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_dz_zones` SET `updated_at` = CURRENT_TIMESTAMP WHERE `id` = NEW.`id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_dz_progress` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `xp` INTEGER NOT NULL DEFAULT 0 CHECK (`xp` >= 0),
    `rank` INTEGER NOT NULL DEFAULT 1 CHECK (`rank` >= 0),
    `extracts` INTEGER NOT NULL DEFAULT 0 CHECK (`extracts` >= 0),
    `kills` INTEGER NOT NULL DEFAULT 0 CHECK (`kills` >= 0),
    `deaths` INTEGER NOT NULL DEFAULT 0 CHECK (`deaths` >= 0),
    `owed` TEXT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_dz_progress_updated_at` AFTER UPDATE ON `bs_dz_progress`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_dz_progress` SET `updated_at` = CURRENT_TIMESTAMP WHERE `character_id` = NEW.`character_id`;
END;

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_dz_log` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `kind` TEXT NOT NULL,
    `zone` TEXT NOT NULL DEFAULT '',
    `stacks` INTEGER NOT NULL DEFAULT 0,
    `xp` INTEGER NOT NULL DEFAULT 0,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_dz_log_idx_dz_log_char` ON `bs_dz_log` (`character_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_build_wires` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `a_id` INTEGER NOT NULL CHECK (`a_id` >= 0),
    `b_id` INTEGER NOT NULL CHECK (`b_id` >= 0),
    `owner_char` INTEGER NULL CHECK (`owner_char` >= 0),
    `faction_id` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_build_wires_ix_bs_build_wires_a` ON `bs_build_wires` (`a_id`);
CREATE INDEX IF NOT EXISTS `idx_bs_build_wires_ix_bs_build_wires_b` ON `bs_build_wires` (`b_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_faction_banners` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `heading` REAL NOT NULL DEFAULT 0,
    `created_by` INTEGER NULL CHECK (`created_by` >= 0),
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_banners_ix_bs_faction_banners_faction` ON `bs_faction_banners` (`faction_id`);

-- Source: bs19-manual-install.sql
CREATE TABLE IF NOT EXISTS `bs_k9_dogs` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `name` TEXT NOT NULL,
    `model` TEXT NOT NULL,
    `health` INTEGER NOT NULL DEFAULT 300 CHECK (`health` >= 0),
    `status` TEXT NOT NULL DEFAULT 'alive',
    `is_out` INTEGER NOT NULL DEFAULT 0,
    `died_at` INTEGER NULL DEFAULT NULL CHECK (`died_at` >= 0),
    `adopted_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`character_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_k9_dogs_updated_at` AFTER UPDATE ON `bs_k9_dogs`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_k9_dogs` SET `updated_at` = CURRENT_TIMESTAMP WHERE `character_id` = NEW.`character_id`;
END;

-- Source: bs_admin/server/sv_staff.lua
CREATE TABLE IF NOT EXISTS `bs_admin_notes` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `identifier` TEXT NOT NULL,
    `kind` TEXT NOT NULL DEFAULT 'note',
    `text` TEXT NOT NULL,
    `by_name` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_admin_notes_ix_bs_admin_notes_identifier` ON `bs_admin_notes` (`identifier`);

-- Source: bs_building/server/sv_homes.lua
CREATE TABLE IF NOT EXISTS `bs_build_homes` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `owner_type` TEXT NOT NULL,
    `owner_id` TEXT NOT NULL,
    `x` REAL NOT NULL,
    `y` REAL NOT NULL,
    `z` REAL NOT NULL,
    `interior` INTEGER NOT NULL DEFAULT 0,
    `radius` REAL NOT NULL DEFAULT 15,
    `piece_id` INTEGER NULL,
    `locked` INTEGER NOT NULL DEFAULT 1,
    `created_at` INTEGER NOT NULL DEFAULT 0,
    `upkeep_due` INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS `idx_bs_build_homes_owner` ON `bs_build_homes` (`owner_type`, `owner_id`);

-- Source: bs_factions/server/sv_progression.lua
CREATE TABLE IF NOT EXISTS `bs_faction_mission_acceptance` (
    `faction_id` TEXT NOT NULL,
    `period` TEXT NOT NULL,
    `period_key` INTEGER NOT NULL,
    `slot` INTEGER NOT NULL CHECK (`slot` >= 0),
    `mission_id` TEXT NOT NULL,
    `accepted_char` INTEGER NULL CHECK (`accepted_char` >= 0),
    `accepted_at` INTEGER NOT NULL CHECK (`accepted_at` >= 0),
    PRIMARY KEY (`faction_id`, `period`, `period_key`, `slot`, `mission_id`)
);

-- Source: bs_factions/server/sv_service.lua
CREATE TABLE IF NOT EXISTS `bs_faction_banks` (
    `faction_id` TEXT NOT NULL,
    `balance` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`faction_id`)
);

-- Source: bs_factions/server/sv_service.lua
CREATE TABLE IF NOT EXISTS `bs_faction_bank_log` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `character_id` INTEGER NULL CHECK (`character_id` >= 0),
    `direction` TEXT NOT NULL,
    `amount` INTEGER NOT NULL,
    `note` TEXT NULL,
    `created_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_bank_log_faction_id` ON `bs_faction_bank_log` (`faction_id`);

-- Source: bs_factions/server/sv_service.lua
CREATE TABLE IF NOT EXISTS `bs_faction_ranks` (
    `faction_id` TEXT NOT NULL,
    `rank_id` TEXT NOT NULL,
    `label` TEXT NOT NULL,
    `sort` INTEGER NOT NULL DEFAULT 0,
    `perms_json` TEXT NOT NULL,
    `daily_cap` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`faction_id`, `rank_id`)
);

-- Source: bs_factions/server/sv_service.lua
CREATE TABLE IF NOT EXISTS `bs_faction_cooldowns` (
    `character_id` INTEGER NOT NULL CHECK (`character_id` >= 0),
    `until_ts` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`character_id`)
);

-- Source: bs_faction_bases/server/sv_main.lua
CREATE TABLE IF NOT EXISTS `bs_faction_role_permissions` (
    `faction_id` TEXT NOT NULL,
    `role_id` TEXT NOT NULL,
    `permissions_json` TEXT NOT NULL,
    PRIMARY KEY (`faction_id`, `role_id`)
);

-- Source: bs_faction_bases/server/sv_main.lua
CREATE TABLE IF NOT EXISTS `bs_faction_flag_storage` (
    `flag_id` INTEGER NOT NULL CHECK (`flag_id` >= 0),
    `storage_type` TEXT NOT NULL,
    `permissions_json` TEXT NOT NULL,
    PRIMARY KEY (`flag_id`, `storage_type`)
);

-- Source: bs_faction_bases/server/sv_main.lua
CREATE TABLE IF NOT EXISTS `bs_faction_sanctions` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `faction_id` TEXT NOT NULL,
    `effect_id` TEXT NOT NULL,
    `value` INTEGER NOT NULL DEFAULT 0,
    `reason` TEXT NULL,
    `ends_at` INTEGER NOT NULL,
    `created_by` INTEGER NULL CHECK (`created_by` >= 0)
);
CREATE INDEX IF NOT EXISTS `idx_bs_faction_sanctions_faction_id` ON `bs_faction_sanctions` (`faction_id`);

-- Source: bs_traders/server/sv_wardrobe.lua
CREATE TABLE IF NOT EXISTS `bs_wardrobe_owned` (
    `char_id` INTEGER NOT NULL,
    `category` TEXT NOT NULL,
    `drawable` INTEGER NOT NULL,
    PRIMARY KEY (`char_id`, `category`, `drawable`)
);

-- Source: bs_traders/server/sv_wardrobe.lua
CREATE TABLE IF NOT EXISTS `bs_wardrobe_outfits` (
    `id` INTEGER PRIMARY KEY AUTOINCREMENT,
    `char_id` INTEGER NOT NULL,
    `name` TEXT NOT NULL,
    `data` TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS `idx_bs_wardrobe_outfits_char` ON `bs_wardrobe_outfits` (`char_id`);

-- Source: bs_vehicles/server/sv_parts.lua
CREATE TABLE IF NOT EXISTS `bs_vehicle_parts` (
    `vehicle_id` INTEGER NOT NULL,
    `data` TEXT NOT NULL,
    `updated_at` TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`vehicle_id`)
);
CREATE TRIGGER IF NOT EXISTS `trg_bs_vehicle_parts_updated_at` AFTER UPDATE ON `bs_vehicle_parts`
WHEN NEW.`updated_at` = OLD.`updated_at`
BEGIN
    UPDATE `bs_vehicle_parts` SET `updated_at` = CURRENT_TIMESTAMP WHERE `vehicle_id` = NEW.`vehicle_id`;
END;

-- ============================================================================
-- Runtime ALTER TABLE ADD COLUMN statements consolidated from BS19 v1.2.1
-- ============================================================================
-- Runtime ALTER from bs_core/sql/011_vehicle_tyres.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `tyres_burst` TEXT NULL;
-- Runtime ALTER from bs_core/sql/012_weapon_ammo.sql
ALTER TABLE `bs_character_weapons` ADD COLUMN `ammo` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/013_vehicle_stripped.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `stripped_at` TEXT NULL;
-- Runtime ALTER from bs_core/sql/014_vehicle_mods.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `mods` TEXT NULL;
-- Runtime ALTER from bs_core/sql/016_faction_registry.sql
ALTER TABLE `bs_faction_members` ADD COLUMN `rank` TEXT NOT NULL DEFAULT 'member';
-- Runtime ALTER from bs_core/sql/017_inventory_grid.sql
ALTER TABLE `bs_inventory_items` ADD COLUMN `grid_x` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/017_inventory_grid.sql
ALTER TABLE `bs_inventory_items` ADD COLUMN `grid_y` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/029_vehicle_world.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `missing` TEXT NULL;
-- Runtime ALTER from bs_core/sql/029_vehicle_world.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `world_spawn` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/029_vehicle_world.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `category` TEXT NULL;
-- Runtime ALTER from bs_core/sql/029_vehicle_world.sql
ALTER TABLE `bs_vehicles` ADD COLUMN `wrecked_at` TEXT NULL;
-- Runtime ALTER from bs_core/sql/039_tutorial_flags.sql
ALTER TABLE `bs_tutorial_progress` ADD COLUMN `skipped` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/039_tutorial_flags.sql
ALTER TABLE `bs_tutorial_progress` ADD COLUMN `mission_claimed` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/047_faction_emblems.sql
ALTER TABLE `bs_faction_registry` ADD COLUMN `logo` TEXT NULL;
-- Runtime ALTER from bs_core/sql/047_faction_emblems.sql
ALTER TABLE `bs_faction_registry` ADD COLUMN `emblem` TEXT NULL;
-- Runtime ALTER from bs_core/sql/049_weapon_itemless.sql
ALTER TABLE `bs_character_weapons` ADD COLUMN `meta` TEXT NULL;
-- Runtime ALTER from bs_core/sql/051_perk_inactive.sql
ALTER TABLE `bs_character_perks` ADD COLUMN `inactive_reason` TEXT NULL DEFAULT NULL;
-- Runtime ALTER from bs_core/sql/051_perk_inactive.sql
ALTER TABLE `bs_character_perks` ADD COLUMN `refunded_points` INTEGER NOT NULL DEFAULT 0;
-- Runtime ALTER from bs_core/sql/051_perk_inactive.sql
ALTER TABLE `bs_character_perks` ADD COLUMN `inactive_at` TEXT NULL DEFAULT NULL;
-- Runtime ALTER from bs_factions/server/sv_progression.lua
ALTER TABLE `bs_faction_progress` ADD COLUMN `bonus_points` INTEGER NOT NULL DEFAULT 0;

INSERT OR IGNORE INTO `bs_sqlite_migrations` (`version`, `checksum`) VALUES ('bs19-v1.2.1-sqlite-baseline', 'generated');

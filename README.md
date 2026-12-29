# `fsx-bs19-bridge`

> **Community integrator bridging [BS19 / BeyondSurvival (`Arcainex/bs19`)](https://github.com/Arcainex/bs19) onto [FSX Framework (`fsx-framework/fsx-core`)](https://github.com/fsx-framework/fsx-core)** — **100% SQLite (zero MySQL)**, **FSX-Core authoritative**, **BS19-Full gameplay & UI**, and **upstream-clean**.

This repository serves as the **integration layer connecting both FiveM frameworks**:
- **[FSX Framework (`fsx-framework/fsx-core`)](https://github.com/fsx-framework/fsx-core)** ([organization](https://github.com/fsx-framework)) — Rust-powered authoritative core with embedded SQLite, transactional ledger, inventories, groups, statuses, vehicles, and moderation.
- **[BS19 / BeyondSurvival (`Arcainex/bs19`)](https://github.com/Arcainex/bs19)** — Standalone zombie survival RPG framework (networked zombies, medical, crafting, base building, factions, jobs, traders, DarkZone, operations).
- **[`MACROSSBR/fsx-oxmysql-sqlite`](https://github.com/MACROSSBR/fsx-oxmysql-sqlite)** — Companion drop-in `oxmysql → SQLite` driver & MySQL dialect translator used by this bridge.

---

## Architecture

```mermaid
flowchart TD
    subgraph FXServer["FiveM FXServer (Lua 5.4 + Node 22)"]
        FSXCore["fsx_core (Upstream Adapter + Lua SDK)"]
        FSXPkgs["fsx_lib / fsx_characters / fsx_appearance / fsx_target / fsx_interiors"]

        subgraph Bridge["[fsx_bs19_bridge] (Drop-in Integration Layer)"]
            OxShim["oxmysql (MACROSSBR/fsx-oxmysql-sqlite v0.2.0)"]
            BSCore["bs_core (Identity, Money, Status, Groups, Moderation -> FSX SDK)"]
            BSVeh["bs_vehicles (Ownership/Keys -> FSX.vehicles + DayZ Extras)"]
        end

        BSMods["BS19 Survival Modules (Waves 1-3 + native bs_ui + native bs_inventory)"]
    end

    subgraph RustCore["Rust Backend (Upstream)"]
        FSXServer["fsx-server.exe (v1.0.3)"]
        WorldDB[("world.sqlite3")]
    end

    BSDB[("bs19.sqlite3\n(99 tables, 26 triggers, bs_fsx_char_map)")]

    BSMods --> BSCore
    BSMods --> BSVeh
    BSMods --> OxShim
    BSCore --> FSXCore
    BSVeh --> FSXCore
    FSXPkgs --> FSXCore
    BSCore --> OxShim
    BSVeh --> OxShim
    OxShim --> BSDB
    FSXCore <-->|"Loopback mTLS (ALPN fsx/1)"| FSXServer
    FSXServer --> WorldDB
```

## Key Design Decisions (`v0.2.0` Hybrid BS19-Full + FSX-Core)
- **Guiding Principle:** keep **100% of BS19's gameplay, UI, and survival features working natively** on top of **FSX Framework (`fsx-core` v1.0.3)** as the authoritative core.
- **FSX Core is the single source of truth** for accounts, characters, multichar (`fsx_characters`), appearance (`fsx_appearance`), money/anti-duping (`FSX.money`, including player-to-player `sv_trade.lua` cash settlement), groups/factions base (`FSX.groups`), survival statuses (`hunger`/`thirst`/`infection` via `FSX.status`), vehicles (`FSX.vehicles`), and bans/moderation (`FSX.moderation`).
- **Native BS19 `bs_ui` & `bs_inventory` on SQLite:** full BS19 survival/medical/bodily/XP HUD and full BS19 2D Tetris inventory (backpacks, clothing, magazines, attachments, medical tab, boosters, Carter view, trading) run unchanged on SQLite via [`MACROSSBR/fsx-oxmysql-sqlite`](https://github.com/MACROSSBR/fsx-oxmysql-sqlite) (`BEGIN IMMEDIATE` atomic transactions; `sv_trade.lua` cash routed 100% through `FSX.money`).
- **Zero MySQL / MariaDB:** all 99 BS19 non-core tables run in SQLite (including `bs_inventories`, `bs_inventory_items`, `bs_item_definitions`), with 26 `updated_at` triggers and a read-only `bs_characters` compatibility VIEW for SQL `JOIN`s.
- **Canonical Key Mapping (`bs_fsx_char_map`):** maps FSX opaque TEXT `characterId` ↔ BS19 positive INTEGER `bs_char_id`. When `FSX.on('character.deleted')` fires, `bs_core` deletes the map row (cascading across BS19 child tables) and cleans `bs_inventory_items` / `bs_inventories`.
- **Character Creator Protection:** defers BS19 player boot until `fsx_characters:selected`, compensates creator hunger/thirst decay (`CompensateCreatorTime`), resets GTA V's native idle camera during creation, and exempts `fsx:choosing` inside `bs_guard`.
- **Upstream-Clean:** neither `fsx-framework/*` nor `Arcainex/bs19` is modified directly; minimal compatibility patches are applied reproducibly to deployed copies only by `tools/sync_wave*.mjs`.

## Coverage & Verification Summary

| Wave | Scope | Status | Static SQL Audit |
|---|---|---:|---|
| **Wave 0** | `fsx-server` v1.0.3 + `fsx-oxmysql-sqlite` v0.2.0 + SQLite baseline + `bs_core`, `bs_vehicles` bridges | Done | Schema: 99 tables, 26 triggers, 1 view, 0 FK errors |
| **Wave 1** | 17 survival resources + 5 transitive deps + 3 weapon attachment packs | Done | **75 / 75 (100%)** |
| **Wave 2** | 10 resources (`bs_factions` → `FSX.groups`/treasury, `bs_faction_bases`, `bs_jobs`, `bs_menu`, `bs_mining`, `bs_drugs`, `bs_recycler`, `bs_extraction`, `bs_darkzone`, `bs_operations`) | Done | **243 / 243 (100%)** |
| **Wave 3** | 20 active resources (`bs_admin` → `FSX.moderation`, `bs_guard`, `bs_k9`, `bs_events`, `bs_boosters`, `bs_vip`, `bs_pass`, etc.) + 2 third-party packs | Done | **38 / 38 (100%)** |
| **Total Active** | **68 resources validated in `server.cfg`** | **Complete** | **356 / 356 (100%)** |

*(Automated test suites: **15/15** in `fsx-oxmysql-sqlite` + **18/18** in `fsx-bs19-bridge`, including full `server.cfg` dependency & `@resource/path` integrity checks, creator protection, hybrid `bs_inventory`/`bs_ui`, sparse Lua `nil` placement, and horde fixes.)*

## Repository Contents
- `resources/[fsx_bs19_bridge]/bs_core/` — drop-in `bs_core` bridge over FSX SDK (creator protection, `GetMoney`, `core:saveHudSettings`, `GetStatGauges`, XP/LevelUp forwarding, starter survival kit)
- `resources/[fsx_bs19_bridge]/bs_inventory/` — legacy FSX-inventory adapter reference (superseded in `v0.2.0` live deployment by native BS19 `bs_inventory` on SQLite with `FSX.money` trade settlement)
- `resources/[fsx_bs19_bridge]/bs_vehicles/` — hybrid `bs_vehicles` adapter (`FSX.vehicles` + `bs_vehicle_dayz_state`)
- `sql/bs19-sqlite-schema.sql` & `sql/bool-columns.json` — consolidated SQLite baseline schema (91 manual + 13 runtime tables, 26 triggers, 20 consolidated `ALTER TABLE` migrations, native BS19 inventory tables)
- `config/bs19-catalog.generated.toml` — generated FSX TOML catalog (248 BS19 items, 3 survival statuses, 6 base factions)
- `tools/` — reproducible schema builder, catalog generator, Wave 1–3 deploy/patch scripts, benchmark runner (`benchmark_fsx_bs19.mjs`), static SQL query auditor, and optional FSX item pack generator
- `tests/` — bridge contract tests, Wave 1–3 SQLite E2E tests, hybrid architecture & building placement regressions, and `server.cfg` deployment integrity checker
- [`docs/BENCHMARK-REPORT.md`](docs/BENCHMARK-REPORT.md) — reproducible FSX + SQLite vs. QB-Core + MariaDB benchmark report
- [`docs/upstream-fsx-feedback.md`](docs/upstream-fsx-feedback.md) — 9 concrete upstream findings & per-repo issue batch tracker for `fsx-framework`

## Standalone Setup & Testing
Clone both companion repositories side-by-side inside your workspace (alongside `upstream/fsx-*` and `upstream/bs19` if running the generators/sync tools):

```bash
git clone https://github.com/MACROSSBR/fsx-oxmysql-sqlite.git
git clone https://github.com/MACROSSBR/fsx-bs19-bridge.git
```

Run tests:
```bash
node --test fsx-oxmysql-sqlite/tests/*.test.mjs
node --test fsx-bs19-bridge/tests/*.test.mjs
node fsx-bs19-bridge/tools/audit_bs19_queries.mjs
```

*(If `fsx-oxmysql-sqlite` is stored elsewhere, set `FSX_OXMYSQL_SQLITE_DIR=/path/to/fsx-oxmysql-sqlite`.)*

## Credits & Upstream Frameworks
- **FSX Framework (`fsx-core`):** https://github.com/fsx-framework/fsx-core (org: https://github.com/fsx-framework)
- **BS19 (BeyondSurvival):** https://github.com/Arcainex/bs19
- **Companion SQLite Driver:** https://github.com/MACROSSBR/fsx-oxmysql-sqlite

## License
[Apache-2.0](LICENSE)

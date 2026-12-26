# `fsx-bs19-bridge`

> **Community integrator bridging [BS19 / BeyondSurvival (`Arcainex/bs19`)](https://github.com/Arcainex/bs19) onto [FSX Framework (`fsx-framework/fsx-core`)](https://github.com/fsx-framework/fsx-core)** — **100% SQLite (zero MySQL)**, **FSX-First**, and **upstream-clean**.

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
        FSXPkgs["fsx_lib / fsx_characters / fsx_appearance / fsx_inventory / fsx_hud / fsx_target"]

        subgraph Bridge["[fsx_bs19_bridge] (Drop-in Integration Layer)"]
            OxShim["oxmysql (MACROSSBR/fsx-oxmysql-sqlite)"]
            BSCore["bs_core (Identity, Money, Status, Groups, Moderation -> FSX SDK)"]
            BSInv["bs_inventory (Adapter -> FSX.inventory + FSX.stash + Meta Guard)"]
            BSVeh["bs_vehicles (Ownership/Keys -> FSX.vehicles + DayZ Extras)"]
        end

        BSMods["BS19 Survival Modules (Waves 1-3)"]
    end

    subgraph RustCore["Rust Backend (Upstream)"]
        FSXServer["fsx-server.exe (v1.0.3)"]
        WorldDB[("world.sqlite3")]
    end

    BSDB[("bs19.sqlite3\n(100 tables, 25 triggers, bs_fsx_char_map)")]

    BSMods --> BSCore
    BSMods --> BSInv
    BSMods --> BSVeh
    BSMods --> OxShim
    BSCore --> FSXCore
    BSInv --> FSXCore
    BSVeh --> FSXCore
    FSXPkgs --> FSXCore
    BSCore --> OxShim
    BSVeh --> OxShim
    OxShim --> BSDB
    FSXCore <-->|"Loopback mTLS (ALPN fsx/1)"| FSXServer
    FSXServer --> WorldDB
```

## Key Design Decisions
- **FSX is the single source of truth** for accounts, characters, money (`cash`/`bank`), groups/factions base, survival statuses (`hunger`/`thirst`/`infection`), inventory/stashes, vehicles, and bans/moderation.
- **Zero MySQL / MariaDB:** all 100 BS19 non-core tables run in SQLite via [`MACROSSBR/fsx-oxmysql-sqlite`](https://github.com/MACROSSBR/fsx-oxmysql-sqlite), including 25 `updated_at` triggers and a read-only `bs_characters` compatibility VIEW for SQL `JOIN`s with zero dual-write of money/inventory.
- **Canonical Key Mapping (`bs_fsx_char_map`):** maps FSX opaque TEXT `characterId` ↔ BS19 positive INTEGER `bs_char_id`. When `FSX.on('character.deleted')` fires, deleting the map row cascades automatically across BS19 child tables via `ON DELETE CASCADE`.
- **FSX-First Visuals:** uses official `fsx_characters`, `fsx_appearance`, `fsx_inventory`, `fsx_hud`, `fsx_target`, and `fsx_lib` (`bs_multichar` and `bs_ui` are excluded).
- **Upstream-Clean:** neither `fsx-framework/*` nor `Arcainex/bs19` is modified directly; minimal compatibility patches are applied reproducibly to deployed copies only by `tools/sync_wave*.mjs`.

## Coverage & Verification Summary

| Wave | Scope | Status | Static SQL Audit |
|---|---|---:|---|
| **Wave 0** | `fsx-server` v1.0.3 + `fsx-oxmysql-sqlite` + SQLite baseline + `bs_core`, `bs_inventory`, `bs_vehicles` shims | Done | Schema: 100 tables, 25 triggers, 1 view, 0 FK errors |
| **Wave 1** | 17 survival resources + 5 transitive deps + 3 weapon attachment packs | Done | **75 / 75 (100%)** |
| **Wave 2** | 10 resources (`bs_factions` → `FSX.groups`/treasury, `bs_faction_bases`, `bs_jobs`, `bs_menu`, `bs_mining`, `bs_drugs`, `bs_recycler`, `bs_extraction`, `bs_darkzone`, `bs_operations`) | Done | **243 / 243 (100%)** |
| **Wave 3** | 20 active resources (`bs_admin` → `FSX.moderation`, `bs_guard`, `bs_k9`, `bs_events`, `bs_boosters`, `bs_vip`, `bs_pass`, etc.) + 2 third-party packs | Done | **38 / 38 (100%)** |
| **Total Active** | **68 resources validated in `server.cfg`** | **Complete** | **356 / 356 (100%)** |

*(Automated test suites: **12/12** in `fsx-oxmysql-sqlite` + **15/15** in `fsx-bs19-bridge`, including full `server.cfg` dependency & `@resource/path` integrity checks.)*

## Repository Contents
- `resources/[fsx_bs19_bridge]/bs_core/` — drop-in `bs_core` bridge over FSX SDK
- `resources/[fsx_bs19_bridge]/bs_inventory/` — drop-in `bs_inventory` adapter over `FSX.inventory` + `FSX.stash` + canonical 1 KiB metadata sanitizer (`sv_meta_guard.lua`)
- `resources/[fsx_bs19_bridge]/bs_vehicles/` — hybrid `bs_vehicles` adapter (`FSX.vehicles` + `bs_vehicle_dayz_state`)
- `sql/bs19-sqlite-schema.sql` & `sql/bool-columns.json` — consolidated SQLite baseline schema (91 manual + 13 runtime tables + 18 consolidated `ALTER TABLE` migrations)
- `config/bs19-catalog.generated.toml` — generated FSX TOML catalog (248 BS19 items, 3 survival statuses, 6 base factions)
- `tools/` — reproducible schema builder, catalog generator, Wave 1–3 deploy/patch scripts, and static SQL query auditor
- `tests/` — bridge contract tests, Wave 1–3 SQLite E2E tests, and `server.cfg` deployment integrity checker
- [`docs/upstream-fsx-feedback.md`](docs/upstream-fsx-feedback.md) — 7 concrete upstream issues/PR proposals gathered for `fsx-framework/fsx-core` v1.0.3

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

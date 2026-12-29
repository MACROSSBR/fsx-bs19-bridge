# Upstream Feedback Log for `fsx-framework` (`fsx-core` v1.0.3)

Findings gathered during **Onda 0** of integrating **BS19 (`Arcainex/bs19` v1.2.1)** on top of **`fsx-core` v1.0.3** (without modifying upstream source). Each item below is a concrete candidate for an Issue or PR to `fsx-framework`.

---

## 1. `MAX_CONFIG_BYTES = 64 KiB` on `fsx.toml` & `resource_policy`
- **Where:** `crates/fsx-server/src/config.rs:25` and `crates/fsx-server/src/config_policy.rs`.
- **Finding:** Both `fsx.toml` and `resources.approved.toml` are capped at **65,536 bytes**. Using inline TOML tables, 248 BS19 items already consume **30,874 bytes (~47% of the cap)** before adding stashes, shops, offers, groups, and crafting/job packs. Adding a 500-item catalog or verbose multi-line TOML definitions would hit the hard cap immediately.
- **Suggestion / PR idea:** Support optional `items_file = "items.toml"` (or raising the catalog limit / splitting `[[catalog]]` files with checksum verification), similar to how `resource_policy = "resources.approved.toml"` is already split out.

## 2. `fsx_hud` Manifest & `status.adjust` Durable Grant Requirement
- **Where:** `fsx-hud/fsx_hud/fxmanifest.lua` vs `fsx-server check` validation.
- **Finding:** `fsx_hud` declares `fsx_grants { 'status.read', 'status.adjust', 'groups.read' }`, while `fsx-server.exe check` (v1.0.3) rejects any resource with durable grant `status.adjust` unless it **also** declares `operation.read` and `operation.resolve`.
- **Suggestion / PR idea:** Add `operation.read` and `operation.resolve` to `fsx_hud`'s `fsx_grants` manifest (and/or remove `status.adjust` if HUD only reads status).

## 3. `identity.starter.money` Rejects Zero Values (`bank = "0"`)
- **Where:** `fsx-server check` config validation for `[identity.starter]`.
- **Finding:** Writing `money = { cash = "250", bank = "0" }` fails with `identity.starter.money.bank: must be a positive minor-unit amount`.
- **Suggestion / PR idea:** Either document explicitly in `docs/configuration.md` that `0` entries must be omitted, or silently ignore `"0"` entries in config validation to reduce friction when generating configs from other frameworks.

## 4. `MAX_STACK = 100` & `mass_g` Zero-Weight Currencies
- **Where:** `crates/fsx-domain/src/inventory.rs`.
- **Finding:** Frameworks like BS19 define high-stack tokens/ammo/currency items (`vip_coin` with `stack = 500`, `weight = 0.0`). In `fsx-core`, `stack_limit` is capped at `100` and mass is clamped to positive integer grams.
- **Suggestion / PR idea:** Document recommended patterns for migrating weightless/high-stack items (e.g., modeling tokens as an `[economy.accounts.*]` kind rather than inventory items, or raising `MAX_STACK` for fungible items).

## 5. `item_instances` Canonical Metadata Restrictions (No Floats, Negatives, Nulls, or Deep Nesting)
- **Where:** `crates/fsx-domain/src/items.rs`.
- **Finding:** FSX enforces strict canonical metadata (`<= 1024` bytes, keys `[a-z0-9_]` 1–32 chars, no floats, no negatives, no nulls, nesting depth <= 2). Existing FiveM frameworks frequently store float durability (`98.5`), camelCase keys (`serialNumber`), or nested attachment tables.
- **Impact:** Bridges must run a sanitizer (`bs_inventory/server/sv_meta_guard.lua`) before calling `FSX.inventory.grant` / `setMetadata`.
- **Suggestion / PR idea:** Publish a tiny official helper module in `fsx_lib` or `docs/scripting.md` showing canonical metadata normalization patterns for ecosystem migrations.

## 6. Bridge-Friendly `character_id` Mapping & `onDelete` Cascade Pattern
- **Observation:** `fsx-core` uses opaque TEXT `character_id`s, while nearly all legacy FiveM frameworks (ESX, QBCore/Qbox, BS19) assume numeric IDs or citizenids. Our `bs_fsx_char_map` table + `FSX.on('character.deleted')` cascade pattern solves this cleanly without touching `fsx-core`, and is worth documenting as a reference pattern for porting FiveM scripts to FSX.

## 7. FXServer Node 22 Minor Version, `node:sqlite` & Resource VFS Permission Model (Verified Live)
- **Observation (verified live on FXServer Node `22.23.4`):**
  - `require('node:sqlite')` works natively inside FXServer's `libnode22.dll` (emitting Node 22's standard `ExperimentalWarning: SQLite is an experimental feature`).
  - However, FXServer's `c-scripting-node` enforces Node 22's `--permission` model backed by the resource VFS: `node:fs` access outside the resource directory throws `ERR_ACCESS_DENIED` (`Filesystem permission check ... no device found`). Keeping the SQLite file inside `resources/oxmysql/data/` and loading static `.sql`/`.json` files with FiveM's native `LoadResourceFile` resolves this cleanly with zero sidecar processes.
  - FXServer's Node 22 loader resolves relative `require('./...')` against the resource root rather than the script's directory; `fsx_oxmysql_sqlite` handles this with a `requireLocal` fallback.
- **Suggestion / PR idea:** Worth calling out in `fsx-core` community extension docs that companion Node 22 resources storing local state should keep files inside their own resource directory (or use `LoadResourceFile`).

## 8. `fsx-server check` Advisory for Removed `sv_endpointprivacy` ConVar
- **Where:** `fsx-server.exe check` (v1.0.3) advisories.
- **Finding:** Modern FXServer builds warn that `sv_endpointPrivacy` has been removed (player endpoints are no longer exposed on HTTP endpoints), while `fsx-server check` v1.0.3 still emits a warning advisory (`endpoint_privacy_off`) if `sv_endpointprivacy true` is absent from `server.cfg`.
- **Suggestion / PR idea:** Gate or retire the `endpoint_privacy_off` advisory in `fsx-server check` for modern FXServer builds where the ConVar has been removed.

## 9. Character Creation (`fsx:choosing` / `fsx_appearance`) vs. `[status]` Decay & GTA Idle Camera
- **Target repos:** `fsx-framework/fsx-core`, `fsx-framework/fsx-characters`, `fsx-framework/fsx-appearance`.
- **Where:**
  - `fsx-characters/fsx_characters/server/play.lua` (`Play.choose` calls `FSX.character.select(account, id)` before `Play.look` opens the appearance editor).
  - `fsx-core/crates/fsx-domain/src/status.rs` (`current()` continuously decays hunger/thirst whenever `stored.selected == true`, with no pause state during character creation).
  - `fsx-appearance/fsx_appearance/client/editor.lua` (does not call `InvalidateIdleCam()` / `InvalidateVehicleIdleCam()` while the editor is open).
- **Finding:** Although `fsx_hud` suppresses starvation damage while `fsx:choosing == true` and `fsx_appearance` makes the ped invincible, backend `hunger`/`thirst` values keep decaying while a player spends time customizing their character, so a player can spawn into the world already drained or at `0%`. Additionally, GTA V's native idle camera is not reset inside the appearance editor loop.
- **Suggestion / PR idea:** Pause `[status]` decay while the player is in the `looking` phase (e.g. a `status.pause` API or deferred selection/reset on initial look completion in `fsx_characters`), and call `InvalidateIdleCam()` / `InvalidateVehicleIdleCam()` periodically in `fsx_appearance/client/editor.lua`.

---

## Issue Batch Tracker (Grouped by FSX Repository)

| # | Target Repository | Summary | Status |
|---|---|---|---|
| 1 | `fsx-framework/fsx-core` | `MAX_CONFIG_BYTES = 64 KiB` cap on `fsx.toml` & `resource_policy` | Pending batch submission |
| 2 | `fsx-framework/fsx-hud` | `fsx_hud` declares `status.adjust` without `operation.read`/`operation.resolve` | Pending batch submission |
| 3 | `fsx-framework/fsx-core` | `identity.starter.money` rejects `"0"` values | Pending batch submission |
| 4 | `fsx-framework/fsx-core` | `MAX_STACK = 100` & positive integer `mass_g` migration guidance | Pending batch submission |
| 5 | `fsx-framework/fsx-core` / `fsx_lib` | Canonical `item_instances` metadata sanitizer helper / docs | Pending batch submission |
| 6 | `fsx-framework/fsx-core` | Reference pattern for legacy numeric `character_id` mapping & cascade | Pending batch submission |
| 7 | `fsx-framework/fsx-core` | Docs note on FXServer Node 22 `--permission` VFS model for companion resources | Pending batch submission |
| 8 | `fsx-framework/fsx-core` | `fsx-server check` advisory for removed `sv_endpointprivacy` ConVar | Pending batch submission |
| 9 | `fsx-framework/fsx-core`, `fsx-framework/fsx-characters`, `fsx-framework/fsx-appearance` | Pause `[status]` decay during `looking` / character creation and reset GTA idle cam in `fsx_appearance` | Pending batch submission |

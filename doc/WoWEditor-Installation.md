# Installation, updates and recovery

This guide covers addon **0.2.11** and server module **0.2.10**. Clean database installation and the updated icon layout have been verified on a test realm. Live acceptance of the continuous equipment list is pending. [Verification status](WoWEditor-Status.md)

## 1. Prerequisites

WoWEditor is a source-built ForeverCore module plus an addon for WoW Forever 1.60.1 (interface 16001). Client build 71037 is the principal live-test baseline. The core and extracted game data must match the client and realm requirements. A repack alone cannot supply a newly compiled module.

For Windows, use Git, a compatible Visual Studio C++ toolchain, CMake, the dependencies required by ForeverCore, a database server supported by your ForeverCore build, and a database client such as HeidiSQL. The existing development setup uses Visual Studio 2026, x64, and RelWithDebInfo. For a fresh realm, follow the core setup for dependencies, database releases, game-data extraction, certificates, and login configuration. Build and configure bnetserver as well when creating an entirely new realm. [ForeverCore setup](ForeverSetup.md)

## 2. Obtain and build the source

For a new standalone checkout, run these commands from a suitable parent directory in Command Prompt.

```cmd
git clone --branch woweditor --single-branch https://github.com/john-type/ForeverCore.git ForeverCore-WoWEditor
cd ForeverCore-WoWEditor
```

Keep any existing `forever` checkout separate. To update an existing editor checkout on `woweditor`, run `git pull --ff-only origin woweditor` from that checkout.

These are example Windows source and build directories.

```text
C:\WoWModding\Cores\ForeverCore-WoWEditor
C:\WoWModding\Cores\ForeverCore-WoWEditorBuild
```

In CMake, choose the editor source and a separate build folder. Select the installed Visual Studio generator and x64 architecture. Set these build options.

```text
SERVERS=ON
SCRIPTS=static
BUILD_WOW_EDITOR=ON
```

Configure, resolve dependency paths as required, then Generate. Check for `Modules: AddSC_wow_editor` in the configure output. Build `worldserver` using RelWithDebInfo x64 or your realm's usual configuration. For a new build folder with Visual Studio 2026, the equivalent commands use a CMake release that lists the Visual Studio 2026 generator in `cmake --help`. For an existing CMake build folder, keep its generator and architecture.

```cmd
cmake -S . -B ..\ForeverCore-WoWEditorBuild -G "Visual Studio 18 2026" -A x64 -DSERVERS=ON -DSCRIPTS=static -DBUILD_WOW_EDITOR=ON
cmake --build ..\ForeverCore-WoWEditorBuild --config RelWithDebInfo --target worldserver --parallel 2
```

The normal Windows executable output is `bin\RelWithDebInfo\worldserver.exe` under the build directory. Deploy using the realm's usual layout. Stop the old process before replacing binaries and keep the previous executable and configuration. Reconfigure and generate if a later update adds source files, changes build options, or changes CMake files.

## 3. Initialize the databases

For an existing working realm, retain its databases. For a fresh realm, initialize auth, characters, world, and hotfixes according to the current core setup. The documented Forever database release contains `TDB_full_world_forever_2026_10_14.sql` and `TDB_full_hotfixes_forever_2026_10_14.sql`. Check the core setup for the database release that matches your build. [ForeverCore setup](ForeverSetup.md#building-from-source)

Configure database connections in the realm's `worldserver.conf` and, where applicable, `bnetserver.conf`. Use the actual schema names from `WorldDatabaseInfo`, `HotfixDatabaseInfo`, `CharacterDatabaseInfo`, and `LoginDatabaseInfo`. Keep a test installation on separate schemas.

### World migrations for creature authoring

The connection test and basic placement use the standard ForeverCore schema. The database updater applies these creature editing migrations from `sql/custom/world/`. Use the list to check which migrations have been applied.

| File | Purpose |
| --- | --- |
| [2026_12_06_00_world_woweditor_spawn_stat_overrides.sql](../sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql) | Base per-spawn statistics table |
| [2026_12_06_01_world_woweditor_corpse_decay.sql](../sql/custom/world/2026_12_06_01_world_woweditor_corpse_decay.sql) | Corpse decay override |
| [2026_12_06_02_world_woweditor_melee_overrides.sql](../sql/custom/world/2026_12_06_02_world_woweditor_melee_overrides.sql) | Melee range and swing time |
| [2026_12_06_03_world_woweditor_spawn_names.sql](../sql/custom/world/2026_12_06_03_world_woweditor_spawn_names.sql) | Persistent creature names |
| [2026_12_06_04_world_woweditor_stat_ranges.sql](../sql/custom/world/2026_12_06_04_world_woweditor_stat_ranges.sql) | Level and stat endpoints |

With `Updates.EnableDatabases = 15` and the correct update directories registered, ForeverCore applies outstanding custom updates at startup. The updater uses the source directory embedded in the build and the database's `updates_include` configuration. Back up existing data before updating, then check startup logs and the actual schema.

If necessary, stop worldserver and manually execute the missing migrations in the order listed against the configured world schema after the base schema exists. Update an established realm with the migrations so its existing content is preserved.

### Manual hotfix database installation for Item Maker

Once the base hotfix database exists, stop worldserver and execute the Item Maker installer.

[`sql/manual/woweditor/item_maker/install_hotfixes.sql`](../sql/manual/woweditor/item_maker/install_hotfixes.sql)

In HeidiSQL, select the configured hotfix database, open the SQL file in a query tab, verify the active schema, and execute it. It creates `woweditor_item` and `woweditor_item_allocator`. Reapplying the installer preserves allocation progress. This file is outside the normal automatic update paths and is currently a required manual step for Item Maker. If automatic base initialization is needed, initialize the databases first, stop worldserver, run the installer, and restart.

Use the existing auth and characters schema and standard GM security and command permissions for these features.

### Historical experiments: skip on a fresh realm

Do not run the Briarwood or Oakwood experimental scripts to install WoWEditor. They are optional historical proofs of concept under `sql/manual/woweditor/briarwood_gloves/` and `sql/manual/woweditor/oakwood_gloves/`. A fresh Custom library should be empty until items are published.

If these items already exist on an older realm, use the explicit adoption commands to add them to **Custom**. Adoption preserves IDs, native rows, and existing inventory copies. Keep the native definitions on an adopted realm to preserve copies players already own. [Item Maker adoption and recovery](WoWEditor-Item-Maker.md#recovery-and-diagnostic-commands)

## 4. Configure the realm

Retain the settings for your realm and check these entries in the main `worldserver.conf`. [ForeverCore setup](ForeverSetup.md)

```ini
AddonChannel = 1
Updates.EnableDatabases = 15
```

Copy `src/modules/WoWEditor/conf/woweditor.conf.dist` into the active `worldserver.conf.d` directory as `woweditor.conf`. Use these settings to enable both editors and leave their diagnostic probes off.

```ini
[woweditor]
WoWEditor.Enable = 1
WoWEditor.NameProbe.Enable = 0
WoWEditor.ItemProbe.Enable = 0
WoWEditor.ItemMaker.Enable = 1

# Optional diagnostics (normally disabled)
# Logger.scripts.woweditor=2,Server
# Logger.network=4,Server
# Appender.WoWEditorHotfix=2,1,1,WoWEditorHotfix.log,w
# Logger.network.hotfix=1,WoWEditorHotfix
```

With the default `COPY_CONF=ON`, CMake copies the distribution template. Worldserver loads active files ending in `.conf`. Keep the active realm configuration outside disposable build folders. If needed, add explicit `--config` and `--config-dir` paths to your existing launch command. The directory argument selects **all** additional configuration files.

Start worldserver and confirm the log reports the intended additional configuration file and database updates. Do not expose administrative services or database ports to the public internet.

## 5. Install the addon

Exit the Forever client. Copy this complete directory.

```text
src/modules/WoWEditor/addon/WoWEditor
```

The installed directory should have this path.

```text
<World of Warcraft>\_forever_\Interface\AddOns\WoWEditor
```

The installed `WoWEditor.toc` must be directly inside that folder. Start the client, enable **WoW Editor** at character selection, log in with an authorized GM, and enter `/we` or `/woweditor`. Use **Test Connection** if prompted. Expect addon **0.2.11** and server module **0.2.10**. The shared workspace requires GM access and NPC-add permission. Creature placement and its privileged property edits require NPC-add-temp permission, and **Delete Spawn** requires NPC-delete permission. Item Maker requires `.additem` permission and its enabled capability.

A full client exit and restart is recommended when replacing the addon, particularly when its `.toc` or SavedVariables declarations change.

## 6. Verify installation

In HeidiSQL, run each group of checks in its corresponding database.

```sql
-- World database
SHOW COLUMNS FROM woweditor_creature_stat_override;
SHOW TABLES LIKE 'woweditor_spawn_name';

-- Hotfixes database (switch schema first)
SHOW TABLES LIKE 'woweditor_item';
SHOW TABLES LIKE 'woweditor_item_allocator';
SELECT * FROM woweditor_item_allocator;
```

With all five world migrations applied, expect 17 columns in `woweditor_creature_stat_override`, including `levelMin`, `levelMax`, and the six stat endpoint columns. A new allocator starts at item ID 399600 and may skip IDs already in use. Preserve the current allocator state when updating or restoring an existing realm.

Check **Authorized** on the GM and **Forbidden** on a regular account. Verify placement, a saved creature name, editable stat ranges, and the **Items** workspace. On a disposable test realm, publish two distinct armor drafts in the same session, verify native tooltips and stats, then restart and test persistence. These are acceptance checks for your installation. [User manual](WoWEditor-User-Manual.md) · [Item Maker live checks](WoWEditor-Item-Maker.md#publish-and-verify-two-items-in-one-session)

## 7. Updating an existing installation

1. Stop the test realm as needed and make a consistent backup of databases and configuration.
2. In the editor checkout, confirm the branch with `git branch --show-current` and pull with `git pull --ff-only origin woweditor`. If Git reports divergence, preserve your local work while resolving it.
3. Read the latest changelog, migration notes, and config template. Run new manual migrations where required. Automatic migrations run at startup when the updater is enabled and the required directories are registered.
4. Reconfigure if the build or source list changed, rebuild worldserver if C++ changed, and deploy. A Lua-only update can use the existing compatible worldserver.
5. Replace the installed addon with the matching revision. Restart the realm/client as required and check versions, permissions and existing custom content.

## 8. Rebuilding versus restoring content

Rebuilding in a disposable build directory leaves the realm's databases separate. To carry your content to a fresh realm, restore the matching database backup.

Keep these parts of the realm together in your backup.

| Data | Why it matters |
| --- | --- |
| World database | Creature placements, name records, stat overrides and existing Classic durability overrides |
| Hotfix database | Native item definitions, manifest identities, Item Maker ownership, durability metadata and allocator state |
| Character database | Characters, inventories, binding, current item durability, mail and banks |
| Auth database | Accounts, permissions and realm records |
| Realm configuration | Connections, settings, data paths and runtime permissions |
| Extracted data and version information | Matching client/server data and reproducible deployments |

Keep credentials, database dumps, and private keys out of version control. Stop the realm services for a coordinated backup when practical. Restore databases from the same consistent backup set before starting a realm so character inventories keep their matching custom item definitions. Restore to isolated databases first, point the matching server build at them, and verify content before switching a live realm. Preserve allocator state and reserved IDs. The databases are the authoritative backup of your content.

## 9. Clean installation test

The realm operator verified that ForeverCore automatically created and initialized the fresh test databases and applied all required creature editing migrations. The only manual SQL import was the Item Maker installer, run against the hotfix database. The test skipped both the Briarwood and Oakwood experiments. [Item Maker installer](../sql/manual/woweditor/item_maker/install_hotfixes.sql)

To repeat the check, use separate auth, world, characters, and hotfix databases with their own realm configuration. Stop the original realm or give the test realm distinct ports and a distinct realm ID. Check the startup update log, apply the Item Maker installer, and verify the schema as described above. Checking the empty **Custom** library, publishing new content, and verifying it after restart are separate in-game acceptance checks. [Item Maker live checks](WoWEditor-Item-Maker.md#publish-and-verify-two-items-in-one-session)

## 10. Troubleshooting

| Symptom | Check |
| --- | --- |
| Connection timeout | Correct executable, `BUILD_WOW_EDITOR`, `AddonChannel`, active config, authorization and matching addon. |
| Read-only creature statistics | Check NPC-add-temp permission, updater logs, required world columns, and module and addon versions. |
| Items tab missing | Item Maker config, installed addon/module versions, `.additem` and workspace permissions, hotfix schema. |
| Equipment Appearance shows manual donor controls while Inventory Icon has Browse | Check **Connection → Test Connection** for server module 0.2.10 or later. [Equipment browser version check](WoWEditor-Item-Maker.md#recovery-and-diagnostic-commands) |
| Manual SQL fails | Correct configured database, existing schema, privileges and exact error. Stop on collisions. |
| Native item data pending | Allow hotfix delivery, then check the actual tooltip and optional hotfix trace. A cached record can render without a fresh request. |
| Publication reply lost | Use **Retry Publish** for the same draft. Search **Custom** before creating another draft. |
| Durable item but incomplete runtime registration | Follow the reported recovery procedure. Restart worldserver and recover the existing ID. |
| Diagnostic trace missing | Restart the client after `.toc` changes. Use `/westattrace on` before reproducing a creature stat issue, then log out or run `/reload` to save the trace. |

See [Architecture](WoWEditor-Architecture.md) for technical constraints and the feature-specific documentation linked from the [index](WoWEditor-Index.md).

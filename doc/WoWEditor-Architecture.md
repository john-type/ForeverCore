# WoWEditor architecture

This guide describes the implementation at revision [`18cae197`](https://github.com/john-type/ForeverCore/commit/18cae197371b4e7b9a9b804490ac9cb29251a9fc). See [Status](WoWEditor-Status.md) for live acceptance coverage.

## System overview

```mermaid
flowchart TD
    A[WoW Forever Lua addon] -->|Bounded addon requests| B[WoWEditor C++ module]
    B --> C[Authorization, validation and catalogs]
    C --> D[Creature placement and overrides]
    C --> E[Item compilation and publication]
    D --> F[(World database)]
    D --> H[ForeverCore world objects]
    F -->|Load at startup| H
    E --> G[(Hotfix database)]
    E --> I[Native DB2 records and item templates]
    G -->|Load at startup| I
    H --> J[Native game client]
    I -->|Native hotfix delivery| J
    I --> K[Native inventory path]
    K --> L[(Character database)]
```

The editor uses an in-game Lua addon and an optional ForeverCore module built with `BUILD_WOW_EDITOR`. The server authorizes requests, calculates native values, and owns persistence and world mutations. Native gameplay consumes published content independently of the authoring switches.

## Source organization

| Area | Source |
| --- | --- |
| Build and entry points | [`CMakeLists.txt`](../src/modules/WoWEditor/CMakeLists.txt), [`WoWEditorScripts.cpp`](../src/modules/WoWEditor/WoWEditorScripts.cpp) |
| Request envelope and operation routes | [`WoWEditorProtocol.cpp`](../src/modules/WoWEditor/WoWEditorProtocol.cpp) |
| Creature catalogs and inspection | [`WoWEditorCatalog.cpp`](../src/modules/WoWEditor/WoWEditorCatalog.cpp), [`WoWEditorInspectorCombat.cpp`](../src/modules/WoWEditor/WoWEditorInspectorCombat.cpp), [`WoWEditorInspectorSpawn.cpp`](../src/modules/WoWEditor/WoWEditorInspectorSpawn.cpp) |
| Creature placement and world persistence | [`WoWEditorPlacement.cpp`](../src/modules/WoWEditor/WoWEditorPlacement.cpp), [`WoWEditorPersistence.cpp`](../src/modules/WoWEditor/WoWEditorPersistence.cpp) |
| Item draft and native armor calculation | [`WoWEditorItemDraft.cpp`](../src/modules/WoWEditor/WoWEditorItemDraft.cpp), [`WoWEditorArmor.cpp`](../src/modules/WoWEditor/WoWEditorArmor.cpp) |
| Item publication, catalog, native reads and grants | [`WoWEditorItemMaker.cpp`](../src/modules/WoWEditor/WoWEditorItemMaker.cpp), [`WoWEditorItemCatalog.cpp`](../src/modules/WoWEditor/WoWEditorItemCatalog.cpp), [`WoWEditorItemNative.cpp`](../src/modules/WoWEditor/WoWEditorItemNative.cpp) |
| Addon transport, workspaces and controls | [`addon/WoWEditor`](../src/modules/WoWEditor/addon/WoWEditor) |
| Tests | [`src/modules/WoWEditor/tests`](../src/modules/WoWEditor/tests) |

## Communication and authorization

The addon uses the `WoWEditor` prefix, character-to-self whispers, and protocol version 1. An eight-digit lowercase hexadecimal request ID correlates replies. The server checks the whisper channel, recipient, request prefix, authenticated session, and permissions. The addon checks sender, distribution, request ID, protocol version, and reply shape. [Server hook](../src/modules/WoWEditor/WoWEditorScripts.cpp) · [Addon transport](../src/modules/WoWEditor/addon/WoWEditor/WoWEditor.lua)

```text
Q|1|a17f0001|HELLO
R|1|a17f0001|OK|0.2.10|HELLO
```

Control requests are limited to 64 bytes and editor requests to 240 bytes. A reply value can occupy up to 200 bytes inside its envelope. Catalog pagination, escaping, and staged text fit records within these bounds. Capability replies let the addon enable features supported by the running server, configuration, and schema. [Protocol implementation](../src/modules/WoWEditor/WoWEditorProtocol.cpp)

The shared workspace requires GM security and NPC-add permission. Item Maker requests independently require GM security and `.additem` permission. The server advertises Item Maker when its authoring switch, schema, and catalog are ready. NameProbe and the original ItemProbe have separate opt-in switches for diagnostics. [Dispatch and availability checks](../src/modules/WoWEditor/WoWEditorScripts.cpp) · [Configuration](../src/modules/WoWEditor/conf/woweditor.conf.dist)

### Item operations

`GET_ITEM_MAKER_CAPABILITIES` advertises the available operations.

| Operation | Purpose |
| --- | --- |
| `ITEM_CATALOG` | Read a page of the Original or Custom library |
| `ITEM_DETAIL`, `ITEM_DETAIL_TEXT` | Read loaded item values and flavor text |
| `ITEM_DONORS` | Read compatible donors and check the active donor against the selected armor type and slot |
| `ITEM_APPEARANCES` | Search and browse compatible equipment looks with offset, total, and revision |
| `ITEM_ICONS` | Read or search unique inventory icons from loaded items across classes and slots |
| `ITEM_PREVIEW` | Validate numeric draft fields and calculate armor, icon, and maximum durability |
| `ITEM_TEXT` | Stage a bounded name or flavor-text field |
| `ITEM_PUBLISH`, `ITEM_PUBLISH_STATUS` | Submit publication and recover its result |
| `ITEM_CANCEL` | Discard staged text when the draft can still be canceled |
| `ITEM_GRANT` | Grant a published Custom item through the native inventory path |

The server stages text under the authenticated account and publication key. The addon generates a 16-digit hexadecimal key. Diagnostic chat commands accept letters, digits, dashes and underscores in keys up to 48 bytes. Durable receipts bind the account, key, and normalized draft to the allocated item ID. SavedVariables help the addon resume checking a pending publication. The ownership table supplies the durable result. [Draft handling](../src/modules/WoWEditor/WoWEditorItemDraft.cpp) · [Publication and diagnostic commands](../src/modules/WoWEditor/WoWEditorItemMaker.cpp)

Donor reads use the same native appearance checks as armor compilation. The request carries armor subclass, inventory slot, offset, catalog revision, and candidate donor ID. Replies return a page of item IDs, icons, and names along with the candidate when it matches. The addon can retain that donor or choose a replacement from the first page without staging a publication. [Donor catalog](../src/modules/WoWEditor/WoWEditorItemCatalog.cpp) · [Armor compiler](../src/modules/WoWEditor/WoWEditorArmor.cpp)

The equipment browser sends armor subclass, inventory slot, offset, catalog revision, and an escaped query to `ITEM_APPEARANCES`. Text searches check the localized and base item names associated with each compatible appearance. An exact item ID finds its eligible appearance, including items grouped with another donor in the unfiltered list. Results report the total count and fit the existing response budget. The icon grid and equipment list share a client cache and viewport paging implementation. [Catalog](../src/modules/WoWEditor/WoWEditorItemCatalog.cpp) · [Browser](../src/modules/WoWEditor/addon/WoWEditor/WoWEditorItemIcons.lua)

Blizzard's inventory button uses a larger canvas for its quickslot texture. WoWEditor draws each icon from its native FileDataID at full texture coordinates and aligns Blizzard's `WhiteIconFrame` to the same bounds. The selected icon and both browsers share that layout. [Blizzard item button](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_ItemButton/Shared/ItemButtonTemplate.xml#L42) · [Item art helper](../src/modules/WoWEditor/addon/WoWEditor/WoWEditorItemArt.lua)

Icon queries use offset, catalog revision, and an escaped name or exact FileDataID. Groups include all loaded item names associated with an icon. Servers advertising `ITEM_ICONS` accept a final inventory icon FileDataID on draft previews and publication. The compiled record stores it in `Item.IconFileDataID`. The equipment donor still supplies `ItemModifiedAppearance.ItemAppearanceID`. A different icon is part of the versioned receipt, and a draft that uses the donor's own icon retains its original receipt representation. Both choices use the existing transaction and schema. [Catalog](../src/modules/WoWEditor/WoWEditorItemCatalog.cpp) · [Draft handling](../src/modules/WoWEditor/WoWEditorItemDraft.cpp)

## Creature persistence and statistics

An editor save creates a row in `creature` for an individual spawn of an existing creature template. The spawn GUID identifies the overrides. The core continues to use the template for shared attributes such as AI. [World persistence](../src/modules/WoWEditor/WoWEditorPersistence.cpp)

### World schema

`woweditor_creature_stat_override` stores nullable per-spawn overrides.

| Group | Columns |
| --- | --- |
| Identity | `guid` |
| Scalar values | `level`, `maxHealth`, `maxMana`, `armor` |
| Lifecycle | `corpseDecaySeconds` |
| Combat | `meleeDamageMinX100`, `meleeDamageMaxX100`, `meleeAttackTimeMs` |
| Level interval | `levelMin`, `levelMax` |
| Health endpoints | `healthAtMinLevel`, `healthAtMaxLevel` |
| Mana endpoints | `manaAtMinLevel`, `manaAtMaxLevel` |
| Armor endpoints | `armorAtMinLevel`, `armorAtMaxLevel` |

`NULL` inherits the native value. Zero remains an explicit value for fields that allow it, including mana and armor. A custom level interval can roll a new level when the creature is created or respawns. The chosen level drives the native values for untouched stats. When health, mana, or armor has at least one authored endpoint, the server resolves an inherited endpoint at its own level and interpolates between the two values. For a nonzero span, the implementation clamps the sampled level and uses integer arithmetic with a wide intermediate. [Spawn stat application](../src/server/game/Entities/Creature/Creature.cpp) · [Interpolation](../src/server/game/Entities/Creature/CreatureSpawnStatOverrides.h)

```text
span = highLevel - lowLevel
offset = clamp(level, lowLevel, highLevel) - lowLevel
result = (lowValue * (span - offset) + highValue * offset + floor(span / 2)) / span
```

Fixed levels require compatible endpoints. The confirmed placement also supplies map and area context for native calculations, including ContentTuning where applicable. Imported `creature_classic_melee` values apply for qualifying native levels. Authored level overrides use the class-level or DB2 fallback path. A custom melee damage pair applies across the level range. Combat auras, mitigation, critical hits, and crushing blows affect live results, and `.npc info` armor includes active modifiers. [Creature combat and stat checks](WoWEditor-Spawn-Stats.md)

`creature.spawntimesecs` stores the respawn delay. The separate corpse decay override applies within the core’s corpse eligibility rules. [Spawn and corpse inspection](../src/modules/WoWEditor/WoWEditorInspectorSpawn.cpp)

### Native creature names

`woweditor_spawn_name` stores reserved identities and active spawn bindings. The native unit field `SpellOverrideNameID` references a `SpellOverrideName` DB2 record. During preview the server offers a private native hotfix to the owner and waits for a matching response to be queued before applying the name to the marker. A named save persists that prepared record, and later logins receive public names through the native manifest. The server can observe queued responses. The client’s nameplate, target frame, or tooltip confirms rendering. Deleted names retain reserved identities because the client may cache them. [Name behavior and testing](WoWEditor.md#save-an-individual-creature-name) · [Native hotfix handler](../src/server/game/Handlers/HotfixHandler.cpp)

## Item publication

### Native records and derived values

| Record | Responsibility |
| --- | --- |
| `Item` | Class, subclass, inventory type and icon |
| `ItemSparse` | Text, quality, levels, stat allocation, binding and price |
| `ItemModifiedAppearance` | Links a new item to an existing `ItemAppearance` |
| `hotfix_data` | Identifies three individual hotfix pushes for the records above |

The equipment donor provides existing visual assets and a default icon when a draft omits an explicit icon. The compiler checks the donor type and slot, validates explicit icons against loaded item data, and checks the other draft fields. Native armor uses `ItemArmorQuality`, `ItemArmorTotal`, and `ArmorLocation`. Armor authoring currently covers ordinary armor with compatible donors. Shields, weapons, and new visual assets are outside its scope. [Armor compiler](../src/modules/WoWEditor/WoWEditorArmor.cpp)

Native stat allocation starts with `StatPercentEditor × property points / 10000`. The core selects property points using the item level, quality, slot, and subclass. It also applies native modifiers and rounding, including applicable stamina scaling. The compiler tests whether the requested whole-number attributes can be represented exactly. Item level and required level are independent settings. Game-balance recommendations would require separate calibration against comparable equipment. [Stat encoding and preview calculations](../src/modules/WoWEditor/WoWEditorArmor.cpp)

### Ownership and allocation

The hotfix installer creates two InnoDB tables. [Item Maker hotfix installer](../sql/manual/woweditor/item_maker/install_hotfixes.sql)

- `woweditor_item` records the item ID, modified appearance ID, first push and unique-seed IDs, creator account, request key, origin, donor ID, optional maximum durability override, normalized draft, and creation time. Its unique keys protect identities and account-scoped publication receipts.
- `woweditor_item_allocator` stores the next candidates for item, appearance, push, and seed IDs in a singleton row. The initial item and appearance candidates are 399600. The installer preserves allocation progress, and publication checks each candidate for collisions.

The Custom library uses verified ownership metadata. Original contains loaded items outside that library. Adoption verifies the two historical glove experiments before adding ownership metadata. Their legacy cleanup scripts guard adopted rows. At startup the core reapplies explicit Custom durability after the Classic durability rules. Adopted items keep their existing durability sources. [Ownership and adoption](../src/modules/WoWEditor/WoWEditorItemMaker.cpp) · [Startup durability loading](../src/server/game/Globals/ObjectMgr.cpp)

### Publication and recovery

1. Authorize the request, normalize the draft, and compile validated native rows.
2. Check for a receipt under the account and request key. An identical draft resolves to the existing ID. A different draft using that key is rejected.
3. Check loaded and persistent data for collisions, then advance the allocator and write the ownership receipt, three native rows, and three manifest rows in one hotfix database transaction.
4. Read back the committed rows before live activation. A lost transaction acknowledgment is resolved using the durable receipt.
5. On the world thread before map updates, register the immutable DB2 records, text, default appearance link, and native item template. The runtime registries keep these rows alive while existing core readers use stock data.
6. Add the item to Custom and offer the native rows to connected sessions. Later logins get published rows in the full manifest. The live transport batches and paces offers per realm session and tracks the exact queued row responses. Native tooltip or item use is the client-side confirmation.
7. Grant a copy only through the separate `ITEM_GRANT` operation. It checks Custom membership and uses a short-lived, character-scoped nonce receipt to prevent a repeated request from adding another copy.

When live registration fails after a durable commit, recover the same publication key after restarting through the native loaders. The existing receipt identifies the saved item. Preserve item definitions together with the player inventories that reference them when backing up or restoring a realm. [Publication controller](../src/modules/WoWEditor/WoWEditorItemMaker.cpp) · [Native grants](../src/modules/WoWEditor/WoWEditorItemNative.cpp) · [Installation and recovery](WoWEditor-Installation.md#8-rebuilding-versus-restoring-content)

The runtime integration uses [ObjectMgr](../src/server/game/Globals/ObjectMgr.cpp), [DB2Store](../src/server/shared/DataStores/DB2Store.h), [DB2Stores](../src/server/game/DataStores/DB2Stores.cpp), [HotfixHandler](../src/server/game/Handlers/HotfixHandler.cpp), and [TransmogMgr](../src/server/game/Transmog/TransmogMgr.cpp).

Published items are read-only in this release. The client caches definitions, and character inventories reference stable item IDs. Edit and delete support would require a policy for cached records, inventory references, and retirement.

## Extending native publication

Spells require dependency validation and `SpellInfo` processing. Quests, recipes, and environmental records use their own caches and lifecycles. A proof of concept for each type should show safe native registration, durable recovery, and actual client use. New art assets require a separate client-asset path.

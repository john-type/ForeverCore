# User manual

This manual covers addon **0.2.11** and server module **0.2.10**. The realm operator reported live tests of the independent inventory icon and equipment appearance controls. The updated icon rendering and continuous equipment list still need in-game acceptance. [Verification status](WoWEditor-Status.md) · [Installation](WoWEditor-Installation.md)

## Opening the workshop

Log in to the test realm using an authorized GM account. Type `/we` or `/woweditor`. Verify the connection, then choose **Creatures** or **Items** in the workspace. **Items** appears when the server and account have Item Maker access. Window position, model docking, and model visibility are local preferences. Switching to **Items** hides the companion model temporarily and preserves your Creature placement.

Use the editor on a development realm and keep administrative test grants separate from ordinary character progression.

## Creature Editor

### Select and place a creature

1. Search the creature catalog by name or entry ID. Choose a template and, where available, a display ID. Inspect the 3D model in the companion window, which can be detached and resized.
2. Adjust the **General** properties as needed. Choose **Preview NPC** while solo and out of combat on an outdoor map. The temporary marker is private to the placement session. Saving requires the ordinary unphased map context.
3. Open **Position** to move the marker forward or backward, sideways, and vertically, or to rotate it. The horizontal sliders cover ±50 yards. Exact fields and **Precision Buttons** can move up to ±100 yards per horizontal axis, subject to server terrain and visibility checks. Elevation measures 0–10 yards above local ground. **Reset Position** restores the original position and facing.
4. Click **Save** to create the persistent spawn. Record the returned spawn ID when testing. **Cancel** discards unsaved placement changes. To remove an eligible spawn, target it, click **Delete Spawn**, and verify its identity in the confirmation window before proceeding.

Saving creates a new individual spawn that uses the selected creature template. Confirmed overrides can be reused for another placement of the same template. Switching templates loads the new template's defaults.

### General properties

| Property | Meaning |
| --- | --- |
| Name | An optional individual name in the editable parchment heading. Use up to 48 ASCII letters, spaces, apostrophes, and hyphens, including at least one letter and no spaces at either end. A blank field inherits the template name. |
| Level | Inclusive spawn-level interval. Equal endpoints specify a fixed level. |
| Health, Mana, Armor | Values at the minimum and maximum possible levels. Each override depends on the creature's actual spawn level. Untouched values follow the native calculations. |
| Melee Damage | Minimum and maximum base damage per ordinary hit. Explicit damage overrides apply across the configured level interval. |
| Attack Speed | Base melee swing interval in seconds. Lower means faster. |
| Respawn Time | Configured delay before an eligible creature returns. |
| Corpse Decay Time | How long a corpse may remain before disappearing. |

The golden pencil marks a customized property. The corresponding **Reset** removes a row's overrides. **Reset to Default** restores the inherited settings for the draft. Edit either endpoint separately and press Enter or leave the field to commit it. Correct any invalid values and let the editor finish validation before saving.

Select Defias Pillager (589), set **Level** to 14–16 and **Health** to 300–500, and leave **Mana** and **Armor** inherited to try the following example. These are the expected combinations from the repository's Classic seed data. [Classic stat seed](../sql/custom/world/2026_10_11_11_world_classic_creature_stats.sql)

| Spawned level | Health | Mana | Base armor |
| --- | ---: | ---: | ---: |
| 14 | 300 | 710 | 322 |
| 15 | 400 | 790 | 340 |
| 16 | 500 | 856 | 360 |

The server rolls a level within the saved interval each time the live creature is created. Authored endpoints interpolate at that level. Untouched statistics follow the native curve. Local realm settings and combat auras may change observed values. Frost Armor, for example, increases a Pillager's current armor beyond its base armor.

When inherited damage differs across the possible levels, the melee level selector samples the per-hit range for one level. Use the two **Level** fields to change the spawn interval. Customizing Level can switch ForeverCore from imported creature-specific hit values to its class-level formula. To override per-hit damage, edit the two **Melee Damage** fields.

Respawn and corpse decay are separate. A respawn timer may expire while the corpse remains, and an ordinary outdoor spawn can still be blocked from returning until its corpse disappears.

### Verify a saved spawn

Target the correct spawn and use `.npc info` to inspect its entry, spawn ID, level, health, and current armor. Compare the native target frame or tooltip with the custom name you entered. The command can still display the original template name. Use this command to check maximum mana.

```lua
/run print(UnitPowerMax("target", 0))
```

Compare base statistics out of combat and account for any active buffs. Check persistence after death and respawn, grid reload, and server restart when validating a new feature. [Creature statistics reference](WoWEditor-Spawn-Stats.md) · [Naming reference](WoWEditor.md#save-an-individual-creature-name)

## Item Maker

### Browse and start a draft

**Original** lists loaded items outside Item Maker's ownership, including Vanilla and Forever content. **Custom** lists items registered as editor-owned. Browse both libraries in read-only mode and search by name or item ID. **New Item** starts a draft. **Use as Template** copies supported armor into a separate draft that gets its own item ID on publication.

The current interface authors ordinary cloth, leather, mail, and plate armor. The slot choices are Head, Shoulders, Chest, Waist, Legs, Feet, Wrists, Hands, Back, and Robe. The chosen combination needs native armor data and a compatible donor of the same armor type and slot. Weapons, consumables, ammunition, and spell effects are outside the current authoring scope.

### General

Set the item name, quality, armor type, slot, item level, required level, binding, durability, vendor sell price, and flavor text. Item level affects native calculations. Required level controls eligibility independently. An empty **Durability** field uses the native default. Enter the sell price in copper. Name and flavor text can contain up to 64 and 96 UTF-8 bytes, respectively. Use text without control characters or vertical bars.

### Stats and Appearance

Use **Add Stat** to add Strength, Agility, Stamina, Intellect, or Spirit. Enter whole-number amounts and use **Remove** to drop an attribute. The server calculates native armor from item level, quality, armor type, and slot. Correct the draft if validation reports values that the native item tables cannot represent. An integrated balance calculator is planned.

The **Appearance** tab gives the two visuals their own Browse buttons.

- **Inventory Icon** opens a scrollable icon grid. Search by an associated item's name or an icon ID. Each icon appears once per FileDataID, and you can choose icons associated with any item class or slot. Changing the icon leaves the equipment appearance in place.
- **Equipment Appearance** lists appearances compatible with the current **Armor Type** and **Slot**. Use the mouse wheel or scrollbar to browse, or search by name or item ID. The list shows the visible range and total results, with one row per matching equipped appearance. New drafts get a compatible appearance and borrow its icon as a starting point. Changing type or slot keeps the appearance if it fits or selects a replacement. The inventory icon keeps its own selection.

If the equipment list is empty, choose another armor type or slot to enable publishing.

Hover over **Preview Tooltip** or click it to keep the preview open. The **Draft Preview** shows the server-validated draft in the editor. The native item tooltip becomes available after publication and delivery. **Cancel** abandons an unpublished draft.

### Publish and obtain a test copy

1. Check the draft preview, then click **Publish**. Wait for **Published** and note the new ID. The persistent definition appears in **Custom**. Use the separate inventory action when you want a copy.
2. Open **Preview Tooltip** on the published entry to see the genuine native item tooltip. If it is waiting for native data, allow delivery to complete.
3. **Add to Inventory** enables when the client loads the native link. It grants one copy to the current authorized GM. Make room if bags are full. If the response is interrupted, inspect the bags before retrying. A prompt retry in the same session can reuse the grant receipt.
4. Verify the real item tooltip, appearance, binding, stats, and chat link. The published definition remains available after you remove a test copy. Published entries are read-only in this release.

If a publication reply is interrupted, use **Retry Publish** for the same draft. After logout or reload, reopening Items can recover a pending publication saved by the addon. If a crash prevented local state from being written, search Custom before recreating it. When a durable database commit succeeds but runtime registration is incomplete, restart and recover the same item ID.

### Example draft

| Field | Value |
| --- | --- |
| Name | Willowhide Gloves (choose a fresh test name) |
| Quality / Type / Slot | Uncommon / Leather / Hands |
| Item level / Required level | 13 / 10 |
| Donor | Fine Leather Gloves (2312) |
| Binding | On equip |
| Strength / Stamina | +2 / +3 |
| Durability | 37 |
| Sell price | 123 copper |
| Flavor text | Soft as bark after rain. |

On the 71037 data, this technical test profile should yield 41 base armor. Verify both the draft preview and the native tooltip in game. [Item Maker test profiles](WoWEditor-Item-Maker.md#publish-and-verify-two-items-in-one-session)

## Diagnostic commands

Use these Item Maker diagnostic commands on an authorized test realm, with or without the graphical interface.

```text
.woweditor itemmaker list 399589
.woweditor itemmaker status 399589
```

Substitute the actual custom item ID. The status command reports server-side delivery activity. Open a native item link or bag tooltip to check what the client rendered, including when it used cached data. Leave NameProbe and ItemProbe off during normal authoring. [Item Maker recovery and diagnostic commands](WoWEditor-Item-Maker.md#recovery-and-diagnostic-commands)

## Design boundaries

Publishing creates a reusable item definition. Gameplay rewards and loot assignment remain separate from this workflow. Creature template creation, quest authoring, spell creation, custom loot editing, and environmental editing remain on the roadmap. [Roadmap](WoWEditor-Roadmap.md)

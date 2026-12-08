# WoWEditor Item Maker

Open `/we` and select **Items** to browse the realm’s items and publish new armor. **Original** lists loaded items outside the Item Maker library. **Custom** lists published items and any earlier experiments the realm has adopted. Both libraries open in read-only mode. **Use as Template** copies supported armor into a new draft with its own item ID on publication.

## Install on a test realm

1. Update your checkout to the current `woweditor` branch. Stop worldserver and back up the hotfixes, world, and character databases. In the **hotfixes** database named by your realm’s `HotfixDatabaseInfo`, apply the Item Maker installer. It creates the ownership and allocation tables. Running it again preserves the allocator’s progress. [Hotfix database installer](../sql/manual/woweditor/item_maker/install_hotfixes.sql)
2. Rebuild and deploy worldserver with `BUILD_WOW_EDITOR=ON`. Set `WoWEditor.Enable = 1` and `WoWEditor.ItemMaker.Enable = 1` in the active `worldserver.conf.d/woweditor.conf`. Keep `AddonChannel = 1` in the realm’s main `worldserver.conf`. Start worldserver and check that the startup log names the active `woweditor.conf`. The name and item probe switches can stay off. [Worldserver build instructions](WoWEditor.md#download-and-build-the-module) · [Configuration template](../src/modules/WoWEditor/conf/woweditor.conf.dist)
3. Exit WoW Forever and replace the entire `_forever_/Interface/AddOns/WoWEditor` folder with the updated addon. The updated appearance controls use addon **0.2.11** and server module **0.2.10** with the existing Item Maker schema. Log in with a GM who can use the existing NPC-add commands for the shared workspace and `.additem` for Item Maker. If **Items** is missing, check both permissions, the running worldserver version, the config switches, and the hotfix database install. [Addon installation](WoWEditor.md#install-and-test-the-addon)

## Make and preview an item

1. Search **Original** or **Custom** by name or item ID. Click a result to inspect it. Click **New Item** to start a draft, or **Use as Template** to copy the supported armor properties from a compatible result.
2. In **General**, set the name, quality, armor type, equipment slot, item level, required level, binding, durability, sell price in copper, and optional flavor text. An empty **Durability** uses the native default for the chosen armor. Names accept up to 64 UTF-8 bytes and flavor text accepts up to 96. Control characters and vertical bars are excluded.
3. In **Stats**, click **Add Stat** to choose Strength, Agility, Stamina, Intellect, or Spirit and enter a whole-number amount. Use **Remove** to drop a stat. The **Armor** value comes from the server’s native item tables. Change the item level, type, slot, or quality to change the base armor. If the preview rejects an attribute as unrepresentable, adjust its amount or item level.
4. In **Appearance**, browse **Equipment Appearance** for compatible looks, then browse **Inventory Icon** for the bag and tooltip icon. Scroll the equipment list with the wheel, scrollbar arrows, or thumb, or search by name or item ID. Search the icon grid by an associated item name or icon ID. Verify that scrolling preserves the equipment selection. Change the armor type or slot and check that the equipment appearance adapts while the icon keeps its selection. If no compatible equipment appearance exists, **Publish** stays disabled.
5. Hover over **Preview Tooltip**, or click to keep it open. **Draft Preview** shows the draft in the editor. Click **Cancel** before publishing to discard the draft. [Item Maker source](../src/modules/WoWEditor/addon/WoWEditor/WoWEditorItemMaker.lua) · [Inspector controls](../src/modules/WoWEditor/addon/WoWEditor/WoWEditorItemInspector.lua)

## Publish and verify two items in one session

Use these two example profiles on a test realm with the Forever `1.60.1.71037` item data. Both are **Uncommon** leather **Hands** armor with **On equip** binding. Start a fresh draft for each profile. If your realm already contains one of the examples, choose a distinct test name to make it easy to find the newly allocated item.

| Draft name | Donor item | Item level | Required level | Expected tooltip stats | Durability | Sell price | Flavor text |
| --- | --- | ---: | ---: | --- | ---: | ---: | --- |
| Alderhide Gloves | Fine Leather Gloves (2312) | 13 | 10 | 41 Armor, +2 Strength, +3 Stamina | 37 | 123 copper | Soft as bark after rain. |
| Hearthwork Gloves | Forest Leather Gloves (3058) | 14 | 11 | 43 Armor, +4 Agility, +2 Stamina | 52 | 234 copper | Warm hands make light work. |

The donor column identifies the stock asset references. For the first draft, try selecting the equipment look and the icon from different items. Verify the chosen icon in the bags and the chosen appearance when the gloves are equipped.

1. Check **Preview Tooltip** for the first draft, then click **Publish**. Wait for **Published** and record the item ID. Item Maker selects the new entry in **Custom** in read-only mode. Check your bags before clicking **Add to Inventory** to confirm that publication created only the item definition.
2. Click **New Item** and make the second profile in the same session. Confirm that it has a different ID and that both IDs can be opened in **Custom** with their own values. Search **Original** for donors 2312 and 3058 and check their names, stats, and item IDs against the original item links.
3. Select the first Custom item and click **Preview Tooltip** again to open the client’s native tooltip. If it says **Waiting for native item data**, give the client a moment to load the item. **Add to Inventory** enables when the native link is available for the new item. Click it once per item to add one copy to the current GM character. Full bags leave the item published so you can make room and try again. If the reply times out, check your bags. Another click shortly afterward in the same session retries the same grant.
4. Hover over each copy in your bags, then shift-click it into chat and open the sent link. Compare the real tooltip’s name, icon, armor, attributes, binding, full durability, flavor text, and sell price with the table. The bag tooltip and chat link exercise the client’s native item data directly.
5. On a character who can wear the gloves, record the character sheet with the Hands slot empty and buffs removed. Equip one pair at a time. Check the worn appearance, the change to **Soulbound**, and the change in attributes and armor. Hearthwork’s **43 Armor** is the item’s value. The character sheet can gain **51 Armor** before other modifiers because its **+4 Agility** adds another 8. Check sell price on an undamaged item because a vendor can deduct repair costs.

## Verify a later login without the addon

On the GM, mail a fresh copy of each test item to an offline normal character with `.send items CharacterName "Item Maker test" "Test armor" <item-id>`. This requires the normal mail command permission. Log out and sign in as that character with WoWEditor disabled or absent. The native login data supplies the definitions. Check bag tooltips, chat links, binding, stats, and worn appearances again.

Log the character out to save inventory. On the test realm, restart worldserver with `WoWEditor.ItemMaker.Enable = 0`. Check both items again, including their exact maximum durability. The flag controls editor authoring, inventory grants, and editor library requests. Published native definitions load independently of it. Simultaneous multiplayer verification with an already connected second client is deferred.

## Recovery and diagnostic commands

If **Equipment Appearance** shows **Donor Item ID** and **Use Selected** while **Inventory Icon** still has **Browse**, open **Connection → Test Connection**. Server module 0.2.9 supports the icon catalog, and addon 0.2.11 shows the manual equipment controls with that version. The scrolling equipment catalog starts in module 0.2.10. On Windows, run `Get-Process worldserver | Select-Object Id, Path` in PowerShell while the realm is running to identify the executable to replace. Build the `worldserver` target, stop the realm, deploy the new executable, restart, and check the reported module version before reopening a draft. [Build and deployment instructions](WoWEditor-Installation.md#2-obtain-and-build-the-source)

If a publish reply is interrupted, use **Retry Publish** on the same draft. After logout or `/reload`, reopening **Items** can recover a pending publication saved by the addon. The server uses the same request key to return the existing ID. If the client crashes before writing its saved variables, search **Custom** for the name before recreating the draft. If **Retry Publish** reports that live registration was incomplete after a database commit, restart worldserver and check that same publication again.

The optional diagnostic commands use the existing GM and `.additem` authorization and can run with the addon absent.

- `.woweditor itemmaker list <item-id>` searches **Custom** by ID.
- `.woweditor itemmaker status <item-id>` can show whether the server queued all three native hotfix responses for this session. Cached records may need no new response. Open a real item link or bag tooltip to verify what the client applied.
- `.woweditor itemmaker publish alder-first 1 13 10` and `.woweditor itemmaker publish hearth-first 2 14 11` publish the same two sample profiles from chat. Wait for each success. Repeat an interrupted command with the same key and arguments to find the existing receipt.
- For realms with the earlier experiments already installed, `.woweditor itemmaker adopt briarwood` and `.woweditor itemmaker adopt oakwood` register those verified items in **Custom** under their existing IDs, 399589 and 399590. The commands add ownership metadata. Their legacy cleanup scripts guard adopted entries. [Briarwood Gloves](WoWEditor-Briarwood-Gloves.md) · [Oakwood Gloves](WoWEditor-Oakwood-Gloves.md)

Item Maker stores each publication receipt, three native item rows, and three hotfix identities in one InnoDB transaction. It verifies the records before making the item available live. Explicit maximum durability is stored in the ownership metadata and reapplied on startup. Use a realm backup for test rollback so the character inventories and their item definitions are restored together. [Publication source](../src/modules/WoWEditor/WoWEditorItemMaker.cpp)

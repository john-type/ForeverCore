# Item Maker publication milestone

This milestone gives GMs a native command to publish two armor examples in one session and a read-only catalog to check the result. **Original** contains the realm’s loaded unmanaged items. **Custom** contains confirmed, editor-owned items. The complete Item Maker interface follows the live test.

## Install on the test realm

1. Pull `woweditor`, stop worldserver, and back up the hotfixes, world, and character databases. In the **hotfixes** database named by `HotfixDatabaseInfo`, apply [install_hotfixes.sql](../sql/manual/woweditor/item_maker/install_hotfixes.sql). It creates the ownership table and allocator. Reapplying it keeps allocation progress.
2. Reconfigure and build worldserver with `BUILD_WOW_EDITOR=ON`, then deploy the executable. Set `WoWEditor.Enable = 1` and `WoWEditor.ItemMaker.Enable = 1` in your active `worldserver.conf.d/woweditor.conf`. You can leave `WoWEditor.NameProbe.Enable` and `WoWEditor.ItemProbe.Enable` off. Log in as a GM with `.additem` permission. The installed WoWEditor addon is optional for the tests below. [Build instructions](WoWEditor.md#download-and-build-the-module) · [Configuration template](../src/modules/WoWEditor/conf/woweditor.conf.dist)
3. If the two earlier experiments are installed, run `.woweditor itemmaker adopt briarwood` and `.woweditor itemmaker adopt oakwood`, waiting for each confirmation. These commands check the existing templates, models, hotfix rows, and durability. They add only ownership metadata. Check `.woweditor itemmaker list 399589` and `.woweditor itemmaker list 399590`. The records should be in Custom under their existing IDs. Player-owned copies keep their current durability and binding.

## Publish both items without leaving the session

1. Run `.woweditor itemmaker publish alder-first 1 13 10`. Wait for **Item Maker published** and record the item ID printed in chat. The command creates no inventory item.
2. In the same session run `.woweditor itemmaker publish hearth-first 2 14 11`. Wait for the second success and record the distinct item ID.
3. Run `.woweditor itemmaker list <item-id>` for each. The Custom catalog should find both immediately. Repeat the first publish command with its identical key and numbers. It should return the same item ID. Running it again with the same key and a different level should report that the key belongs to a different draft. Keep the same request key if chat delivery is interrupted or a database acknowledgment is lost.
4. Run `.woweditor itemmaker status <item-id>` for each. In this first session, wait for native hotfix responses to be reported as **sent**. Then run `.additem <item-id> 1`, check the actual tooltip, equip each from an empty Hands slot, and try a shift-click chat link. The status reports the server queuing all three replies. The real tooltip and worn appearance are the evidence that the client applied them.
5. Compare Briarwood, Oakwood, and a stock item already in your inventory. Verify their links and equip behavior. Check an existing custom creature name to verify the shared hotfix path still works.

| Item | Item level | Required level | Expected stats | Durability | Sell price |
| --- | ---: | ---: | --- | ---: | ---: |
| Alderhide Gloves | 13 | 10 | 41 Armor, +2 Strength, +3 Stamina | 37 | 123 copper |
| Hearthwork Gloves | 14 | 11 | 43 Armor, +4 Agility, +2 Stamina | 52 | 234 copper |

Both are uncommon leather gloves that bind on equip. Armor uses the Forever 71037 DB2 curves. On an unbuffed character with an empty Hands slot, Hearthwork should add **51 character-sheet Armor**, including **8** from Agility. The tooltip sell price is for the undamaged item. A vendor can deduct repair costs from a worn copy.

## Check later login and disabled authoring

From the GM account, use `.send items CharacterName "Item Maker test" "Test armor" <item-id>` to send a fresh copy to a normal character while they are offline. This allows testing with one client. After completing the uninterrupted publication tests, log in as that character with the addon disabled or absent. Check native tooltip, binding, durability, item link, and worn stats. The realm’s login manifest supplies the published definitions. The client may use a valid cached record instead of requesting it again.

Log out to save the inventory. Stop worldserver, set `WoWEditor.ItemMaker.Enable = 0`, and restart. Verify both items from the normal character again, including the exact custom maximum durability. The disabled setting closes authoring and editor catalog requests while native item loading remains active. An additional test with two simultaneous independent clients can happen later.

## Publication and recovery

The allocator reserves separate item, modified appearance, and manifest identities. Its compare-and-advance operation, ownership receipt, three native rows, and three `hotfix_data` records use the same InnoDB transaction. The receipt key is scoped to the author’s account and includes the normalized draft. The server reads back the exact records before exposing a template, and skips occupied candidates. Published records and their strings remain allocated for the process lifetime. Existing DB2 arrays and item templates keep their addresses.

Custom durability is owned by the hotfix metadata and loaded at startup after the existing Classic durability rules. The two manual glove experiments keep their original durability sources. Their legacy cleanup scripts refuse adopted entries. Published items are retained as native definitions so current inventory copies continue to load. If a late runtime failure occurs after the commit, the probe reports the existing durable ID and restart loads its native records. Retry with the same key when unsure.

`GET_ITEM_MAKER_CAPABILITIES` advertises `ITEM_CATALOG` to authorized GMs. `ITEM_CATALOG|CUSTOM|0|0|` returns the first page. `ORIGINAL` selects the stock library. Requests use the existing byte bounds and catalog revisions. Custom entries appear through this endpoint and the diagnostic `list` command as soon as publication succeeds.

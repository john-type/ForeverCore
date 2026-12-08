# Briarwood Gloves proof of concept

**Briarwood Gloves** is item **399589**, an uncommon pair of leather gloves for the Hands slot. It requires level **10**, binds on equip, and has **25** maximum durability. Its native tooltip should show **+3 Agility**, **+2 Stamina**, **41 Armor**, and **+1 Armor**, for a total item contribution of **42 Armor**. Its description is “Stitched by the craftsmen of Elwynn.”

The gloves reuse the green leather hands and lower-arm appearance of **Forest Leather Gloves (3058)**. The existing icon is `INV_Gauntlets_21` (file **132955**). The existing `ItemAppearance` record **64154** points to `ItemDisplayInfo` **10303**. [71037 donor item](https://forever.rexas.tools/api/db2/Item/record/3058?builds=wowf%401.60.1.71037) · [Appearance](https://forever.rexas.tools/api/db2/ItemAppearance/record/64154?builds=wowf%401.60.1.71037)

In the live Forever test, the native tooltip showed **41 Armor**. The extra point from `QualityModifier` was visible in the equipped stats only. Equipping raised Agility from **76 to 79**, Stamina from **113 to 115**, and character-sheet Armor from **171 to 219**. The native icon, uncommon quality, name, description, required level and 25 durability were also confirmed.

## Why these records are sufficient

- `ObjectMgr::LoadItemTemplates` pairs one `ItemSparse` record with an `Item` record at the same ID. `Item` supplies the class, subclass, slot, and icon. `ItemSparse` supplies the name, description, binding, required level, and stat allocations. The new `ItemModifiedAppearance` links the new item to the existing stock appearance. `HotfixData` advertises the three new records through the normal login hotfix handshake. [Item template loader](../src/server/game/Globals/ObjectMgr.cpp#L3844) · [Hotfix loader](../src/server/game/DataStores/DB2Stores.cpp#L1804) · [Client hotfix response](../src/server/game/Handlers/HotfixHandler.cpp)
- At item level **13**, the build 71037 `ArmorLocation` leather Hands multiplier is `0.1` and the uncommon multiplier is `1.0`. `ItemArmorTotal.Leather` is `405.47`, which rounds to **41** for this slot. The next level gives **43**. Using `QualityModifier = 1` adds the separate native **+1 Armor** line. Both lines count toward equipped armor. This uses the item’s own fields and the stock armor tables. [Armor calculations](../src/server/game/Entities/Item/ItemTemplate.cpp#L150) · [71037 armor data](https://forever.rexas.tools/api/db2/ItemArmorTotal/record/13?builds=wowf%401.60.1.71037)
- `RandPropPoints.GoodF[1]` is **2** for uncommon Hands at item level 13. ForeverCore multiplies each `StatPercentEditor` allocation by this budget and divides by 10,000. Allocations `15000` and `10000` give **3 Agility** and **2 Stamina**. The Hands stamina multiplier is **1** at that level. The SQL leaves sockets, scaling curves, and effect links empty. [Classic item conversion](../tools/classic_items/README.md) · [71037 stat budget](https://forever.rexas.tools/api/db2/RandPropPoints/record/13?builds=wowf%401.60.1.71037) · [71037 stamina table](https://forever.rexas.tools/api/file/1980632/raw?b=wowf%401.60.1.71037)
- One world row in `classic_item_durability` sets the maximum to **25** after the template loads. The native owned item carries its current and maximum durability. Check this on an inventory or equipped item. [Durability override](../src/server/game/Globals/ObjectMgr.cpp#L3987) · [Item creation](../src/server/game/Entities/Item/Item.cpp#L543)

The checked 71037 client data has no `Item` or `ItemSparse` at **399589** and no `ItemModifiedAppearance` with that record ID or linked item ID. This also exceeds the highest baked IDs in all three tables. The IDs and pushes were checked against the branch’s shipped hotfix SQL. Your private databases may contain additional rows, so each installer checks for conflicts before inserting. `VerifiedBuild = 71037` records the data source. ForeverCore loads positive hotfix rows at startup for the configured realm, so use the hotfix database of your test realm. [71037 Item check](https://forever.rexas.tools/api/db2/Item/record/399589?builds=wowf%401.60.1.71037) · [71037 ItemSparse check](https://forever.rexas.tools/api/db2/ItemSparse/record/399589?builds=wowf%401.60.1.71037)

## Install on the test realm

1. Pull `woweditor` and confirm the database names in `worldserver.conf` under `HotfixDatabaseInfo`, `WorldDatabaseInfo`, and `CharacterDatabaseInfo`. Stop worldserver and back up those databases. The experiment uses the existing ForeverCore schema and executable. Its SQL lives outside the automatic update paths.
2. In the character database, run `SELECT guid, owner_guid FROM item_instance WHERE itemEntry = 399589;`. Continue when this returns zero rows. If using a client or extracted server DB2 build other than the checked build **1.60.1.71037**, check the two item IDs and the modified appearance ID and item link in that build first.
3. Run [install_hotfixes.sql](../sql/manual/woweditor/briarwood_gloves/install_hotfixes.sql) in the **hotfixes** database. Proceed when it reports `Installed Briarwood Gloves hotfixes (399589).`
4. Run [install_world.sql](../sql/manual/woweditor/briarwood_gloves/install_world.sql) in the **world** database. Proceed when it reports `Installed Briarwood Gloves durability (399589).` If either script reports a collision, stop. If you already successfully ran the other script in this attempt, reverse only that script with its matching uninstall file. Each script runs its own transaction. When importing from a terminal, use MySQL’s default stop-on-error behavior.
5. Start worldserver and log in. The proof of concept needs the native client and existing GM commands. The WoWEditor addon is optional and can be disabled for the entire test.

From the repository root in CMD or a Unix shell, the two import commands are below. Replace the database user and database names with your own. Include `-h` and `-P` if your configuration uses a different host or port.

```text
mysql -u YOUR_DB_USER -p YOUR_HOTFIXES_DB < sql/manual/woweditor/briarwood_gloves/install_hotfixes.sql
mysql -u YOUR_DB_USER -p YOUR_WORLD_DB < sql/manual/woweditor/briarwood_gloves/install_world.sql
```

## Live checks

1. On a GM account, run `.additem 399589 1`. This confirms the server has a template. Open the bag and check for the `INV_Gauntlets_21` icon. Hover over the item and check the green name, Hands, Leather, required level, both armor lines, both attributes, the description, and **25/25** durability on a fresh copy.
2. On a level 10 or higher character who can wear leather, empty the Hands slot. Use an unbuffed, unshifted character without talents or effects that alter the three stats. Run the first command below, equip the gloves without a transmog override, and run it again. Expect **+3 Agility**, **+2 Stamina**, and **+48 character-sheet armor**. The armor delta includes **42** from the gloves and **6** from the extra Agility. Inspect the gloves on the character model and compare with the original Forest Leather Gloves appearance. Run the second command to read the equipped item’s durability. [Character armor math](../src/server/game/Entities/Unit/StatSystem.cpp#L279)
3. Shift-click the bag or equipped item into a chat line, send it, and open the resulting link. Check the name, color, description, and stats. Generic item links may omit owner-specific durability. If a second ordinary client is available, have it open the link too.
4. Give a fresh copy to a non-GM character and disable WoWEditor for that login. An online character can receive `.additem to CharacterName 399589 1`. For an offline character, a GM with the mail permission can use `.send items CharacterName "Briarwood test" "Gloves for the item test" 399589`. Check that the bag tooltip says **Binds when equipped** and that equipping makes it **Soulbound**. Verify the icon, equipped model, stats, and the chat link again.
5. Leave the item in the bag or equipped. Log out and back in, then repeat after a worldserver restart. Verify that the same item remains equipped or in the bag, with its binding, native tooltip, and stat effects intact.

```text
/run local _,agi=UnitStat("player",2); local _,sta=UnitStat("player",3); local _,armor=UnitArmor("player"); print(agi,sta,armor)
/run local slot=GetInventorySlotInfo("HandsSlot"); print(GetInventoryItemDurability(slot))
```

## Remove the proof of concept

1. Remove the test copies in game, including copies in mail or banks, and log out so the realm saves the inventory. Stop worldserver and repeat the character database query above. Continue after it returns zero rows.
2. Apply [uninstall_hotfixes.sql](../sql/manual/woweditor/briarwood_gloves/uninstall_hotfixes.sql) to the **hotfixes** database. Use a database administration account that can see the Item Maker ownership table if it is installed. Continue only when it reports `Removed Briarwood Gloves hotfixes (399589).` In the same SQL connection, select the **world** database and run [uninstall_world.sql](../sql/manual/woweditor/briarwood_gloves/uninstall_world.sql). For a separate connection, run `SET @briarwood_hotfix_removed = 1;` in the new connection after confirming the hotfix removal. The guard preserves items adopted by Item Maker and the shared Forest Leather Gloves appearance.
3. Restart worldserver. `.additem 399589 1` should report an invalid item ID. An old client cache can still contain the tooltip for a previously seen link. Keep **399589** reserved for this experiment.

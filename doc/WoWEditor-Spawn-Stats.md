# WoWEditor spawn statistics

Edit **Level**, **Health**, **Mana**, and **Armor** in **General** before or during placement. Press Enter or leave a field to submit a whole number. The golden pencil marks a customization. Use a row's **Reset** to restore inheritance or **Reset to Default** to restore the whole tab.

Health and Mana are maximum values. Armor is the base value before temporary effects. A creature that uses a different resource keeps its native power type. For templates with area-based scaling, inherited values in General reflect your current area. They are recalculated for the saved spawn's location when it loads. The editor uses the same private, inert placement marker throughout, so the draft stats are reflected in General and take effect on the persistent creature created by **Save**. The editor keeps confirmed values for another placement while that creature remains selected. **Cancel** discards subsequent edits. Stats apply to that spawn ID only. Other creatures using the same template keep their own values.

## Level and stat endpoints

The two **Level** fields set the inclusive level interval. Equal values pin the level. When you edit one end, the other keeps the level displayed in its field. Each new live creature rolls within the saved interval. A respawn, grid recreation, or worldserver restart can produce a different level from the same interval.

The two **Health**, **Mana**, and **Armor** values are shown in level order. An unedited property uses ForeverCore's exact value at the rolled level. Editing one end uses the natural value for the other end. Editing both ends sets both values, with whole-number linear interpolation between them. Equal explicit values give a fixed stat. At a single level, either field can set the stat. When both ends are explicit they must agree. Use **Reset** to inherit the property again.

In **Melee Damage**, the two inputs show the low and high damage of one hit. A level selector appears when inherited hit damage differs across the level interval. Changing the sampled level is read-only. A custom damage pair still applies at all levels.

### Install endpoint editing

1. Pull `woweditor`. Stop worldserver and back up your world database. If the `woweditor_creature_stat_override` table is missing, apply the [base stat migration](../sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql) first.
2. Apply the [endpoint migration](../sql/custom/world/2026_12_06_04_world_woweditor_stat_ranges.sql) to the world database. Existing fixed overrides keep their values. Apply the optional corpse decay, melee, and name migrations separately if you are setting up a realm for the first time.
3. Rebuild and deploy worldserver with `BUILD_WOW_EDITOR=ON`, then replace the installed `WoWEditor` addon folder. Connection reports module **0.2.6** and addon **0.2.7**. With the earlier stat schema, the editor still supports its single-value fields. [Build and addon installation](WoWEditor.md#download-and-build-the-module)

### Check Defias Pillager in game

1. Select **Defias Pillager (589)**. Verify that the General fields show levels **14–15** and mana **710–790** with the original Classic data. Clicking one field should leave the other visible. Check each inherited melee hit pair against its sampled level when the level selector is available.
2. Set Level to **14–16** and Health to **300–500**. Leave Mana and Armor inherited. Preview, give it a custom name, and save. Target the persistent spawn and run `.npc info`. Compare its level and maximum Health with **14 → 300**, **15 → 400**, or **16 → 500**. Check maximum Mana with `/run print(UnitPowerMax("target", 0))`. The original Classic class rows give **710**, **790**, and **856** at those levels. Repeat after respawn, grid reload, and worldserver restart. A roll can repeat the previous level.
3. Verify equal endpoints, resetting one row, and cancelling unsaved edits. Also verify a previously saved fixed-override spawn and a separate default Pillager. Check the custom name in the native target frame and tooltip after restart, then delete the test spawn and verify its override row was removed.

The server advertises paired editing through `GET_STAT_RANGE_CAPABILITIES`. `NPC_STATS_RANGE` returns stat values at the two effective levels. `NPC_COMBAT_RANGE` returns an inherited per-hit range for a sampled level. Reads during placement use the preview's acknowledged token and revision to resolve the spawn area. The existing `SPAWN_SAVE` stat slots accept `-`, a fixed integer, or `low~high` with `-` at an inherited stat endpoint. Saved pairs share the original spawn transaction and readback with the existing override fields. The name hotfix still uses the existing preview and save flow.

## Capture a reverting stat edit

1. Replace the installed `WoWEditor` addon folder with the current one and run `/reload`. Stat tracing is available in addon **0.2.6** and later. [Addon installation](WoWEditor.md#install-and-test-the-addon)
2. Run `/westattrace on` in game. Open `/we`, select Defias Pillager (entry **589**), and wait until its inherited stats appear. Click the first **Health** field, press **Ctrl+A**, enter `400`, and press **Enter**. Wait for the field to settle. Try one other field if the value reverts. This test only edits the draft.
3. Run `/westattrace off`, then `/reload` to write the capture. Open `_forever_/WTF/Account/<account-folder>/SavedVariables/WoWEditor.lua` and share the `WoWEditorStatTrace` block.

The capture records the addon and client build, input events and validation, stat requests and replies, and field redraws. It keeps up to 256 lines and starts disabled after each reload. `/westattrace on` replaces the previous capture. `/westattrace clear` clears it.

## Melee Damage and Attack Speed

**Melee Damage** shows the base main-hand damage per hit before target scaling, mitigation, critical hits, and temporary effects. It accepts two values from 0 through 100,000 with up to two decimal places. The minimum must be at most the maximum. **Attack Speed** is the base melee swing interval, from 0.10 to 60.00 seconds, with millisecond precision. A lower interval means faster swings. The speed applies to melee hands that the creature normally uses.

The realm's imported `creature_classic_melee` hit range and swing time are used where applicable. An explicit Level bypasses the imported hit range and uses the creature's Classic class/level damage with its template multiplier, variance, and rank rate. For missing Classic damage data, the core falls back to DB2 ExpectedStats. Inherited swing time falls back to `creature_template.BaseAttackTime`. An inherited damage range can span the creature's possible levels. Changing swing time affects inherited DB2 damage where the core treats its base value as damage per second. An explicit range stays fixed when Level or Attack Speed changes. Normal auras, scripts, target scaling, and combat rules can still change the hits players receive.

The two damage fields share one **Reset**. Each **Reset** and **Reset to Default** clear the corresponding override in the draft. **Save** applies the settings to the new spawn and keeps the confirmed draft for another placement. **Cancel** discards unsaved changes. The golden pencil marks a custom value. The placement marker stays inert.

### Install melee editing

1. Pull `woweditor` in the editor worktree with `git pull --ff-only origin woweditor`. Stop worldserver and back up your world database.
2. Run the [base spawn override migration](../sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql) if the override table is missing. Run the [melee migration](../sql/custom/world/2026_12_06_02_world_woweditor_melee_overrides.sql) in the same world database. The three nullable columns preserve existing spawns. The [corpse decay migration](../sql/custom/world/2026_12_06_01_world_woweditor_corpse_decay.sql) remains available separately for that feature.
3. Build and deploy worldserver with `BUILD_WOW_EDITOR=ON` and restart. The module checks the optional columns at startup. Replace the installed WoWEditor addon folder and reload the client. Both should report **0.2.3**. Without the melee migration, the new fields show inherited values as read-only. [Build and addon install instructions](WoWEditor.md#download-and-build-the-module)

### Live melee checks

1. On an outdoor map, select Hogger (448) and compare the defaults with `SELECT dmg_min, dmg_max, attack_ms FROM creature_classic_melee WHERE entry = 448`. The repository seed gives Hogger **35–35** at **2.00 seconds** before any local changes. Also select a catalog creature with no imported melee row. Its attack time should match `creature_template.BaseAttackTime`. Change Level and check its inherited damage where the underlying level data varies. [Classic melee seed data](../sql/custom/world/2026_10_11_01_world_classic_creature_melee.sql)
2. Place and save one default creature and two custom copies of the same ordinary hostile creature. Give both custom copies the same fixed damage range, such as **42–42**. Use **1.50 seconds** for the first and **2.50 seconds** for the second. Change Level while editing and check that the custom damage stays at **42–42**. Save both custom copies at the same selected Level for the combat comparison. Record the returned spawn IDs.
3. On a test character without haste or mitigation changes between trials, use `/combatlog` and let each copy attack separately. Compare several consecutive main-hand swing timestamps and ordinary landed noncritical hits. Misses and avoided swings still consume a swing interval, so include those events when measuring cadence. The two custom copies should swing at different rates and deal the same ordinary hits under the same target conditions. Observed hit values can differ from the base range because of armor and other combat rules.
4. Use the individual **Reset** buttons and **Reset to Default** and check that both pencils clear and the defaults return. Cancel one edited preview and confirm that no spawn row was added. Kill a saved copy and repeat the combat check after respawn, grid unload and reload, and a worldserver restart. Delete one saved copy and verify that its override row is gone while the other copies and the template remain.

```sql
SELECT c.guid, c.id, o.level, o.meleeDamageMinX100, o.meleeDamageMaxX100, o.meleeAttackTimeMs
FROM creature AS c
LEFT JOIN woweditor_creature_stat_override AS o ON o.guid = c.guid
WHERE c.guid IN (YOUR_DEFAULT_SPAWN_ID, YOUR_FIRST_CUSTOM_SPAWN_ID, YOUR_SECOND_CUSTOM_SPAWN_ID);
```

For the example, the custom endpoints are both `4200` and the intervals are `1500` and `2500`. Inherited fields are `NULL`, including when the optional row is absent. Automated tests cover calculation, input handling, request compatibility, and database round trips. Use the live checks to verify actual combat, timing, and creature lifecycle on your realm.

## Respawn Time

**Respawn Time** starts at the configured delay when the selected creature's existing spawns all use the same value. **Varies by spawn** means the spawns use different delays, so the new placement starts from the server's creation default. For an entry with no existing spawns, the tooltip explains that the duration comes from the server's new-spawn default. If the server can't supply the data, the row shows **Unavailable**. You can still enter a duration, or leave it blank to use the server's default. Targeting a creature in the world leaves the catalog selection intact.

Choose **Seconds**, **Minutes**, **Hours**, or **Days** and enter a positive whole number. The server accepts up to 429,496,729 seconds so the Classic realm multiplier can safely scale the delay. Historical configured values outside that range are displayed as stored. Enter a supported value to use that template for a new placement. Reset restores the starting value for the catalog entry. Cancel restores the last confirmed choice for that entry, or the starting value if you have yet to save a spawn.

Respawn Time uses `creature.spawntimesecs` on the new spawn. The addon reads back the exact saved spawn ID and keeps its confirmed delay ready for your next placement. This feature uses the existing schema and works independently of the optional stat override migration.

### Live respawn check

1. Create two test spawns of the same creature using **Preview NPC** and **Save**. Set one to **1 Second** and the other to **5 Seconds**. Record each spawn ID from the save notice.
2. In the world database, query both IDs and expect `spawntimesecs` to be `1` and `5`, respectively. Target each spawn in turn and run `.npc info`. Verify the printed spawn ID and configured delay. The command also shows any scheduled time remaining.
3. Kill a test spawn on a loaded outdoor grid and note when it dies, when the corpse disappears, and when the creature returns. Try a longer delay if both short settings appear alike. From death, ordinary world spawns can count down while the corpse is still present. An outstanding corpse can then hold a due respawn until a later check. Compatibility-mode spawns schedule corpse decay as part of their timer. Realm modifiers and polling can also affect the observed return.
4. Leave the grid long enough for it to unload, return, and check `.npc info` again. Restart worldserver and repeat the SQL and live checks for both IDs.

```sql
SELECT guid, id, spawntimesecs
FROM creature
WHERE guid IN (YOUR_ONE_SECOND_SPAWN_ID, YOUR_FIVE_SECOND_SPAWN_ID);
```

### Diagnose unexpected values on a running realm

In **Connection → Test Connection**, expect server module **0.2.1** or newer and **Authorized** for this lookup. The first line of `.server info` identifies the running worldserver build. `/run print(C_AddOns.GetAddOnMetadata("WoWEditor", "Version"))` identifies the loaded addon. The addon package at `7f49269` still reports `0.2.0`. The requests below distinguish those Lua files from the earlier preset-based addon even before replacing the addon folder.

Run these two lines separately in game chat. They print the authorized addon's requests and replies for this session. Run `/reload` when finished.

```text
/run hooksecurefunc(C_ChatInfo,"SendAddonMessage",function(p,m) if p=="WoWEditor" then print((m:gsub("|","/"))) end end)
/run WERespawnTrace=CreateFrame("Frame");WERespawnTrace:RegisterEvent("CHAT_MSG_ADDON");WERespawnTrace:SetScript("OnEvent",function(_,_,p,m) if p=="WoWEditor" then print((m:gsub("|","/"))) end end)
```

Search for entry **6** and select it, then search for **448** and select Hogger. Compare the `NPC_RESPAWN` requests and their correlated replies with the spawn rows in the world database named in the running server's `WorldDatabaseInfo`. The seed data gives both entries 180 seconds and gives entry **119** 120 seconds. Include an entry you saw display 5 Minutes by adding its ID below. Compare the numeric IDs since several templates can share a name. [Forever seed data](../sql/custom/world/2026_09_27_00_world_forever_baseline_01.sql#L2088)

```sql
SELECT id AS entry, COUNT(*) AS spawns,
       MIN(spawntimesecs) AS min_seconds, MAX(spawntimesecs) AS max_seconds
FROM creature
WHERE id IN (6, 119, 448)
GROUP BY id
ORDER BY id;
```

An `UNIFORM` reply should match equal SQL bounds. A `VARIES` reply uses the server's creation default and shows **Varies by spawn**. No SQL row for a valid entry corresponds to `DEFAULT`, which the tooltip identifies as the server's new-spawn default. An older preset-based addon sends no `NPC_RESPAWN` request on selection even when its server is 0.2.1.

For a new spawn, choose **Seconds**, enter `5`, and press **Enter**. `SPAWN_SAVE` should end in `/5`. The following `SPAWN_RESPAWN` should query the exact ID returned by Save and report `<spawn ID>/<entry>/5`. Compare that result with `creature.spawntimesecs` and the same live spawn's configured delay in `.npc info`. If those agree, compare the scheduled return and when the corpse disappears. The distributed configuration uses 300 seconds for both normal and elite corpse decay and a 5-second respawn check interval. The active realm can override both. [Distributed worldserver settings](../src/server/worldserver/worldserver.conf.dist)

For a longer comparison, use a second spawn of the same template and level with a configured delay that stays above corpse decay after the realm modifier. With the distributed low-level 50% modifier and 300-second normal corpse decay, **12 Minutes** gives a 6-minute scheduled delay. Stay on the same loaded outdoor grid and record death, corpse disappearance, and reappearance. Avoid using `.npc set spawntime` during this check because it changes the evidence you are comparing.

## Corpse Decay Time

**Corpse Decay Time** sits below **Respawn Time** in General. The inherited value comes from the running realm's `Corpse.Decay.*` setting for the selected creature's classification. Enter a whole number in **Seconds**, **Minutes**, **Hours**, or **Days**, then use **Preview NPC** and **Save** as usual. The editor accepts explicit values from 1 through 16,777,216 seconds. A short duration gives players less time to loot. Fully looted and skinned corpses still follow ForeverCore's normal rules, including `Rate.Corpse.Decay.Looted` where applicable.

The row's **Reset** and **Reset to Default** clear the explicit corpse override from the current placement settings. A spawn saved with the inherited value follows the realm's rules. **Cancel** discards current edits. Each Save applies to the new spawn ID, and **Delete Spawn** clears that spawn's override row.

### Install corpse decay editing

1. Pull `woweditor` in the editor worktree with `git pull --ff-only origin woweditor`. Stop worldserver and back up the world database.
2. If the `woweditor_creature_stat_override` table is missing, run the [base spawn override migration](../sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql) first. Then run the [corpse decay migration](../sql/custom/world/2026_12_06_01_world_woweditor_corpse_decay.sql) in the same world database. The new nullable `corpseDecaySeconds` column leaves older spawns on their natural rule.
3. Rebuild worldserver with `BUILD_WOW_EDITOR=ON`. Deploy the rebuilt executable and start the realm. Replace the installed `WoWEditor` addon folder and reload the client. The connection window reports addon and module **0.2.2**. The newer server can still show the inherited delay before the migration, with editing disabled. [Build and addon install instructions](WoWEditor.md#download-and-build-the-module)

### Live corpse decay check

1. Place two new copies of the same ordinary outdoor creature at a level where your realm's Classic respawn modifier is 100%. Set one to **10 Seconds** respawn and **5 Seconds** corpse decay. Set the other to **5 Seconds** respawn and **10 Seconds** corpse decay. Record the two spawn IDs.
2. Kill each on a loaded grid and leave the corpse unlooted. For the first, the corpse should expire while the respawn countdown is still running. For the second, the timer should become due while the corpse remains. The actual return also depends on the map's respawn check interval. Observe a separate looted kill to check that normal looting remains available.
3. Use **Reset** on Corpse Decay and save a third copy. Its override should be `NULL` or its override row should be absent. Check that cancelling a preview adds no row. Check both custom spawns again after a respawn, grid unload and worldserver restart. Delete one test spawn and check that its override row is gone while the others remain.

```sql
SELECT c.guid, c.id, c.spawntimesecs, o.corpseDecaySeconds
FROM creature AS c
LEFT JOIN woweditor_creature_stat_override AS o ON o.guid = c.guid
WHERE c.guid IN (YOUR_FIRST_SPAWN_ID, YOUR_SECOND_SPAWN_ID, YOUR_INHERITED_SPAWN_ID);

SELECT guid, corpseDecaySeconds
FROM woweditor_creature_stat_override
WHERE guid = YOUR_DELETED_SPAWN_ID;
```

## Install the update

1. Update your `woweditor` checkout. Stop the worldserver and back up the world database.
2. Open your world database in your SQL client and run the [spawn statistics migration](../sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql). It creates one optional table. For the MySQL command line, run the following from the repository root, substituting the database user and world database name from `WorldDatabaseInfo`.

   ```bash
   mysql -u YOUR_DATABASE_USER -p YOUR_WORLD_DATABASE < sql/custom/world/2026_12_06_00_world_woweditor_spawn_stat_overrides.sql
   ```

3. Rebuild with `BUILD_WOW_EDITOR=ON`, install the rebuilt worldserver, and start it. Keep `WoWEditor.Enable = 1` in the realm's `worldserver.conf.d/woweditor.conf`. [Worldserver build instructions](WoWEditor.md#download-and-build-the-module)
4. Replace your installed `WoWEditor` addon folder with the one under `src/modules/WoWEditor/addon/`, then log in or run `/reload`. Open `/we` on a GM account and select a creature. Without the optional table, Level, Health, Mana, and Armor remain read-only. Apply the migration and restart to enable editing those four fields.

## Persistence and protocol

`woweditor_creature_stat_override` holds one optional row per saved spawn. Each nullable field inherits the original calculation when it is `NULL`. The save verifies the spawn and its overrides before making it live. Creation, respawn, and grid reload use the saved values, including after a worldserver restart. An explicit level pins the creature's level. Explicit stats replace the calculated base values after the applicable template and realm modifiers. Runtime effects can still alter combat stats. Deleting the spawn removes its overrides.

The addon detects `NPC_STATS` through `GET_EDITOR_CAPABILITIES`. `NPC_STATS|entry|level|health|mana|armor` previews the result of a draft. The four override positions use a whole number or `-` to inherit. The reply identifies the entry and gives a minimum and maximum for each stat, with `-|-` for an unavailable value. `SPAWN_SAVE|token|positionRevision` accepts the same four optional suffix fields. The server validates them again against the preview's template before writing. Older addons can continue submitting the original save request.

The `RSP` capability allows a configured respawn duration in seconds after the four stat fields, for example `SPAWN_SAVE|token|positionRevision|-|-|-|-|5`. The server applies the delay before preparing the spawn insert and verifies it against the saved row. Retrying an unconfirmed save uses the same duration, position revision, and stat fields. Module version 0.2.1 adds `NPC_RESPAWN|entry` for the indexed catalog summary and `SPAWN_RESPAWN|spawnId` for exact saved-spawn readback. These queries use the existing creature table.

Module version 0.2.2 adds `NPC_CORPSE|entry`. Its reply provides the inherited duration and indicates whether the realm can save overrides. An optional final field in `SPAWN_SAVE` carries the corpse delay, for example `SPAWN_SAVE|token|positionRevision|-|-|-|-|10|5`. Use `-` in the respawn position if only the corpse duration is explicit. The save transaction verifies the exact override or inherited `NULL` before publishing the spawn. Older save requests continue to use inherited corpse decay.

Module version 0.2.3 adds `NPC_COMBAT_DEFAULTS|entry|levelOrDash|attackTimeMsOrDash`. It returns the entry, minimum and maximum inherited damage in hundredths, natural attack time in milliseconds, and an editability flag. A `SPAWN_SAVE` request may append both damage endpoints and the swing interval after the existing stat, respawn, and corpse fields. Use `-` for any inherited property in this form. The server validates the pair and interval, writes them in the spawn transaction, and checks the stored values before making the spawn live. The old request forms still work.

## In-game acceptance checks

1. On an outdoor map, select a creature with a level range. Enter an exact level and check that the inherited stats change. Enter a distinct Health value, change Level again, and verify that Health stays fixed. Reset Health, then reset all fields and verify the original values return. Try invalid values and confirm that they cannot be saved.
2. Repeat with an ordinary mana-using creature and with a creature that uses another resource. Check that an unsupported Mana override is rejected. Test explicit zero Armor and, for a mana-using creature, zero Mana.
3. Set a draft before clicking **Preview NPC**. Move the marker in Position, return to General, edit again, and save. Record the returned spawn ID. Target the live creature out of combat and use `.npc info` to compare Level, maximum Health, and Armor with the confirmed values. For a mana creature, inspect its maximum Mana with `/run print(UnitPowerMax("target", 0))`. Place another creature of the same template with defaults and verify that it is unaffected.
4. Kill and let the saved creature respawn. Leave long enough for its grid to unload, return, and check it again. Restart the worldserver and confirm the same spawn ID, position, and overrides. Test both all-four overrides and a mixture of explicit and inherited stats.
5. Verify **Cancel** leaves no spawn or override row. Delete the test spawn with **Delete Spawn** and confirm that both rows are gone while the default spawn and the template remain. Repeat the permission check with a regular account. Use a disposable test realm for any database failure simulation.

Use a known test spawn ID to check the saved values or the result of deletion in your SQL client.

```sql
SELECT c.guid, c.id, o.level, o.maxHealth, o.maxMana, o.armor
FROM creature AS c
LEFT JOIN woweditor_creature_stat_override AS o ON o.guid = c.guid
WHERE c.guid = YOUR_TEST_SPAWN_ID;
```

Automated tests exercise the protocol and addon with a simulated client. The live checks above cover Forever client focus and layout behavior, the realm's actual Classic data, and the worldserver's creature lifecycle against your database.

# Native aura spell experiments

These three independent experiments target WoW Forever **1.60.1.71037** with English (`enUS`) client text. The three learned spells are instant self-casts with no mana cost. They use the existing worldserver executable, native DB2 hotfixes and a fresh realm login after each installation. The WoWEditor addon can be disabled. The [Briarwood Flame experiment](../briarwood_flame/README.md) uses separate IDs and can stay installed.

| Spell | ID | Native tooltip description | Duration |
| --- | ---: | --- | --- |
| Biting Cold | `1100501` | Suffers 30 Frost damage every 5 seconds due to extreme cold. | 60 seconds |
| Shirtless Fury | `1100502` | Physical damage dealt increased by 50% and movement speed increased by 30%. | 60 seconds |
| Flameguard | `1100503` | Deals 12 Fire damage to melee attackers. | 30 minutes |

The auxiliary IDs are **101590** for Biting Cold, **101591** and **101593** for Shirtless Fury, and **101592** for Flameguard. Flameguard’s separate retaliation spell **950504** uses auxiliary ID **101594**. Each auxiliary row belongs to its own DB2 table. The hotfix installers reject occupied records, related spell references and conflicting manifest IDs. The three aura descriptions are supplied as native `Spell.db2` description and aura text.

## Live verification on build 1.60.1.71037

The realm operator confirmed the initial in-game effect of each spell.

| Spell | Reported result |
| --- | --- |
| Biting Cold (`1100501`) | Dealt periodic Frost damage. |
| Shirtless Fury (`1100502`) | Increased physical damage dealt and movement speed while active. |
| Flameguard (`1100503`) | Dealt reactive Fire damage to melee attackers. |

Exact tick and damage measurements, resistance calculations, modifier values, proc edge cases and persistence after a worldserver restart remain open. The sections below describe the expected behavior and how to verify those details. [All custom spell results](../../../../doc/WoWEditor-Status.md#native-custom-spells)

## Install a spell

1. Use a test realm with client data and extracted server DB2 files for **1.60.1.71037**. Confirm the configured schemas in `worldserver.conf` under `WorldDatabaseInfo`, `HotfixDatabaseInfo` and `CharacterDatabaseInfo`. If the realm is already running, `.lookup spell id 1100501`, `.lookup spell id 1100502` or `.lookup spell id 1100503` checks whether the selected ID is already loaded. Stop worldserver and back up the test hotfix database.
2. In HeidiSQL, select the configured **world** database and execute [check_world.sql](check_world.sql). The query is read-only. Continue for a spell only if its ID has no matching rows. For Flameguard, both **1100503** and its triggered helper **950504** must be clear. If the realm has hosted other custom spell experiments, also run the read-only character checks in [Relog, restart and removal](#relog-restart-and-removal) to rule out stale references to the IDs you plan to use. Collisions in another experiment can be resolved independently.
3. Select the configured **hotfix** database. Execute the entire installer for the spell you want. The SQL account needs permissions to create, execute and drop the script’s helper procedure. Read each result before proceeding. A blocked install changes no spell records. Use a client that runs the full script and stops on SQL errors.
4. Start worldserver. Check the startup log for spell or hotfix loader errors, then close and reopen the English client and log in. The positive `VerifiedBuild` value is a verified hotfix marker. Use this build’s test realm for the experiment even if another client build can connect to it.

| Spell | SQL installer | SQL removal |
| --- | --- | --- |
| Biting Cold | [install_hotfixes.sql](biting_cold/install_hotfixes.sql) | [uninstall_hotfixes.sql](biting_cold/uninstall_hotfixes.sql) |
| Shirtless Fury | [install_hotfixes.sql](shirtless_fury/install_hotfixes.sql) | [uninstall_hotfixes.sql](shirtless_fury/uninstall_hotfixes.sql) |
| Flameguard | [install_hotfixes.sql](flameguard/install_hotfixes.sql) | [uninstall_hotfixes.sql](flameguard/uninstall_hotfixes.sql) |

The equivalent commands from the repository root in Windows CMD or a Unix shell are below. Replace the credentials and database names with your realm’s values. The example installs Biting Cold. Use the matching folder for either other spell.

```text
mysql -u YOUR_DB_USER -p YOUR_WORLD_DB < sql/manual/woweditor/spell_auras/check_world.sql
mysql -u YOUR_DB_USER -p YOUR_HOTFIXES_DB < sql/manual/woweditor/spell_auras/biting_cold/install_hotfixes.sql
```

## GM commands and test setup

Use a test character whose GM account can learn, cast and remove auras. Select yourself before `.learn` or `.unlearn`. Learn the spell, find it in the native spellbook, and cast it from there or from an action bar. The `/cast` entries below invoke the learned spell in the normal client. Use `.gm off` and turn off active cast-time, power and damage-immunity cheats before testing combat. `/combatlog` records the timed events for each run. [Learn and unlearn commands](../../../../src/server/scripts/Commands/cs_learn.cpp) · [Aura removal commands](../../../../src/server/scripts/Commands/cs_misc.cpp#L351-L380)

| Spell | Learn | Cast as a player | Remove aura from self | Unlearn from selected player |
| --- | --- | --- | --- | --- |
| Biting Cold | `.learn 1100501` | `/cast Biting Cold` | `.unaura self 1100501` | `.unlearn 1100501` |
| Shirtless Fury | `.learn 1100502` | `/cast Shirtless Fury` | `.unaura self 1100502` | `.unlearn 1100502` |
| Flameguard | `.learn 1100503` | `/cast Flameguard` | `.unaura self 1100503` | `.unlearn 1100503` |

For a server cast check or to have a creature cast one of these self spells, target that unit and use `.cast self 1100501`, `.cast self 1100502` or `.cast self 1100503`. The selected unit becomes both caster and target. Keep `triggered` off so the cast uses ordinary checks. To remove an aura from a selected creature, use `.unaura 1100501`, `.unaura 1100502` or `.unaura 1100503`. The GM cast checks server behavior. Native spellbook placement, names, icons and tooltips are separate client checks. [GM cast command](../../../../src/server/scripts/Commands/cs_cast.cpp#L150-L170)

If the spell is learned but absent from the spellbook, record that result. Out of combat, try `/run C_Spell.PickupSpell(1100501)` with the corresponding ID, then place it on an empty action bar slot. The `network.hotfix` trace can help distinguish an asset or tooltip problem from a missing response. [Native hotfix logging](../../../../src/modules/WoWEditor/conf/woweditor.conf.dist#L28-L30)

The pushes in that trace are **99071050–99071053** for Biting Cold, **99071060–99071065** for Shirtless Fury, and **99071070–99071079** for Flameguard. A client that cached the records may skip the corresponding requests.

## Biting Cold

Use an unbuffed character with enough health to survive a full minute. Test first in a quiet area, with no enemies nearby and no Frost Resistance gear, damage reduction or absorbs. Enable the combat log, use `/cast Biting Cold`, and check for a native **debuff** with the stock Frostbolt icon **135846**, the description above and roughly 60 seconds remaining. Expected unmodified log entries are periodic self-damage for **30 Frost** about every **5 seconds**. Count the actual ticks and note when the first and final ones happen. End one trial with `.unaura self 1100501`, and let another expire. Confirm the ticks stop in both cases.

- Run `/run print(UnitAffectingCombat("player"))` before the cast, just after it and after a tick. The source indicates that self-casting avoids the normal hostile-target combat transition. Verify the live result with GM mode off. [Spell launch](../../../../src/server/game/Spells/Spell.cpp#L8983-L8995)
- Repeat with known Frost Resistance equipment and record the resistance, damage and resisted amounts across several applications. Ordinary periodic damage in this path uses one tenth of the average damage resistance used for direct hits. Expect possible **30**, **27** and **24** damage results before other modifiers, corresponding to **0%**, **10%** and **20%** resists. Stronger resistance raises the chance of a partial resist, so a short trial may miss it. Repeat with a stock Frost or all-school absorb, a Frost damage-taken modifier or an immunity. Note whether an immunity prevents damage while the aura remains or removes it altogether. [Periodic damage handler](../../../../src/server/game/Spells/Auras/SpellAuraEffects.cpp#L5673-L5809) · [Periodic resistance](../../../../src/server/game/Entities/Unit/Unit.cpp#L1842-L1905) · [Absorbs](../../../../src/server/game/Entities/Unit/Unit.cpp#L2019-L2059)
- In separate trials, start eating, drinking, a mount cast, and a normal spell with a cast bar so each overlaps a tick. For the already mounted check, apply Biting Cold first, mount between ticks, then wait for the next tick. Record which activity stops, whether the cast bar was delayed, and whether a fully absorbed tick behaves differently. The core skips ordinary cast pushback for periodic self-damage, but damage-interruptible auras are checked independently and can be removed on absorbed damage. [Damage-interruptible auras](../../../../src/server/game/Entities/Unit/Unit.cpp#L934-L949) · [Cast interruption exclusions](../../../../src/server/game/Entities/Unit/Unit.cpp#L1178-L1217)

## Shirtless Fury

Use an unmounted character in normal run mode with a plain physical weapon and no other damage or movement buffs. Check the native aura icon **136224** and Enrage visual **870**. Record base run speed out of combat before the cast, with the aura active, and after removal and natural expiration. The second return from `GetUnitSpeed` is run speed even if standing still. The expected plain-ground ratio is about **1.30×**. Normal run speed of **7.0** yards per second would rise to about **9.1**. [Build 71037 speed API](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua#L335-L351)

```lua
/run local current,run=GetUnitSpeed("player"); print("Current",current,"Run",run)
```

Record main-hand white hits against the same enemy, or the same creature entry and level, before and during Shirtless Fury. Compare samples of ordinary physical hits, leaving out crits, blocks, misses, glancing blows and white-hit replacements. Expect damage to be about **1.50×** with the same weapon, victim and modifiers, subject to integer rounding and weapon damage rolls. After removing or expiring the aura, both speed and damage should return to the measured baseline. Native speed recalculation selects the largest ordinary run-speed aura, so another sprint can mask the increase. [Physical damage handler](../../../../src/server/game/Spells/Auras/SpellAuraEffects.cpp#L4762-L4785) · [Run speed calculation](../../../../src/server/game/Entities/Unit/Unit.cpp#L9300-L9331)

For a creature trial, use an ordinary melee-only enemy that can survive the full test. Select it and run `.cast self 1100502`. Compare its regular swings on the same character, with armor and block conditions unchanged. Check the second return of `GetUnitSpeed("target")` out of combat if exposed by the client. Otherwise compare the time to run a marked straight route on flat ground. The route should be identical in each trial and clear of leash boundaries or slowing effects. Remove the creature aura with `.unaura 1100502` or let it expire, then compare again. The native physical aura calls damage recalculation for the targeted unit and the speed aura updates `MOVE_RUN`. Creature-specific movement and damage remain open for live testing. [Physical damage handler](../../../../src/server/game/Spells/Auras/SpellAuraEffects.cpp#L4762-L4785) · [Speed aura handler](../../../../src/server/game/Spells/Auras/SpellAuraEffects.cpp#L3423-L3431)

## Flameguard

Use an unbuffed character and a melee-focused creature. Remove other retaliation effects to establish the baseline. Apply **Flameguard** to yourself and check the stock Fire Shield icon **135806**. Let the creature land regular melee auto-attacks and check for one **Flameguard** event from the aura holder to the attacker after each qualifying swing. Expect **12 base Fire damage** per retaliation before modifiers. Record main-hand or off-hand swings where applicable. Compare with a miss, dodge, parry and fully absorbed incoming swing. Use a melee special without a simultaneous white swing, a ranged attack and a spell as controls. Retest after `.unaura self 1100503` and natural expiration.

Fire Shield and Thorns use the native damage-shield handler, which builds its resistance and absorb check using the original swing’s participants. Flameguard instead uses native proc aura **42**, with a **100%** trigger on taken melee auto-attacks and a direct Fire helper **950504**. The helper is named **Flameguard** for combat-log attribution. Learn only **1100503**. The low helper ID preserves a flat base amount for creature casters as well as players. Retaliation uses ordinary direct spell mitigation against the actual attacker and suppresses crits, reflection and proc chaining. A custom script that reduces melee damage to zero while retaining a normal hit flag can still trigger the aura. [Stock damage-shield path](../../../../src/server/game/Entities/Unit/Unit.cpp#L1681-L1732) · [Taken melee flag](../../../../src/server/game/Spells/SpellMgr.h#L99-L105) · [Triggered spell targeting](../../../../src/server/game/Spells/Auras/SpellAuraEffects.cpp#L6201-L6229) · [Classic player and creature scaling](../../../../src/server/game/Spells/SpellInfo.cpp#L750-L774)

Test recipient-side mitigation by giving the attacker Fire Resistance or a Fire absorb and checking which shield is consumed. A creature can wear Flameguard via `.cast self 1100503`, allowing a player to be the attacker with Fire Ward. Check a Fire immunity separately and look for an immune or resisted **Flameguard** result. To check interactions with other shields, apply ordinary Fire Shield or Thorns to one side and Flameguard to the other, and compare swings and retaliations for repeated events. Flameguard’s helper is a spell hit, so it should never count as a melee swing for another Flameguard. [Absorb and resistance lookup](../../../../src/server/game/Entities/Unit/Unit.cpp#L2019-L2059)

## Relog, restart and removal

1. For each spell, end the active aura, then log out and back in. Confirm the learned spell is still in the book or bar and cast it again. Repeat after a worldserver restart with the same hotfix database. This checks the learned spell and definition independently of aura duration persistence.
2. Separately, relog with the player aura active and check whether it returns and how much duration remains. If a restart takes longer than a minute, use the 30-minute Flameguard aura to check a surviving duration. The core saves eligible player auras and subtracts offline time for debuffs or auras flagged to expire offline. A creature application is a separate combat test. [Aura persistence eligibility](../../../../src/server/game/Spells/Auras/SpellAuras.cpp#L1173-L1210) · [Offline duration handling](../../../../src/server/game/Entities/Player/Player.cpp#L20500-L20532)
3. Before uninstalling, remove the active aura and unlearn the spell on every test character while the definition is still loaded. Remove test action-bar or macro entries. Log the characters out to save their state. Read-only checks in the configured **characters** database can confirm no learned or active character records remain. Substitute the ID of the spell being removed.

   ```sql
   SELECT guid FROM character_spell WHERE spell = 1100501;
   SELECT guid FROM character_aura WHERE spell = 1100501;
   SELECT guid FROM character_aura_effect WHERE spell = 1100501;
   ```

4. Stop worldserver and run the matching `uninstall_hotfixes.sql` in the same **hotfix** database. It checks ownership before deletion. After successful removal, restart worldserver, reconnect, and check `.lookup spell id 1100501` or the corresponding ID. If removing Flameguard, also check `.lookup spell id 950504`. A client cache can retain old tooltip text. The removed definitions should no longer resolve or cast on the realm. Keep the removed IDs reserved for this experiment. Spot-check the other installed aura spells and Briarwood Flame if present.

```text
mysql -u YOUR_DB_USER -p YOUR_HOTFIXES_DB < sql/manual/woweditor/spell_auras/biting_cold/uninstall_hotfixes.sql
```

## Verification boundary

The disposable MariaDB 11.8.9 regression passed the World collision query, typed hotfix rows, exact tooltip bytes, ownership and manifest guards, injected install and removal failures, and independent removal with Briarwood Flame still installed. All three installers and removals also passed after replaying the base schema and **115** shipped hotfix migrations. The published 71037 archive had no matching spell or allocated DB2 records. Run the regression with `python3 sql/manual/woweditor/spell_auras/test_hotfixes.py` from the repository root on a machine with MariaDB tools. The regression creates its own temporary database. [Regression script](test_hotfixes.py) · [71037 archive](https://github.com/Vladinator/wow-dbc-archive/tree/3089cf558b25a63d53f44548e7b337ade3c8aa07)

The operator’s initial gameplay observations are recorded in [Live verification](#live-verification-on-build-160171037). Detailed client presentation, timing, target behavior, mitigation, exact movement speeds, cleanup and restart persistence still require the in-game checks above. The automated checks cover database records and installation behavior.

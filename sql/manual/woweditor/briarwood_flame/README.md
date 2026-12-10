# Briarwood Flame proof of concept

Briarwood Flame (**1100500**) is a new native spell for a test realm using WoW Forever **1.60.1.71037**. It casts a Fireball projectile at one hostile target, costs **50 mana**, takes **2 seconds** to cast, and has a **30-yard** maximum range. Its unmodified player damage is **75–100 Fire**. The English (`enUS`) client description is “Hurls a bolt of flame at the enemy, causing 75 to 100 Fire damage.”

This experiment uses the existing ForeverCore executable and the configured hotfix database. It requires a worldserver restart and a fresh client login. WoWEditor can be disabled for the entire test. Installation is manual and independent of the Briarwood Gloves, Oakwood Gloves and Item Maker installations.

## Live verification on build 1.60.1.71037

The realm operator learned Briarwood Flame, found it automatically in the native **General** spellbook tab, saw its native tooltip and Fireball projectile, and cast it normally against enemies. This confirms the initial direct-damage spell workflow. Exact damage distribution, mana consumption, resistance calculations, edge cases and persistence after a worldserver restart remain unverified.

The operator also confirmed the initial effects of the three follow-up aura experiments on the same client build. They use separate spell IDs and install independently. [Aura experiment results](../spell_auras/README.md#live-verification-on-build-160171037)

## How it works

- The installer adds one spell with a single direct-damage effect. The typed DB2 hotfix rows supply the spell name, icon, targeting, cost, cast time, range, category, global cooldown, cast interrupts and projectile visual. A raw `Spell.db2` hotfix supplies the client description. The spell reuses native cast time **5**, range **4**, icon **135812** and Fireball visual **67**. Nine separate pushes, **99071037–99071045**, advertise the records at login. [DB2 startup loading](../../../../src/server/game/World/World.cpp#L1425-L1441) · [Spell assembly](../../../../src/server/game/Spells/SpellMgr.cpp#L2586-L2618) · [Stock tooltip](https://forever.rexas.tools/api/db2/Spell/record/133?builds=wowf%401.60.1.71037) · [Hotfix replies](../../../../src/server/game/Handlers/HotfixHandler.cpp)
- With a player caster, ForeverCore first rounds the **87.5** flat base to **87 or 88**, then applies one **±13.5%** roll and rounds the result. With no other modifiers, that yields **75–100**. Critical strikes, resistances, absorbs and other combat modifiers can change combat-log results. [Effect calculations](../../../../src/server/game/Spells/SpellInfo.cpp#L578-L697) · [Damage handler](../../../../src/server/game/Spells/SpellEffects.cpp#L554-L583)
- The public build archive exposes no `SpellName` or `Spell` record at **1100500** and no matching auxiliary records at **101589** in the seven tables used here. Each auxiliary row has its table’s record ID **101589** and links to spell **1100500**. The installer checks for conflicts in the configured hotfix database and refuses a second install. The separate read-only World check covers server-side spell definitions. Keep the spell ID reserved after removal, since clients can retain cached hotfix records. [71037 name check](https://forever.rexas.tools/api/db2/SpellName/record/1100500?builds=wowf%401.60.1.71037) · [71037 tooltip check](https://forever.rexas.tools/api/db2/Spell/record/1100500?builds=wowf%401.60.1.71037)
- Build 71037 is the target for this experiment. The core loads positive `VerifiedBuild` rows as verified hotfixes. The value does not restrict delivery to a single client build on a mixed-build realm. The description is currently supplied for `enUS`.

## Install on the test realm

1. Confirm that your client and extracted server data match build **1.60.1.71037**. Find the test realm’s database names in `worldserver.conf` under `WorldDatabaseInfo` and `HotfixDatabaseInfo`. Run `.lookup spell id 1100500` before installing. It should find no loaded spell.
2. Stop worldserver. In HeidiSQL, select the configured **world** database and execute [check_world.sql](check_world.sql). Continue only if it returns zero rows. A listed source already references the spell ID.
3. Back up the test hotfix database. Select the configured **hotfix** database, open [install_hotfixes.sql](install_hotfixes.sql), and execute the whole file as a script. The database account needs permission to create, execute and drop the script’s helper procedure. Wait for `Installed Briarwood Flame (1100500) with 9 native hotfix records.` A blocked or failed install leaves the spell rows untouched.
4. Start worldserver. Check the startup log for unexpected spell or hotfix loader errors. Close and reopen the English client, then log in with a mana-using character on a GM account with permission to learn spells. Keep the WoWEditor addon disabled to verify ordinary client presentation.

From the repository root in Windows CMD or a Unix shell, run the following commands in order. Replace the example database user and names with your configured values. Add `-h` and `-P` if your connection needs them. Read the first command’s output before running the installer.

```text
mysql -u YOUR_DB_USER -p YOUR_WORLD_DB < sql/manual/woweditor/briarwood_flame/check_world.sql
mysql -u YOUR_DB_USER -p YOUR_HOTFIXES_DB < sql/manual/woweditor/briarwood_flame/install_hotfixes.sql
```

## Verify in game

1. Target your own GM character, run `.lookup spell id 1100500` and then `.learn 1100500`. The lookup should find the new native spell. A successful learn establishes server recognition. [Learn command](../../../../src/server/scripts/Commands/cs_learn.cpp#L64-L115)
2. Open the native spellbook. Find **Briarwood Flame** and check the icon, name, description, mana cost, cast time and range. Drag it to an action bar. The proof adds no `SkillLineAbility` row for a class tab, so record spellbook placement separately from learning and casting. If it is missing from the book, try `/run print(C_Spell.GetSpellLink(1100500) or "Spell link unavailable")` to check the native link, and `/run C_Spell.PickupSpell(1100500)` out of combat to try placing it on an empty action-bar slot. You can also use `/cast Briarwood Flame` to test casting as a normal learned spell.
3. Use `.gm off` to test as a regular character. If cast-time or power cheats are active, turn them off with `.cheat casttime off` and `.cheat power off`. Use an unbuffed mana user without haste or spell cost modifiers and a hostile target that can survive repeated hits. Check for the Fireball visual, a two-second cast, a 50-mana spend and one direct Fire hit per cast. Ordinary, unresisted hits should land within **75–100**. A short sample may miss either endpoint. Mana regeneration can obscure the spend if you check the power bar after the cast. Check rejection on a friendly target, well outside spell range and with insufficient mana.
4. If an ordinary test character is available, have the GM select that character and run `.learn 1100500`, then repeat the client checks on the ordinary account with WoWEditor disabled. The experiment supplies the definition and uses GM learning for access. It does not add a trainer, item or quest that teaches the spell.
5. Log out and back in. Repeat after restarting worldserver. Check that the learned spell is still present and casts without teaching it again. Compare one existing Fireball spell before and after if the test character knows it.

When repeating the test, record the client build, server revision, damage distribution, mana spend, cast time and restart result separately. The reported live verification covers the results listed above.

If the server finds the spell but the client lacks its name, description or icon, check the client’s locale and start a new realm login. The optional `network.hotfix` trace can show which pushes the server offered and which records it sent. Look for **99071037–99071045**. A cached client can skip an already known request, so compare the trace with the actual spellbook or action-bar tooltip. A GM can select a hostile unit and try `.cast 1100500` without `triggered` to isolate the server cast path. That diagnostic cannot verify client learning, tooltip or action-bar behavior. [Optional hotfix logging](../../../../src/modules/WoWEditor/conf/woweditor.conf.dist#L28-L30) · [GM cast command](../../../../src/server/scripts/Commands/cs_cast.cpp#L91-L111)

## Remove the experiment

1. With the spell still loaded by worldserver, select each test character that learned it and run `.unlearn 1100500` using a GM with the unlearn permission. Select yourself when removing it from your own character. Remove test action-bar buttons and macros that refer to it, then log those characters out. The command takes a loaded spell, so do this while the installed definition is available. [Unlearn command](../../../../src/server/scripts/Commands/cs_learn.cpp#L452-L472)
2. In the configured character database, check for remaining learned copies. Continue once the query returns zero rows. If it returns a character, log in and use the same native unlearn flow.

   ```sql
   SELECT guid, active, disabled FROM character_spell WHERE spell = 1100500;
   ```

3. Stop worldserver and run [uninstall_hotfixes.sql](uninstall_hotfixes.sql) in the configured **hotfix** database. It checks ownership of the experiment’s records before removing them. Wait for `Removed Briarwood Flame (1100500) hotfixes.` A refusal means the records need to be inspected. After a successful removal, restart worldserver and reconnect. `.lookup spell id 1100500` should find no loaded spell. An old client cache can still display information about this ID. The realm can no longer resolve or cast it.

```text
mysql -u YOUR_DB_USER -p YOUR_HOTFIXES_DB < sql/manual/woweditor/briarwood_flame/uninstall_hotfixes.sql
```

## Automated verification

The disposable MariaDB regression checks the World preflight, typed loader queries, manifest IDs, exact tooltip bytes, collisions and install and uninstall rollback. It also verifies that existing rows survive. A separate disposable run replayed the base hotfix schema and all **115** shipped hotfix migrations before installing and removing the spell. The native fractional-rounding function produced the intended **75–100** bounds in a model of **300,000** unmodified hits. The existing WoWEditor C++ and Lua smoke suite also passed. The World preflight and installer still need to check your realm’s own records, and the in-game checklist covers the running server and client. [Regression script](test_hotfixes.py)

## What live spell publication would require

- **Build one complete definition.** The startup loader groups DB2 records by spell ID and difficulty. It then derives explicit targets, spell attributes and aura state, and builds rank, learning and proc indexes. A live publisher could initially accept only simple new direct-damage spells and initialize the corresponding subset per ID. Spells with triggers, aura scripts, ranks or skill lines add dependencies that need their own validation and registration. [Startup order](../../../../src/server/game/World/World.cpp#L1486-L1517) · [Spell assembly](../../../../src/server/game/Spells/SpellMgr.cpp#L2737-L2823) · [Derived target mask](../../../../src/server/game/Spells/SpellMgr.cpp#L3452-L3460)
- **Publish stable pointers.** The current runtime DB2 append mechanism supports direct lookups, while startup iterators omit appended records. A spell publisher would need an explicit registration path for the new `SpellInfo` and related indexes, with synchronized readers and immutable records. Active casts and auras retain spell pointers. The startup loader clears the spell store, which would invalidate those pointers. [DB2 storage](../../../../src/server/shared/DataStores/DB2Store.h#L106-L129) · [Spell lookups](../../../../src/server/game/Spells/SpellMgr.cpp#L706-L729) · [Store cleanup](../../../../src/server/game/Spells/SpellMgr.cpp#L2825-L2832) · [Aura spell lifetime](../../../../src/server/game/Spells/Auras/SpellAuras.h#L387-L397)
- **Persist and deliver before teaching.** Reserve spell and auxiliary IDs with explicit ownership, commit all records and an idempotent publication receipt together, and recover pending publications on restart. Activate the validated server definition and advertise its native hotfix bundle before granting the spell. The first runtime test would need to establish when the connected client can resolve the bundle and how a later login receives it. The existing Item Maker registry and delivery pacing give a precedent for those steps. [Item Maker activation](../../../../src/modules/WoWEditor/WoWEditorItemMaker.cpp#L127-L163)

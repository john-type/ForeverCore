# Current development status

**Snapshot for 10 December 2026** on `woweditor`. The initial Item Maker interface is recorded at [`18cae197`](https://github.com/john-type/ForeverCore/commit/18cae197371b4e7b9a9b804490ac9cb29251a9fc).

| Component | Version |
| --- | --- |
| Server module | 0.2.10 |
| Client addon | 0.2.11 |
| Protocol | 1 |
| Client used for live tests | WoW Forever 1.60.1.71037 (interface 16001) |

**Implemented** describes behavior present in the source. **Live verified** records an observation reported by the realm operator in the actual client. **Pending** identifies acceptance checks still open.

## Latest interface implementation

The Items workspace offers search in the Original and Custom libraries, read-only inspection of published items, and a new draft from scratch or from supported armor. Drafts have General, Stats, and Appearance tabs, donor selection, and an editor-rendered tooltip. Publish creates the item definition, and an inventory grant is a separate action. [Interface commit](https://github.com/john-type/ForeverCore/commit/18cae197371b4e7b9a9b804490ac9cb29251a9fc)

The realm operator verified automatic compatible appearance selection and both independent browsers in game. Addon 0.2.11 removed the inset square from the icon artwork in live testing. That session reported server module 0.2.9, so verification of the continuous equipment list awaits a realm running module 0.2.10. [Item Maker guide](WoWEditor-Item-Maker.md#make-and-preview-an-item)

Lua and C++ smoke checks passed, and the affected C++ translation units compiled in a CMake build. The full worldserver link, deployment, and live graphical workflow still need verification for this revision. Earlier live item tests used the command-driven backend. [Item Maker live checklist](WoWEditor-Item-Maker.md#publish-and-verify-two-items-in-one-session)

## Live-tested foundations

The realm operator verified clean database setup. ForeverCore created and initialized the fresh test databases and automatically applied all required creature editing migrations. The only manual SQL import was `sql/manual/woweditor/item_maker/install_hotfixes.sql` in the hotfix database. Neither historical glove experiment was needed. [Installation verification](WoWEditor-Installation.md#9-clean-installation-test)

| Area | Reported result |
| --- | --- |
| Connection and authorization | A GM connected to the editor, and an ordinary player was denied access. |
| Creature catalog and placement | Search, display preview, positioning, and persistent spawning worked. |
| Creature stats | Level, Health, Mana, and Armor endpoints worked. Live tests exercised level-dependent defaults and custom ranges. |
| Combat settings | Custom melee damage and attack speed worked. Natural ability damage remains governed by the creature’s spells. |
| Respawn and corpse decay | The two settings worked in game. An eligible corpse can delay the creature’s visible return. |
| Native creature names | A non-GM character with the addon disabled saw a saved custom name after worldserver restart. |
| Startup item creation | Briarwood Gloves showed a native icon and tooltip. The operator checked binding, equipment and appearance, attribute changes, chat links, and restart persistence. |
| Live item creation | Oakwood Gloves became available and showed native item data in the same logged-in session. |
| Multiple item publications | Alderhide and Hearthwork received distinct IDs in one session. The operator observed Custom registration, native item data, inventory copies, and recovery of the existing publication when repeating an identical request. |
| Ownership adoption | The earlier glove experiments appeared in Custom under their existing IDs. |

## Native custom spells

The realm operator confirmed initial in-game functionality for all four startup hotfix experiments on WoW Forever **1.60.1.71037**.

| Spell | Category | Reported result |
| --- | --- | --- |
| Briarwood Flame (`1100500`) | Direct damage | Learned and cast normally against enemies. Appeared in the native General spellbook tab with its tooltip and Fireball projectile. |
| Biting Cold (`1100501`) | Periodic damage | Dealt periodic Frost damage. |
| Shirtless Fury (`1100502`) | Simultaneous stat-modifying auras | Increased physical damage dealt and movement speed. |
| Flameguard (`1100503`) | Reactive damage | Dealt Fire damage to melee attackers. |

Exact damage distributions, resistance calculations, combat edge cases and restart persistence remain pending. Briarwood Flame’s exact mana consumption and Shirtless Fury’s measured modifier values also remain pending. [Direct-damage experiment](../sql/manual/woweditor/briarwood_flame/README.md#live-verification-on-build-160171037) · [Aura experiments](../sql/manual/woweditor/spell_auras/README.md#live-verification-on-build-160171037)

## Custom item test records

These examples record development tests. New installations can start with an empty Custom library.

| ID | Name | Test | Item level | Required level | Attributes | Armor | Durability | Sell price |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `399589` | Briarwood Gloves | SQL startup | 13 | 10 | +3 Agility, +2 Stamina | 41 native, 1 server bonus | 25 | |
| `399590` | Oakwood Gloves | Single live publication | 13 | 10 | +2 Strength, +3 Stamina | 41 | 25 | |
| `399600` | Alderhide Gloves | Generalized live publication | 13 | 10 | +2 Strength, +3 Stamina | 41 | 37 | 123 copper |
| `399601` | Hearthwork Gloves | Second publication in the same session | 14 | 11 | +4 Agility, +2 Stamina | 43 | 52 | 234 copper |

Equipping Briarwood Gloves increased Agility from 76 to 79, Stamina from 113 to 115, and armor from 171 to 219. The 48 armor gained comprises 41 shown in the native tooltip, 1 server-side bonus point, and 6 from Agility. The later test items used the native armor values.

The realm operator confirmed the generalized backend’s single-client checks, including the final native tooltip, durability, and restart checks. The detailed logs are unavailable in this snapshot. Other account and configuration checks are listed below.

## Pending verification

- Deploy server module 0.2.10 and confirm that Connection reports it with addon 0.2.11. Check wheel, scrollbar, search, and selection retention in the equipment list. Create two new armor drafts through the GUI in one session.
- Verify native tooltips, donor appearance, inventory grants, exact attributes, durability, prices, and interrupted publication recovery. Confirm the original items and creature workflow continue to work.
- Verify item use with the addon disabled on a later non-GM login. Test delivery to a second client that is online when an item is published.
- Verify that published items, including their exact durability, still work after restart with Item Maker authoring disabled.
- Complete named creature death, respawn, and grid reload checks, plus lifecycle checks for custom stat ranges.
- Check that the Custom library starts empty on a fresh realm as part of the in-game Item Maker checks.

The next planned milestone is to bring the latest official ForeverCore updates into `woweditor` and verify the existing WoWEditor workflows and all four custom spell experiments against the newer client builds. [Compatibility plan](WoWEditor-Roadmap.md#next-forevercore-and-client-compatibility)

## Known issues and limits

| Area | Notes |
| --- | --- |
| Temporary creature previews | Testing observed a blank preview nameplate and a brief client stutter. The cause remains open. |
| `.npc info` | Reports the creature template’s original server-side name. The custom name renders on the native nameplate, target frame, and tooltip. |
| Melee formula | Explicit Level overrides use ForeverCore’s class-level damage formula. Creatures at their inherited levels can use the imported per-hit table. |
| Caster mana regeneration | The core currently grants combat mana regeneration. Vanilla behavior and possible five-second-rule changes are upstream concerns. |
| Published items | Definitions open read-only. Editing and retiring published items require further work on cache handling and item lifecycle. |
| Item Maker schema | Installation currently requires a manual SQL import into the hotfix database. |
| Stat budgets | Item Maker validates whether the native item format can represent the requested stats. Gameplay balance remains a design decision. |
| Client compatibility | Live observations in this snapshot cover build 1.60.1.71037. Other client builds need separate validation. |

[Installation](WoWEditor-Installation.md) · [Architecture](WoWEditor-Architecture.md) · [Roadmap](WoWEditor-Roadmap.md) · [Changelog](WoWEditor-Changelog.md)

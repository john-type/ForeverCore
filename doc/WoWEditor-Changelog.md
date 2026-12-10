# Changelog

This changelog records major milestones. The linked commits provide the detailed history. Live observations refer to the development realm running WoW Forever 1.60.1.71037 unless another build is named.

## 10 December 2026 — Native custom spell live verification

- The realm operator confirmed Biting Cold (`1100501`) dealt periodic Frost damage, Shirtless Fury (`1100502`) increased both physical damage and movement speed, and Flameguard (`1100503`) dealt reactive Fire damage to melee attackers. [Aura experiment results](../sql/manual/woweditor/spell_auras/README.md#live-verification-on-build-160171037) · [Aura experiment commit](https://github.com/john-type/ForeverCore/commit/6ae7aaa31427a1349dc65b3e11d57382f9a7bedb)
- Earlier testing confirmed Briarwood Flame (`1100500`) could be learned and cast normally, with native General spellbook placement, a tooltip and Fireball projectile. Together the experiments cover direct damage, periodic damage, simultaneous stat-modifying auras and reactive damage. [Briarwood Flame results](../sql/manual/woweditor/briarwood_flame/README.md#live-verification-on-build-160171037) · [Direct-damage experiment commit](https://github.com/john-type/ForeverCore/commit/38202b4b6a205a959c93d66b93baf3d432f7cee4)
- Exact damage distributions, resistance calculations, edge cases and restart persistence remain open. The next milestone is official ForeverCore integration and compatibility testing for the editor and all four spell experiments. [Current status](WoWEditor-Status.md#native-custom-spells) · [Roadmap](WoWEditor-Roadmap.md#next-forevercore-and-client-compatibility)

## 8 December 2026 — Item Maker browser polish

Addon **0.2.11** and server module **0.2.10**.

- Applied one native icon treatment to the inventory grid, selected icon, and equipment thumbnails.
- Replaced the equipment picker's page buttons with continuous scrolling, name and item ID search, and a visible range and result count. Compatible appearances remain grouped.
- The realm operator confirmed the updated icon layout removes the inset square. The running realm reported module 0.2.9, so live verification of continuous equipment scrolling remains pending.

## 8 December 2026 — Independent inventory icons and equipment looks

Addon **0.2.10** and server module **0.2.9**.

- Added a searchable, continuously scrolling inventory icon grid. Icons are grouped by FileDataID and available across item classes and slots.
- Kept equipment choices filtered by armor type and slot, grouped by native appearance, and separate from the inventory icon.
- The existing native item and appearance records store the two choices. The publication receipt format preserves requests that use the donor's original icon. The realm operator verified both browsers in game. [Item Maker guide](WoWEditor-Item-Maker.md#make-and-preview-an-item)

## 8 December 2026 — Compatible appearance donors

Addon **0.2.9** and server module **0.2.8**.

- New drafts choose a compatible donor, and changing armor type or slot can replace an incompatible donor automatically.
- The Appearance tab lists compatible items by name and icon. Manual donor IDs remain available, and the server checks compatibility before publication.
- The realm operator verified automatic donor selection in game. [Item Maker guide](WoWEditor-Item-Maker.md#make-and-preview-an-item)

## 8 December 2026 — Item Maker interface

Addon **0.2.8** and server module **0.2.7**. [Commit `18cae197`](https://github.com/john-type/ForeverCore/commit/18cae197371b4e7b9a9b804490ac9cb29251a9fc)

- Added the Items workspace with searchable Original and Custom libraries. Published definitions open read-only, and supported armor can be copied into a new draft.
- Added General, Stats, and Appearance inspectors, compatible donor selection, native stat validation, and an editor-rendered draft tooltip.
- Added bounded draft and text requests, publication status and recovery, and a separate inventory grant.
- Passed Lua and C++ smoke checks. The affected C++ translation units compiled in a CMake build. Full worldserver linking, deployment, and live graphical acceptance remain pending.
- The interface uses the existing Item Maker schema in the hotfix database. Deployment requires the updated worldserver and addon. [Installation](WoWEditor-Installation.md)

## 8 December 2026 — Generalized live item publication

[Commit `1df401b5`](https://github.com/john-type/ForeverCore/commit/1df401b50e9e46e9f6cd0d8cd1e93c3daebc4b26)

- Added publication of multiple items, collision-checked allocation of stable IDs, and durable receipts for retrying a publication.
- Added ownership and allocator tables, a Custom catalog, adoption of the earlier experiments, and persistence of custom maximum durability.
- The realm operator reported publishing Alderhide Gloves (`399600`) and Hearthwork Gloves (`399601`) in one uninterrupted session. Both appeared in Custom and received native item data. The operator verified inventory grants and recovery of the existing item ID on an identical retry.
- The operator confirmed the final tooltip, durability, and restart checks. Non-GM item use, delivery to a second already-connected client, and restart with authoring disabled remain pending.
- Added `WoWEditor.ItemMaker.Enable` and the manual hotfix-database installer `sql/manual/woweditor/item_maker/install_hotfixes.sql`. [Installation](WoWEditor-Installation.md)

## 8 December 2026 — Live single-item publication experiment

[Commit `102310ea`](https://github.com/john-type/ForeverCore/commit/102310ea9e0fde31ff2f3aec14507654db4620a4)

- Added an opt-in GM item probe that registers a native item template and offers its hotfix records during an active login.
- The operator confirmed the previously absent Oakwood Gloves (`399590`) displayed a native tooltip and appeared in inventory during the same session.
- `WoWEditor.ItemProbe.Enable` defaults to off and controls the historical diagnostic commands.

## 8 December 2026 — First new native item

[Commit `ad8800f9`](https://github.com/john-type/ForeverCore/commit/ad8800f9c849a4a3410d24abbfe2d462079cc83f)

- Created Briarwood Gloves (`399589`) through new `Item`, `ItemSparse`, and `ItemModifiedAppearance` hotfix records. The experiment reused stock assets and used a world-database durability override.
- The operator verified the native tooltip, icon, equipment appearance, attributes, binding, chat link, and restart persistence. The server applied one additional armor point beyond the tooltip’s armor value.
- Retained the experimental SQL installers and cleanup scripts as historical references. [Briarwood Gloves](WoWEditor-Briarwood-Gloves.md)

## 8 December 2026 — Creature stat endpoint editing

Addon **0.2.7** and server module **0.2.6**. [Commit `0bb34a53`](https://github.com/john-type/ForeverCore/commit/0bb34a536e1fece199ea98b90df60dd28b5c6cdd)

- Added paired inputs for custom level and stat ranges, stat interpolation, per-level inherited melee inspection, and backward-compatible persistence.
- Added eight nullable columns in the automatic world migration `2026_12_06_04_world_woweditor_stat_ranges.sql`.
- Live testing verified customized levels and dependent stats, independent health, mana, and armor values, and the expected base armor after removing Frost Armor. Full lifecycle checks remain pending.

### Preceding stat input investigation

- [`0fa228eb`](https://github.com/john-type/ForeverCore/commit/0fa228ebb3c46f308150c168bf54fd5203c0b6fa) attempted to address inherited ranges by clearing the edit box on focus. In live testing, all four inherited range fields still reverted and lost their visible context while focused.
- [`65947ab7`](https://github.com/john-type/ForeverCore/commit/65947ab720512124e5f8802a2f06e1be4c847afa) restored the visible values on focus and added opt-in tracing in addon 0.2.6. The live trace showed the scalar validator rejected range text before sending a request. The endpoint fields introduced in 0.2.7 addressed that mismatch.

## 6–7 December 2026 — Native creature naming

Addon versions **0.2.4–0.2.5**.

- Verified the native `SpellOverrideNameID` field using a stock record, then verified a newly authored record in the native client.
- Added persistent individual names through the world migration `2026_12_06_03_world_woweditor_spawn_names.sql`.
- [`11e92759`](https://github.com/john-type/ForeverCore/commit/11e9275988a68e966cd192eed07ce86de5eedd65) staged private name hotfixes during preview, reused the record on Save, and paced delivery. Subsequent named saves for Hogger and Patchwerk succeeded without disconnecting. The cause of the earlier disconnects remains undetermined.
- A non-GM character with the addon disabled saw a saved custom name after worldserver restart. Temporary preview cosmetics, death and respawn, and simultaneous independent client testing remain open.

## Earlier December 2026 — Creature Editor foundation

- Added native connection and authorization, searchable creature and model catalogs, detachable 3D preview, precise placement, Save, Cancel, Delete, and the General and Position inspector.
- Added per-spawn level, health, mana, and armor, plus respawn delay, corpse decay, minimum and maximum melee damage, and attack speed. Gold pencil markers identify authored overrides.
- World migrations `2026_12_06_00` through `2026_12_06_02` created and extended the spawn stat override table.
- Live investigation showed that an eligible corpse can delay the creature’s visible return. Natural spells and target combat skill can account for damage outside the authored base melee range.

[Current status and outstanding checks](WoWEditor-Status.md)

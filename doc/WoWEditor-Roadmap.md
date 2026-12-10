# Development roadmap

The roadmap is a priority guide, not a schedule or promise of compatibility. Establish technical feasibility in small isolated experiments before building complete editors. Preserve working features and keep the workload sustainable.

## Next: ForeverCore and client compatibility

- Integrate the latest official ForeverCore updates into `woweditor`. Keep `forever` unchanged.
- Repeat the existing creature and item workflows on the newer supported client builds, including native creature names, placement and saved overrides, and item publication and use.
- Recheck all four custom spell experiments on each tested build. Confirm their startup DB2 hotfix records and IDs still load and verify the native client behavior for each spell. Record the server revision and client build with each result. [Current spell verification](WoWEditor-Status.md#native-custom-spells)

## Item Maker acceptance

- Deploy and live-test the icon layout and continuous equipment browser (addon 0.2.11 / module 0.2.10).
- Verify multiple GUI publications, retries, native tooltips and inventory grants; verify existing creature and item content.
- Verify items published through the GUI after a non-GM login and a restart with authoring disabled. Test delivery to an already connected second client when practical.
- Integrate the Item Maker schema with ForeverCore’s automatic database updates in a future milestone. Verify both a fresh install and an upgrade from the manual installer, preserving published items, ownership records, and allocator progress.

## Future item authoring expansion

1. Refine the initial General, Stats and Appearance tabs after live feedback. Extend browsing and filters where useful, without adding clutter.
2. Prototype a rotatable character preview using the selected equipment appearance.
3. Add item balancing support: exact native calculations, recommended stat budgets, an estimated item level calculator, required level suggestions, and comparisons with existing equipment. Derive recommendations from actual Vanilla/Forever items; never confuse representable stats with balanced stats. Make recommendations advisory, not hard restrictions.
4. Investigate weapons, shields, jewelry, trinkets and other equipment categories. Handle native damage curves, attack speed, durability and slot-specific rules.
5. Investigate ordinary consumables, junk, quest items, recipe items and existing spell effects. Prove correct item use, charges, cooldowns and persistent effects before extending the UI.
6. Research safe editing/versioning of published custom items. No deletion of definitions still referenced by inventories or other game content.

### Character preview feasibility

The Forever build 71037 API exposes `DressUpModel:TryOn` with an existing item link or a native modified appearance ID. Blizzard's wardrobe uses the latter for armor and implements mouse rotation and zoom. A standalone client proof of concept can try Fine Leather Gloves (2312) and Forest Leather Gloves (3058) on the same avatar, then test rotation, zoom, replacing and clearing the slot, and waiting for donor data to load. The draft can remain unpublished throughout the test. [Forever TryOn API](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_APIDocumentationGenerated/FrameAPIDressUpModelDocumentation.lua#L223) · [Classic wardrobe](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_Collections/Classic/Blizzard_Wardrobe.lua#L776) · [Rotation and zoom](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_Collections/Shared/Blizzard_Wardrobe_Sets.lua#L744)

## Spell Maker and profession recipes

The startup data path has demonstrated four native custom spell categories on 1.60.1.71037. Continue the quantitative gameplay, persistence and cross-build checks before expanding authoring. [Live results and verification limits](WoWEditor-Status.md#native-custom-spells)

Individual runtime `SpellInfo` registration and client hotfix delivery remain future research. Any design needs to preserve existing spell and aura pointers and avoid global spell-store reloads. Later experiments can cover healing and item effects, with separate checks for targeting, cooldowns, proc rules, stacking and immunity. New mechanics may require C++ or scripting beyond existing aura and effect types.

Example designs (not implemented):

| Concept | Gameplay intent |
| --- | --- |
| Scroll of Flameguard | Temporary retaliatory fire damage against melee attackers. |
| Scroll of Winter's Grasp | Situational slowing effect on attackers, with proc/stacking restrictions. |
| Frost-tipped Arrows | Hunter ammunition with a modest chance to slow; trade damage for control and avoid permanent kiting. Ammo-specific proc support is unverified. |
| Rare cooking recipe | A meaningful consumable from an encounter or exploration reward. |

Recipe Maker would compose recipe item, learning spell, crafting spell, profession availability, reagents, output and effects. Validate profession UI and learning before publication. Talent Maker is a later, more complex extension.

## Creature Editor expansion

- A shared, read-only **Stats at Level** inspector to sample all level-dependent stats without changing the spawn. Replace or clarify the current individual melee sample selector if appropriate.
- Classification, creature type, faction, size and movement speed.
- Wandering controls, spawn pools and visual waypoint paths, including wait time, facing and walk/run behavior.
- Abilities editor using existing spells and SmartAI triggers, with safe handling of inherited scripts and dedicated C++ AI. Spawn-specific SmartAI lists can replace inherited behavior, so do not assume append semantics.
- Independent reusable creature templates with new entry IDs. Keep Save Spawn separate from creating a new template; stock template modification is not a default operation.
- Loot editing and content relationships, including item rewards and drop rates. Ensure authored content can be earned through play.

A possible alternate melee scaling mode anchored to native imported damage is deferred. Keep ForeverCore's existing formula available and do not change ordinary realm combat globally to solve a creative authoring preference.

## Quest Maker

Create quests through editable parchment, with title, story, objectives, rewards, availability and quest-giver selection. Start with kill, collect and talk objectives; expand toward exploration, use-item, escort and combined objectives. Reference existing and Custom items and creatures. Investigate native quest data delivery and live status updates before claiming immediate publication.

## Boss Maker and scripting

Support readable encounter timelines, health thresholds, cast timers, dialogue, sounds, emotes, summons, gameobjects, phase transitions, loot and reset/wipe conditions. Keep simple, challenging gear checks possible without forcing complex mechanics. Investigate modern Eluna compatibility with ForeverCore as an optional advanced scripting layer, including map threading and safety. Integration is not yet established.

A representative creative example is a boss that throws away an item of clothing at a health threshold, gains a temporary damage buff, and can be returned to normal by a player retrieving and using the object. This would connect animations, gameobjects, spells, items, encounter logic and loot. Suitable existing visual assets and the complete mechanic still need investigation.

## Environment Editor

Explore native weather, fog, lighting transitions, regional ambience and music. Start with existing zone light presets and supported server controls. New lighting DB2 records, dynamic terrain swapping, seasonal foliage and snow accumulation are separate client/asset challenges. Provide a sound browser for dialogue and ambience if feasible.

## Long-term platform direction

Reuse explicit Original/Custom ownership across content types where it fits. Consider a companion desktop interface while preserving native in-game workflows. Generalize native publication, dependency validation, cache handling and safe content lifecycle operations incrementally. New textures, models, sounds or terrain may require client asset packaging; do not assume hotfixes can replace all CASC work.

See [Vision](WoWEditor-Vision.md) for design principles and [Status](WoWEditor-Status.md) for current verification.

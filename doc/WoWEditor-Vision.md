# Vision and design philosophy

**Cozy first. Powerful underneath. Everything earned.**

## A workshop inside Azeroth

WoWEditor exists to make building a Warcraft world as enjoyable as exploring one. Its purpose is to let realm creators author content directly inside the game, see how their work fits into the world, and then experience that content through normal gameplay.

The target is the atmosphere and pacing of Vanilla Warcraft, not a literal reconstruction of every historical detail. New settlements, encounters, equipment, professions and stories should feel as though they belong in that world. Powerful underlying technology should enable creative freedom without making the interface feel like a database administration tool.

## Gameplay principles

- Exploration should reward curiosity. Hidden encounters, unusual recipes and rare items should be discoveries, not a checklist of guaranteed rewards.
- Progression should be meaningful. Equipment upgrades, levels and profession milestones should matter. Scarcity and pacing are design tools, not inconveniences to eliminate automatically.
- Challenges should be fair and readable. Gear checks, dangerous pulls, crowd control, tank survivability and healer mana can create depth without excessive encounter mechanics.
- Professions should contribute to the world. Crafted equipment and situational consumables can offer meaningful alternatives to standard loot.
- Power should be earned. Administrative creation and testing are separate from legitimate character progression; normal players and guild members earn their rewards through gameplay.
- The world should remain atmospheric. Weather, lighting, music, travel and the spaces between encounters are as important as the encounters themselves.

## Interface principles

Use the visual vocabulary of the existing game: parchment, warm browns, restrained gold highlights, familiar Blizzard controls, red action buttons and readable fonts. Prefer movable, compact windows that leave the world visible. Reuse established controls rather than introducing a new interaction style for every feature.

An editable field must communicate its behavior. Focusing a numerical field should not erase its visible value. Distinguish editable settings from read-only inspection. Show customization indicators and clear reset actions where appropriate. Prefer brief, contextual errors over long hover explanations. Advanced controls should appear when they are relevant.

## Content ownership and safety

Original content is the foundation, not disposable source material. Prefer independent custom definitions, explicit ownership and per-spawn overrides to destructive changes. Original and Custom libraries should distinguish stock realm content from editor-authored content. Where copying is supported, a new ID should preserve the source definition.

Publishing a definition is separate from granting it to a character or placing it into normal progression. Published content must remain usable when authoring is disabled. Normal players should not need the editor to see or use native content. New client assets, if ever required, are a separate challenge from hotfixing existing data.

## Long-term direction

A creator should eventually be able to populate a remote settlement, write quests, design rewards, assign creature abilities, create useful profession recipes and build memorable bosses without leaving Warcraft. Item and spell creation should interoperate with creature, quest and encounter tools. A reusable publication layer should grow from proven implementations rather than premature generalization.

This is a long-term creative project. Prefer sustainable, incremental improvements to feature accumulation. A polished small workshop is more valuable than an unfinished collection of large systems.

See [Roadmap](WoWEditor-Roadmap.md) for proposed tools and [Status](WoWEditor-Status.md) for what is available today.

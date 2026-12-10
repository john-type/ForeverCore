# WoWEditor

**Cozy first. Powerful underneath. Everything earned.**

WoWEditor is an in-game content creation toolkit for the ForeverCore server and WoW Forever client. It combines a native Lua addon with an optional C++ server module, allowing authorized realm creators to work directly inside the game world. Ordinary players interact with published native content without needing the editor.

The project currently supports persistent creature placement and customization, including individual names and level-dependent statistics, and the creation of new armor items through native DB2 hotfixes. A generalized item publication engine has been tested in a running realm. The first graphical Item Maker interface is implemented and awaiting live acceptance testing.

Four native custom spell experiments using startup hotfixes have passed initial in-game checks on WoW Forever 1.60.1.71037. [Spell verification status](WoWEditor-Status.md#native-custom-spells)

## Start here

| Guide | Purpose |
| --- | --- |
| [Installation](WoWEditor-Installation.md) | Set up, update, rebuild, back up or restore a realm. |
| [User manual](WoWEditor-User-Manual.md) | Learn the Creature Editor and Item Maker workflows. |
| [Status](WoWEditor-Status.md) | Check current versions, verified capabilities and remaining tests. |
| [Vision](WoWEditor-Vision.md) | Understand the creative and gameplay philosophy. |
| [Roadmap](WoWEditor-Roadmap.md) | See planned tools and priorities. |
| [Architecture](WoWEditor-Architecture.md) | Understand the server, addon, persistence and native publication systems. |
| [Changelog](WoWEditor-Changelog.md) | Follow major development milestones. |
| [Contributing](WoWEditor-Contributing.md) | Follow branch, implementation, testing and documentation conventions. |

## Detailed reference documents

The following existing documents remain useful as feature-specific references and historical test records. Use the consolidated installation guide for current setup requirements; historical experiment installers are not prerequisites.

- [Core setup](ForeverSetup.md)
- [Original module documentation and naming](WoWEditor.md)
- [Creature placement design and historical checks](WoWEditor-Phase2.md)
- [Creature statistics and live checks](WoWEditor-Spawn-Stats.md)
- [Item Maker implementation and live checks](WoWEditor-Item-Maker.md)
- [Briarwood Gloves experiment](WoWEditor-Briarwood-Gloves.md)
- [Oakwood Gloves experiment](WoWEditor-Oakwood-Gloves.md)
- [Briarwood Flame native spell experiment](../sql/manual/woweditor/briarwood_flame/README.md)
- [Native aura spell experiments](../sql/manual/woweditor/spell_auras/README.md)

## Repository and documentation baseline

All WoWEditor development takes place on [`woweditor`](https://github.com/john-type/ForeverCore/tree/woweditor).

The implementation described here was reviewed on 8 December 2026 at commit [`18cae197`](https://github.com/john-type/ForeverCore/commit/18cae197371b4e7b9a9b804490ac9cb29251a9fc). The [status guide](WoWEditor-Status.md) records the client build, test results, and pending verification.

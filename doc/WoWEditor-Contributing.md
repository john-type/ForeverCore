# Contributing to WoWEditor

WoWEditor extends ForeverCore with in-game authoring tools. Keep changes focused on the editor and preserve existing realm data and player-owned content.

## Repository and data practices

- Develop editor changes on `woweditor`. Reserve `forever` for upstream maintenance and preserve its history.
- Scope changes to the feature or regression under review. Separate unrelated core gameplay changes from editor work.
- Preserve existing custom definitions, spawn IDs, ownership receipts, inventory references, and allocator progress. Reuse a retired hotfix identity only under an explicit cache and compatibility policy.
- Prefer additive migrations. Verify a fresh installation and an upgrade from the previously supported schema when changing persistence.
- Keep realm credentials, keys, database backups, private diagnostic data, and local client files outside version control.

## Implementation workflow

1. Confirm the current branch and source revision. Read the status, architecture, and affected feature guide before changing behavior. [Status](WoWEditor-Status.md) · [Architecture](WoWEditor-Architecture.md)
2. Reproduce the issue or establish a focused proof of concept. For a new native data type, verify a collision-free identity and actual client use before building the full interface.
3. Keep presentation, transport, validation, persistence, and native registration separate. Use the existing core calculation paths for gameplay values.
4. Extend automated coverage where existing tests would miss the change. Relevant cases include invalid input, inherited values, reset, compatibility, duplicate requests, and interruption after a write.
5. Compile the affected code, then run the full worldserver build and link for deployment. Run the relevant live checks on a test realm. Record the environment and the distinction between automated results and live observations.
6. Update the affected guides, configuration examples, and migration instructions as part of the change. Include the tested revision and any required deployment or recovery steps.

## Technical conventions

Follow the surrounding ForeverCore C++ and Lua conventions. Bound and validate user-controlled text and numbers, return explicit error states, and authorize each mutation in the server handler. Keep native rows alive for the lifetime of their references and use registry lookups safe for concurrent readers. Insert individual records through an appropriate runtime publication path.

For transactional writes, verify the durable receipt before activating native state. Handle an ambiguous commit by querying the same request key. An identical normalized request should resolve to the same definition. Restore interdependent definitions and inventories together when rolling back a test realm.

## Interface conventions

- Reuse the editor’s parchment panels and native controls. Use consistent labels and clear visual states for editable fields and read-only inspection.
- Preserve a draft as users move between controls. Keep the entered value visible while explaining input errors.
- Use explicit New Item and Use as Template actions to open editable drafts. Keep library entries read-only.
- Use compact, movable windows. Show controls relevant to the selected content and give short, actionable feedback.
- Keep the actions to publish a definition, place a spawn, grant equipment, and assign loot distinct. Keep administrative grants within authorized workflows.

## Automated testing

Run the module suite from the repository root.

```bash
bash src/modules/WoWEditor/tests/run.sh
```

The suite requires a C++20 compiler and a Lua interpreter compatible with the addon. It accepts `CXX`, `LUA`, and `SANITIZE=1` for toolchains with AddressSanitizer and UndefinedBehaviorSanitizer. On Windows, use a compatible shell and toolchain or a separate test environment. [Test runner](../src/modules/WoWEditor/tests/run.sh)

The runner covers protocol smoke tests and deterministic parser stress, spawn stat and melee math, mocked creature catalogs and server hooks, native item detail and grant logic with mocked core types, and Lua addon workflows. Record database integration, the full worldserver build and link, and actual-client acceptance independently.

## Live acceptance

| Area | Representative checks |
| --- | --- |
| Authorization | GM access, ordinary-account denial, feature switches |
| Creature placement | Catalog, display, movement, cancellation, save, and staged deletion |
| Creature statistics | Fixed and ranged levels, independent endpoints, inheritance, invalid values, respawn, grid reload, and restart |
| Naming | Private preview, saved native name, later normal login, and persistence |
| Item publication | Two independent publications in one session, native tooltips, icons, worn models, attributes, durability, price, binding, and chat links |
| Item safety | Read-only Original and Custom entries, same-key recovery, separate grants, and existing player copies |
| Later login | Ordinary account with the addon disabled and published definitions after a restart with authoring disabled |
| Multiplayer | An already-connected independent client receiving and using newly published native content |
| Installation | Fresh schema and upgrade from a supported schema with the historical experiments optional |

Use the relevant feature checklist. Record the source revision, client build, server and addon versions, exact entity or item IDs, expected and observed results, and unrun scenarios. Verify schema or runtime changes on a disposable realm before deploying to an established world. [Item Maker live tests](WoWEditor-Item-Maker.md#publish-and-verify-two-items-in-one-session) · [Creature statistics](WoWEditor-Spawn-Stats.md)

## Maintaining the documentation

Update the affected guide alongside a behavior, installation, or implementation change. Update both [Status](WoWEditor-Status.md) and [Changelog](WoWEditor-Changelog.md) when new evidence changes the verification record, including when a pending test passes or uncovers a regression. Record the date, revision, versions, and observed result. Keep the documented implementation baseline aligned with the branch and revision the guides describe. Identify the revision of a test separately when it differs from the current documented baseline.

| Document | Update when |
| --- | --- |
| [Index](WoWEditor-Index.md) | Entry points or the documented baseline change |
| [Status](WoWEditor-Status.md) | Versions, functionality, verified results, or pending work change |
| [Installation](WoWEditor-Installation.md) | Setup, build, SQL, configuration, or recovery changes |
| [User manual](WoWEditor-User-Manual.md) | Workflows, controls, or feature scope changes |
| [Architecture](WoWEditor-Architecture.md) | Protocol, persistence, ownership, or native registration changes |
| [Roadmap](WoWEditor-Roadmap.md) | Development priorities or deferred work change |
| [Changelog](WoWEditor-Changelog.md) | A milestone lands or new evidence changes its recorded verification |
| [Vision](WoWEditor-Vision.md) | Product goals or gameplay principles change |

Keep historical experiment instructions as optional references. Distinguish supported behavior, experimental results, and planned functionality.

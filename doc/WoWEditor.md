# WoWEditor Phase 1

WoWEditor is a client addon and an optional ForeverCore module for a local development realm. Phase 1 checks that the addon can reach the module, receive a versioned reply, and show the account's access status.

The [WoWEditor documentation index](WoWEditor-Index.md) links to the current installation guide, user manual, architecture, and verification status. This page also preserves the original connection and creature naming investigations.

## Source investigation

The Phase 1 investigation began from `forever` at commit `25be61f58f48b6e7bc8eda1146af8e1c73c82470`. The editor is maintained on the `woweditor` branch of `john-type/ForeverCore`.

| Source | Finding |
| --- | --- |
| `src/modules/CMakeLists.txt` and `src/modules/README.md` | The build discovers optional static modules and generates their script loader. WoWEditor uses that system and supplies its own config. |
| `src/server/game/Chat/Chat.cpp` | The built-in `TrinityCore` addon prefix has a ping and acknowledgment. Its server-to-addon packet is a precedent for the WoWEditor reply. |
| `src/server/game/Handlers/ChatHandler.cpp` and `src/server/game/Scripting/ScriptMgr.h` | The server calls the `PlayerScript` addon-message hook after resolving the whisper recipient. WoWEditor handles its own prefix, character-to-self whispers, and request frames. The client ignores the echoed request. |
| `src/server/game/Server/WorldSession.h` and `src/server/game/Accounts/RBAC.h` | The authenticated world session supplies account security and RBAC. WoWEditor requires the Game Master security level or higher and the existing NPC-add permission. |
| `src/server/scripts/Commands/cs_wp.cpp` and `src/server/game/Movement/Waypoints/WaypointManager.cpp` | Waypoint commands visualize paths with temporary creature summons tracked by GUID. This is a precedent for a later preview implementation. |
| `src/server/scripts/Commands/cs_npc.cpp` | The NPC add command uses the existing creature creation, world database, and live grid registration APIs. Phase 1 needs no character or world data changes. |

The addon targets WoW Forever's 1.60.1 interface (`16001`). Its transport uses the Forever client APIs `C_ChatInfo.RegisterAddonMessagePrefix`, `C_ChatInfo.SendAddonMessage`, and `CHAT_MSG_ADDON`. The module checks the authenticated sender and receiver on the server. The addon checks its own sender name, distribution, pending request ID, and response shape before showing a result. [Forever client API definitions](https://github.com/Gethe/wow-ui-source/blob/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/ChatInfoDocumentation.lua)

`WoWEditorScripts.cpp` owns the ForeverCore hook, configuration, permission check, and reply packet. The existing NPC-add permission lets the test use stock GM roles without an RBAC migration. `WoWEditorProtocol.cpp` parses requests and builds replies independently of the game session, which makes it possible to test both sides of the protocol without a running realm. `WoWEditor.lua` builds the native in-game panel and shows the server's result.

## Protocol version 1

`WoWEditor` is the addon-message prefix. Use the `WHISPER` distribution with the current character as the target. A request ID is eight lowercase hexadecimal characters. The addon keeps one connection test in flight at a time.

```text
Q|1|a17f0001|HELLO
R|1|a17f0001|OK|0.1.0|HELLO
R|1|a17f0001|ERR|0.1.0|FORBIDDEN
```

Response fields are the direction, server protocol version, request ID, result, server module version, and result value. `HELLO` returns `HELLO`, `PING` returns `PONG`, and `GET_CAPABILITIES` returns `HELLO,PING,GET_CAPABILITIES`. The Test Connection button uses `HELLO`.

| Error code | Meaning |
| --- | --- |
| `DISABLED` | The module is present and its runtime switch is off. |
| `FORBIDDEN` | The current server session lacks the required access. |
| `BAD_REQUEST` | The server could identify the request but its format was invalid. |
| `VERSION_MISMATCH` | The requested protocol version is unsupported. |
| `UNKNOWN_OPERATION` | The request names an unsupported operation. |

The core caps addon prefixes at 16 bytes and normal addon-message bodies at 255 bytes. WoWEditor caps control requests at 64 bytes, editor operation requests at 240 bytes, and response values at 200 bytes. The module uses the existing addon chat throttle and applies operation-specific limits. Requests that cannot be correlated to a valid ID are discarded. Catalog results use pagination. [Protocol and transport details](WoWEditor-Architecture.md)

## Download and build the module

1. Open a terminal in the folder where you keep your projects. Clone `woweditor` into its own folder so you can build it alongside your existing ForeverCore checkout.

   ```sh
   git clone --depth 1 --branch woweditor --single-branch https://github.com/john-type/ForeverCore.git ForeverCore-WoWEditor
   cd ForeverCore-WoWEditor
   ```

2. Run the commands below from the source folder. If you already have a CMake build directory for this checkout, you can use its name in place of `build` and keep its toolchain settings.

   ```sh
   cmake -S . -B build -DSERVERS=ON -DSCRIPTS=static -DBUILD_WOW_EDITOR=ON
   cmake --build build --config RelWithDebInfo --target worldserver --parallel 2
   ```

   Use your usual configuration in place of `RelWithDebInfo` if you build `Release` or another configuration. For a fresh build, install the dependencies in [ForeverSetup.md](ForeverSetup.md) and set any compiler or dependency paths your OS setup needs. An existing working server already has the extracted game data. A repack alone contains a prebuilt executable, so use the source setup for the custom module.
3. Look for `Modules: AddSC_wow_editor` in the CMake configure output. A standard Windows build puts `worldserver.exe` under `build/bin/<configuration>/`, and the standard Linux build layout is `build/bin/<configuration>/bin/worldserver`. Stop your **test** worldserver and deploy the new executable using your normal build/install layout. Keep the previous executable and your working config files so you can switch back. Keep using your existing test database and `DataDir` settings.
4. Keep your realm's existing `worldserver.conf.d/woweditor.conf`. For a first installation, copy `woweditor.conf.dist` to that path as `woweditor.conf`, keep the `[woweditor]` header, and set `WoWEditor.Enable = 1` there. Confirm `AddonChannel = 1` in the realm's main `worldserver.conf`. [Configuration template](../src/modules/WoWEditor/conf/woweditor.conf.dist)
5. Start the test worldserver and look for `Loaded additional config file` with the path to your active `woweditor.conf`. Set `WoWEditor.Enable = 0` and restart to disable editor requests. Rebuild with `-DBUILD_WOW_EDITOR=OFF` to omit the editor module from the executable.

### Keep your configuration across rebuilds

With `COPY_CONF=ON` (the default), CMake copies `woweditor.conf.dist` after linking worldserver and during installation. Worldserver reads the active `woweditor.conf` because the drop-in loader selects files ending in `.conf`. You can replace the executable or reinstall into the same realm directory and keep your existing `woweditor.conf` with `WoWEditor.Enable = 1`. Use the distributed template to check for new options. The editor, Item Maker authoring, and both diagnostic probes default to `0`. [Worldserver install rules](../src/server/worldserver/CMakeLists.txt)

Keep the realm's `worldserver.conf` and its complete `worldserver.conf.d` directory outside any build folder you plan to delete. In a new build directory, enable `BUILD_WOW_EDITOR` again. Start the new executable with the same realm configuration as before. On Windows the default paths are relative to the working directory. To select the same files explicitly, add these arguments to your usual worldserver command, substituting the paths you already use.

```cmd
worldserver.exe --config "C:\ForeverRealm\worldserver.conf" --config-dir "C:\ForeverRealm\worldserver.conf.d"
```

The `--config-dir` argument selects the directory for **all** additional worldserver configs. Verify the reported path to `woweditor.conf` at startup. Leave `WoWEditor.NameProbe.Enable = 0` for regular name editing. Temporarily enable it to use `.woweditor nameprobe`. To enable editor debug messages, network warnings, or a native hotfix trace, copy the relevant commented examples from the template into your active file and uncomment them. If another config already defines the logger, use that existing entry. [Configuration template](../src/modules/WoWEditor/conf/woweditor.conf.dist)

## Install and test the addon

1. Exit the WoW Forever client. Copy the entire `src/modules/WoWEditor/addon/WoWEditor` folder to `World of Warcraft/_forever_/Interface/AddOns/`, or extract `WoWEditor-addon.zip` into `AddOns` if you have the standalone ZIP. The installed `.toc` should be at `_forever_/Interface/AddOns/WoWEditor/WoWEditor.toc`.
2. Start WoW Forever, open **AddOns** on the character screen, and enable **WoW Editor**. Log in to your local realm with a GM or admin account.
3. Type `/woweditor`. If the editor workspace opens, click **Connection** to open the diagnostics window. Check the addon version and click **Test Connection**. Expect a sent request followed by a matching acknowledgment, server module and protocol versions, and an authorized status. Try `/we` to close and reopen the window.
4. Log in with a regular account on the same test realm. Run the same test and expect a reply showing the module is available and access is denied.
5. Disable `WoWEditor.Enable` and restart the worldserver. Run the test again and expect the disabled response. Re-enable it and restart when finished. Check ordinary chat and another addon, if available, on the same test realm.

If the addon reports a timeout, record the exact client build from the login screen and the WoWEditor log. Check that the correct `worldserver` binary is running, `AddonChannel` is enabled, and the connection test was sent while out of combat. A timeout leaves the server and permission statuses unknown. Use the optional server debug logs to check whether the same request ID reached the module. A client send failure, a request rejected by chat handling, and a missing server module can all prevent a reply.

## Save an individual creature name

WoWEditor lets you name an individual creature as you place it. The newly saved spawn uses the same creature entry and template behavior. Each spawn can have its own name, while the catalog continues to show the template name. Version 0.2.5 also shows the name in the private placement preview.

### Install naming support

1. From your WoWEditor source worktree on `woweditor`, run `git pull --ff-only origin woweditor`. Rebuild the current `worldserver` with `BUILD_WOW_EDITOR=ON`, using your existing build directory and configuration. [Build instructions](#download-and-build-the-module)
2. Stop the WoWEditor realm's worldserver and confirm the database name in that realm's `WorldDatabaseInfo`. Version 0.2.5 reuses the name table from 0.2.4. If this is the realm's first naming installation, select that world database in your database client and execute `2026_12_06_03_world_woweditor_spawn_names.sql` there. Deploy the rebuilt worldserver and start the realm with `WoWEditor.Enable = 1`. [Spawn names migration](../sql/custom/world/2026_12_06_03_world_woweditor_spawn_names.sql)
3. Exit WoW Forever. Replace the entire installed `_forever_/Interface/AddOns/WoWEditor/` folder with `src/modules/WoWEditor/addon/WoWEditor` from the updated worktree. Relaunch and sign in with a GM account. [Addon installation](#install-and-test-the-addon)

### Name and place a creature

1. Select a creature in the catalog and click its name in the parchment heading. Enter a name such as **Briar Glen Keeper** and press **Enter** to commit the draft. Use 1–48 ASCII characters from letters, spaces, apostrophes, and hyphens. Include at least one letter and keep spaces away from either end.
2. Choose **Preview NPC** and check the name above the private preview. While the preview is active, edit the heading again and press **Enter** to update its name. To restore the template name, clear the heading and press **Enter**, or choose **Reset to Default**.
3. Position the creature and click **Save**. Record the returned spawn ID. After a successful Save, WoWEditor keeps the name in the draft for another placement of that creature. **Cancel** discards unsaved edits and returns to the last confirmed draft. A previously saved spawn retains its own name.

The migration adds an optional world-database table for name hotfix records. The server uses native `SpellOverrideName` hotfixes and the creature's native unit update. The name record and unit update travel on separate connections. If an observer sees the template name on first sight, check again after retargeting, returning to visibility range, and reconnecting. Deleting a spawn clears its name binding. Its record ID remains reserved because a client may still have the old name in its cache. [Spawn names migration](../sql/custom/world/2026_12_06_03_world_woweditor_spawn_names.sql)

Preview names stay in server memory and are offered only to the placing player's session. The server waits until it sends the requested native hotfix reply before assigning the name to the preview. A named Save persists that same name record. Check the name displayed in game to see when the client applies it. Live saves now offer only newly queued name records, with offers batched per session. The realm's existing AntiDOS rules still apply. [Preview handling](../src/modules/WoWEditor/WoWEditorPlacement.cpp) · [Native hotfix delivery](../src/server/game/Handlers/HotfixHandler.cpp)

The addon checks `GET_NAME_CAPABILITIES` for `SPAWN_NAME`. Availability depends on the enabled editor, GM permissions, and the loaded spawn-name table. `WoWEditor.NameProbe.Enable` controls only the diagnostic chat commands. With version 0.2.5, `PREVIEW_START|entry|display` accepts an optional third argument for the escaped name, and `PREVIEW_NAME|token|name` changes the active preview using the same name rules. A `-` restores the template name. A named `SPAWN_SAVE` carries the escaped name as the optional final field after the stat, respawn, corpse, and melee fields. The 0.2.4 addon can still save names with the updated server. Install the 0.2.5 addon to see and edit names during Preview NPC. [WoWEditor protocol](../src/modules/WoWEditor/WoWEditorProtocol.cpp) · [Existing placement fields](WoWEditor-Spawn-Stats.md#persistence-and-protocol)

### Live verification on 0.2.5

The realm operator reported these results on 7 December 2026 with Forever client `1.60.1.71037` and WoWEditor 0.2.5 (`11e92759`).

- Custom names appeared during **Preview NPC** and in the native nameplate, target frame, and mouseover tooltip.
- Named saves for Hogger (`448`) and Patchwerk (`16028`) completed without disconnecting.
- After a worldserver restart, a non-GM account with the WoWEditor addon disabled confirmed that **David Smashelhoff** was still present under the custom name.

Death and respawn persistence and simultaneous multiplayer delivery remain pending.

### Verify a saved name in game

1. Place one named creature beside a creature of the same entry with its original name. Use `.npc info` to compare their entries and match each individual spawn ID. Check the named creature's nameplate, target frame, and mouseover tooltip. Confirm its title and the other creature's name.
2. Kill the named creature and let it respawn normally. Recheck the same spawn ID and its three name displays. Unload and reload the area, then restart the worldserver and repeat the check. Track the exact spawn ID so a neighboring creature of the same entry cannot be mistaken for the saved creature.
3. When a second client is available, keep an ordinary player with WoWEditor disabled online while the GM saves another new name. Check all three displays when the observer first sees the creature, then after retargeting and a full reconnect. The simultaneous two-client check is pending.

### Compare named saves and investigate a disconnect

On 0.2.4, the user reported a normal disconnect on named Save for Hogger and Patchwerk, and successful named saves for Jarl and Croaky. Both affected entries saved successfully on 0.2.5 with Forever client `1.60.1.71037`. The exact cause of the earlier disconnects remains unverified.

| Creature | Entry | Rank | AI or script in source data | Reported 0.2.4 named Save |
| --- | --- | --- | --- | --- |
| Hogger | 448 | 1 (Elite) | SmartAI | Disconnected |
| Croaky | 248278 | 1 (Elite) | SmartAI | Saved |
| “Swamp Eye” Jarl | 4792 | 0 (Normal) | SmartAI | Saved |
| Patchwerk | 16028 | 3 | `classic_boss_patchwerk` | Disconnected |

The repository data gives each template a valid model. Record the selected entry and appearance in the live realm because local data can differ. [Forever baseline templates](../sql/custom/world/2026_09_27_00_world_forever_baseline_01.sql) · [Croaky's template](../sql/custom/world/2026_11_05_99_world_forever_restore_forever_quest_data.sql#L25399)

The manual probe let the GM apply a name to an already-visible creature after the record was sent. On 0.2.4, Save offered the full hotfix list and waited 750 ms from server registration before creating the creature in the world. That timer did not check for a matching hotfix reply. Version 0.2.5 prepares the name during preview and reuses it on Save. If a named preview is visible and Save still disconnects, the placing session already received the name, which narrows the investigation to what happened during permanent creature creation or afterward.

1. Update the server and addon to 0.2.5, then reconnect. Pick the same outdoor location for all four entries. For each entry, keep the appearance, position, and other settings fixed while trying **Preview NPC → Save** first with the template name and then with a fresh custom name. Record the exact entry, appearance, time, and whether the result is a saved ID, an editor error, or a disconnect.
2. On the named trial, check the preview's displayed name before Save. Try editing it once with the preview active, then save it and check the permanent spawn's nameplate, target frame, and mouseover tooltip. If an earlier attempt left a creature behind, identify its spawn ID before the next trial. Use **Delete Spawn** on that exact creature only if you want to remove it.
3. To capture the server's name delivery, put the following in the WoWEditor realm's `worldserver.conf.d/woweditor.conf` and restart. Record the test timestamp and collect the matching lines from `WoWEditorHotfix.log`, the worldserver log, and the Forever client's `Logs` and `Errors` folders. Look in the worldserver log for an `AntiDOS` line mentioning `CMSG_HOTFIX_REQUEST` or `sent malformed packet`.

   ```ini
   Appender.WoWEditorHotfix=2,1,1,WoWEditorHotfix.log,w
   Logger.network.hotfix=1,WoWEditorHotfix
   Logger.scripts.woweditor=2,Server
   Logger.network=4,Server
   ```

Match the `creature name hotfixes`, `Queued hotfix blob push`, and `World creation for named spawn` traces to the trial timestamp. The traces show server activity. The name observed in game shows whether the client applied the record.

## Test the native creature name override

The name probe uses Forever's built-in name record **694**, which displays **Zarla Ober** in English. It writes the live creature's `SpellOverrideNameID` field and uses the normal unit update for nearby clients. This is a temporary test of individual creature naming. The original creature entry, GUID and template still supply its gameplay behavior. The name probe uses no SQL migration and the test clients can use their existing addons or none at all.

1. Pull the latest `woweditor`, regenerate your CMake build with `BUILD_WOW_EDITOR=ON`, and rebuild and deploy **worldserver**. Use your existing build directory and configuration. In the running server's `worldserver.conf.d/woweditor.conf`, set `WoWEditor.Enable = 1` and `WoWEditor.NameProbe.Enable = 1`, then start the test server. [Build instructions](#download-and-build-the-module)
2. Bring a GM with NPC-add permission and an ordinary character with WoWEditor absent to the same map and phase. Put two living, persistent copies of the same creature template near each other. Pick one copy as the test subject and leave the other as a comparison. Enable the appropriate friendly or enemy nameplates on the observer's client.
3. Target the test subject on both clients. On the GM, run `.woweditor nameprobe status` and record the entry, spawn ID, and live GUID. Start with a creature that reports `SpellOverrideNameID 0 to 0`. Both clients can run `/dump UnitGUID("target")` to verify that they have the same creature selected.
4. Keep the creature selected and visible on both clients. On the GM, run `.woweditor nameprobe apply` and expect `SpellOverrideNameID 0 to 694` with the same entry, spawn ID, and GUID. Check the **nameplate**, **target frame**, and **mouseover tooltip** on the ordinary client. Note what changes immediately and what refreshes after retargeting or moving the mouse away and back. If available, `/dump UnitName("target")` and `/dump UnitNameUnmodified("target")` help distinguish the displayed name from the base name. The comparison creature should keep its original name.
5. Keep the GM nearby so the creature stays loaded. Have the ordinary player leave visibility range and return or log back in. Compare the same live GUID and check all three native surfaces again. This tests the initial unit update sent to a client that newly sees the creature. Avoid forcing a respawn during this step, since a new world object starts with its original name.
6. On the GM, target the test subject and run `.woweditor nameprobe clear`. Expect `SpellOverrideNameID 694 to 0`. Check the original name on the ordinary client with the target still selected, then after retargeting and returning to visibility. If you are stopping here, set `WoWEditor.NameProbe.Enable = 0` in the test server config and restart.

Record the Forever client build and locale alongside the results. Names set by the probe last for the live creature object. The separate future **Save as New Template** feature would create its own reusable catalog entry, with independent gameplay data.

### Test a custom name on a client already in game

This optional test uses the same GM, addon-free ordinary observer, test creature, and same-template comparison creature. The module temporarily registers a `SpellOverrideName` hotfix in server memory. The realm connection delivers the hotfix record, and the instance connection delivers the creature's name field. The test writes no SQL or DB2 files. Restarting worldserver clears the registered names and live overrides. Client hotfix caches may keep records between sessions, so run this on a test realm with a separate client cache if practical.

1. Add these settings to your test realm's `woweditor.conf` and restart worldserver. Hotfix requests go to `WoWEditorHotfix.log` in the configured logs directory. The standard `Server.log` appender filters out trace messages. Log in on both clients and run `.woweditor nameprobe status` while targeting the test creature to record its current GUID and verify ID 0.

   ```ini
   WoWEditor.Enable = 1
   WoWEditor.NameProbe.Enable = 1
   Appender.WoWEditorHotfix=2,1,1,WoWEditorHotfix.log,w
   Logger.network.hotfix=1,WoWEditorHotfix
   ```

2. On the GM, run `.woweditor nameprobe publish 10000 Briar Glen Keeper`. Use an unused ID in the test range **10000–10015**. Names can be 1–48 characters long and use ASCII letters, spaces, apostrophes, and hyphens. Include at least one letter and avoid leading and trailing spaces. Publishing offers the record to the GM.
3. On the GM, target the ordinary player and run `.woweditor nameprobe offer 10000`. In `WoWEditorHotfix.log`, look for **Queued hotfix blob push** with record `10000` and table `0xBCEAB606` for each client. Allow a moment for the replies to arrive. This log confirms the server handled the request and prepared the hotfix record. The name shown in game is the evidence that the client used it.
4. On the GM, retarget the test creature and run `.woweditor nameprobe custom 10000`. The command should report `SpellOverrideNameID 0 to 10000` for the same entry, spawn ID, and live GUID. On the ordinary client, check the nameplate, target frame, and mouseover tooltip for **Briar Glen Keeper**. Record what appears immediately, after retargeting and hovering again, and after leaving and returning to visibility range. Keep the GM nearby and verify the live GUID when the observer returns. The comparison creature should retain its original name.
5. To check a new realm connection and a separate cache entry, fully disconnect the ordinary client to the login screen. Publish a second unused ID with a different name, such as `.woweditor nameprobe publish 10001 Amber Trail Warden`, while the observer is disconnected. Fully reconnect the observer to the test realm and check for its request for the second record during login. Character selection and `/reload` can reuse an existing realm connection. Apply the second ID to the same test creature and check that the new name appears. Use a fresh slot for each comparison because reusing a record ID from a prior trial can make a cached name look like a successful delivery.
6. Target the test creature on the GM and run `.woweditor nameprobe clear`. Confirm the server reports a return to ID 0 and the ordinary client shows the original name. Set `WoWEditor.NameProbe.Enable = 0`, remove the two logging settings, and restart when finished.

If the observer shows only the original name, record whether the server logged a hotfix request, whether the GM saw the custom name, and whether the observer saw it immediately, after visibility re-entry, or only after a full reconnect. A login-time trace can identify the observer by account before a character is selected. Include the exact client build, locale, record ID, and live creature GUID.

## Run the local smoke tests

With Bash, a C++20 compiler such as GCC or Clang, and Lua 5.1 or a compatible interpreter installed, run this from the source folder.

```sh
bash src/modules/WoWEditor/tests/run.sh
```

Set `CXX` or `LUA` to select a particular executable. On a toolchain with AddressSanitizer and UndefinedBehaviorSanitizer, run `SANITIZE=1 bash src/modules/WoWEditor/tests/run.sh` to enable them. The tests use temporary build files and mocked client and server objects.

## Verification status

- CMake was checked with `BUILD_WOW_EDITOR` enabled and disabled. With the option enabled, the generated loader calls the module and the worldserver link rule includes its library. With the option disabled, the generated loader, link, and config install omit the module.
- The full Linux `worldserver` build compiled and linked with GCC 14.2, static scripts, and `BUILD_WOW_EDITOR=ON`. The resulting executable ran `--version`. Its binary contains `AddSC_wow_editor`, and the build copied `woweditor.conf.dist` into `worldserver.conf.d`.
- The C++ protocol checks covered supported operations, version mismatch, denied and disabled requests, invalid frames, and ignored echoes. AddressSanitizer and UndefinedBehaviorSanitizer checks passed with 60,000 generated inputs. A Lua 5.1.5 harness tested the addon against mocked client APIs and exercised success, forbidden, and disabled states using responses generated by the C++ code.
- The server hook was also exercised with mocked sessions for a GM with NPC-add permission, a GM without it, an ordinary player, and a disabled module. The harness checked that other message prefixes and whispers between different characters do not generate editor replies.
- The local Windows test passed with Visual Studio 2026 and `RelWithDebInfo`. WoW Forever loaded the addon and showed `HELLO acknowledged (protocol 1)` with module version `0.1.0`. A GM account received **Authorized** and a regular account received **Forbidden**. The standalone `woweditor.conf` worked once it was placed in the running server's `worldserver.conf.d` directory.

## Phase 2

The creature browser, model viewer, placement workflow, and live test checklist are in [WoWEditor Phase 2](WoWEditor-Phase2.md).

## Item Maker

The [Item Maker guide](WoWEditor-Item-Maker.md) covers the Items workspace, new armor drafts, native publication, and inventory testing.

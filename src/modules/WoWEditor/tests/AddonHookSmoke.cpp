#include "CoreMocks.h"
#include "WoWEditorProtocol.h"
#include <functional>
#include <utility>

void AddSC_wow_editor();

// The item probe is compiled against the real game and DB2 types.
void AddSC_wow_editor_item_probe() { }

namespace
{
unsigned CatalogCalls = 0;
unsigned InspectorCalls = 0;
unsigned CombatReads = 0;
unsigned PlacementCalls = 0;
unsigned CleanupCalls = 0;
unsigned WorldCalls = 0;
unsigned ItemCatalogInitializations = 0;
unsigned ItemCatalogReads = 0;
unsigned ItemDonorReads = 0;
unsigned ItemIconReads = 0;
unsigned ItemAppearanceReads = 0;
unsigned ItemMakerRegistrations = 0;
unsigned ItemMakerUpdates = 0;
unsigned ItemMakerCalls = 0;
bool SpawnStatsAvailable = false;
bool CorpseDecayAvailable = false;
bool SpawnNameAvailable = false;
bool SpawnStatRangesAvailable = false;
bool ItemMakerAvailable = false;
bool ItemCatalogReady = false;
std::function<void(WoWEditor::CatalogReply)> RespawnCallback;

void TestNameProbe()
{
    using Trinity::ChatCommands::Console;
    using Trinity::ChatCommands::Tail;

    assert(CommandScript::Script);
    auto const commands = CommandScript::Script->GetCommands();
    assert(commands.size() == 1 && commands.front().Name == "woweditor");
    auto const subcommands = commands.front().Subcommands;
    assert(subcommands.size() == 1 && subcommands.front().Name == "nameprobe");
    auto const& probe = subcommands.front();
    assert(probe.Permission == rbac::RBAC_PERM_COMMAND_NPC_ADD && probe.AllowConsole == Console::No);
    assert(probe.Invoke);

    WorldSession session;
    WorldSession observerSession;
    Player sender{ &session };
    Player observer{ &observerSession, 2 };
    session.CurrentPlayer = &sender;
    observerSession.CurrentPlayer = &observer;
    observerSession.Security = 0;
    Creature creature;
    ChatHandler handler;
    handler.Session = &session;
    handler.Target = &creature;
    int32& nativeNameId = creature.UnitFields.SpellOverrideNameID;

    auto invoke = [&](std::string_view action, Optional<int32> id = {}, std::string_view text = {})
    {
        Tail name;
        name = text;
        handler.SentError = false;
        return probe.Invoke(&handler, action, id, name);
    };
    auto reject = [&](std::string_view action, std::string_view reason, Optional<int32> id = {},
        std::string_view text = {}, unsigned attempts = 0)
    {
        int32 const previous = nativeNameId;
        unsigned const previousUpdates = creature.ForcedUpdates;
        unsigned const previousAttempts = sDB2Manager.RegistrationAttempts;
        std::size_t const previousPublications = sDB2Manager.PublishedBlobs.size();
        unsigned const previousSenderManifests = session.HotfixManifestsSent;
        unsigned const previousObserverManifests = observerSession.HotfixManifestsSent;
        bool const accepted = invoke(action, id, text);
        assert(!accepted && handler.SentError && handler.LastMessage.find(reason) != std::string::npos);
        assert(nativeNameId == previous && creature.ForcedUpdates == previousUpdates);
        assert(sDB2Manager.RegistrationAttempts == previousAttempts + attempts && sDB2Manager.PublishedBlobs.size() == previousPublications);
        assert(session.HotfixManifestsSent == previousSenderManifests && observerSession.HotfixManifestsSent == previousObserverManifests);
    };
    auto succeed = [&](std::string_view action, int32 before, int32 after, unsigned updates, Optional<int32> id = {})
    {
        bool const accepted = invoke(action, id);
        assert(accepted && !handler.SentError && nativeNameId == after && creature.ForcedUpdates == updates);
        assert(handler.LastMessage == "WoWEditor name probe reports entry 448, spawn 18446744073709551613, "
            "GUID Creature:42, SpellOverrideNameID " + std::to_string(before) + " to " + std::to_string(after) + ".");
    };

    reject("apply", "WoWEditor.NameProbe.Enable");
    reject("publish", "WoWEditor.NameProbe.Enable", 10000, "Riverpaw Watchman");
    ConfigState.NameProbeEnabled = true;
    ConfigState.Enabled = false;
    reject("apply", "WoWEditor.NameProbe.Enable");
    ConfigState.Enabled = true;
    handler.Session = nullptr;
    reject("apply", "requires a GM account in game");
    handler.Session = &session;
    session.Security = 0;
    reject("apply", "requires a GM account in game");
    reject("publish", "requires a GM account in game", 10000, "Riverpaw Watchman");
    session.Security = SEC_GAMEMASTER;
    reject("apply", "status, apply, or clear", {}, "extra");

    constexpr std::string_view PersistentTarget = "ordinary living creature with a persistent spawn";
    handler.Target = nullptr;
    reject("apply", PersistentTarget);
    handler.Target = &creature;
    creature.SpawnData = nullptr;
    reject("apply", PersistentTarget);
    creature.SpawnData = &creature.Data;
    uint64 const spawnId = creature.SpawnId;
    creature.SpawnId = 0;
    reject("apply", PersistentTarget);
    creature.SpawnId = spawnId;

    for (bool* eligibility : { &creature.InWorld, &creature.Alive, &creature.Data.dbData, &creature.Pet,
        &creature.Summon, &creature.Vehicle, &creature.Trigger, &creature.PrivateObject })
    {
        *eligibility = !*eligibility;
        reject("apply", PersistentTarget);
        *eligibility = !*eligibility;
    }

    succeed("status", 0, 0, 0);
    nativeNameId = 777;
    succeed("status", 777, 777, 0);
    reject("apply", "another native name override");
    reject("clear", "another native name override");
    nativeNameId = 0;

    succeed("apply", 0, 694, 1);
    succeed("status", 694, 694, 1);
    succeed("apply", 694, 694, 1);
    succeed("clear", 694, 0, 2);
    succeed("clear", 0, 0, 2);

    reject("publish", "record ID from 10000 to 10015", 9999, "Riverpaw Watchman");
    reject("publish", "record ID from 10000 to 10015", 10016, "Riverpaw Watchman");
    for (std::string_view invalid : { "", " Riverpaw", "Riverpaw ", "'-'", "Watchman 2", "Riverpaw|Watchman", "Rivérpaw", "Riverpaw\tWatchman" })
        reject("publish", "Enter 1 to 48 characters", 10000, invalid);
    reject("publish", "Enter 1 to 48 characters", 10000, std::string(49, 'a'));
    reject("custom", "Publish this name probe record", 10000);
    reject("offer", "Publish this name probe record", 10000);

    WorldState.AvailableDbcLocaleMask = (1u << DEFAULT_LOCALE) | (1u << LOCALE_deDE) | (1u << LOCALE_none);
    handler.Target = nullptr;
    sDB2Manager.FailRegistration = true;
    reject("publish", "Could not register", 10000, "Riverpaw Watchman", 1);
    reject("custom", "Publish this name probe record", 10000);
    sDB2Manager.FailRegistration = false;

    assert(invoke("publish", 10000, "Riverpaw Watchman") && !handler.SentError);
    assert(handler.LastMessage.find("Published name probe record 10000 (push 4242, unique ID 1)") != std::string::npos);
    assert(sDB2Manager.PublishedBlobs.size() == 1 && sDB2Manager.RegistrationAttempts == 2);
    auto const& blob = sDB2Manager.PublishedBlobs.front();
    std::string const expected("Riverpaw Watchman\0\0\0\0\0\0", sizeof("Riverpaw Watchman") - 1 + 6);
    assert(blob.TableHash == 0xBCEAB606 && blob.RecordID == 10000);
    assert(std::string(blob.Bytes.begin(), blob.Bytes.end()) == expected);
    assert(blob.LocaleMask == ((1u << DEFAULT_LOCALE) | (1u << LOCALE_deDE)));
    assert(session.HotfixManifestsSent == 1 && observerSession.HotfixManifestsSent == 0);
    assert(nativeNameId == 0 && creature.ForcedUpdates == 2);
    reject("publish", "unused name probe record ID", 10000, "Different Name");

    reject("offer", "Target another online player", 10000);
    handler.TargetPlayer = &observer;
    observer.InWorld = false;
    reject("offer", "Target another online player", 10000);
    observer.InWorld = true;
    assert(invoke("offer", 10000) && !handler.SentError);
    assert(handler.LastMessage.find("Offered name probe record 10000 (push 4242)") != std::string::npos);
    assert(session.HotfixManifestsSent == 1 && observerSession.HotfixManifestsSent == 1);
    assert(creature.ForcedUpdates == 2 && sDB2Manager.RegistrationAttempts == 2);

    handler.TargetPlayer = nullptr;
    handler.Target = &creature;
    nativeNameId = 10001;
    reject("custom", "another native name override", 10000);
    reject("clear", "another native name override");
    nativeNameId = 0;
    succeed("custom", 0, 10000, 3, 10000);
    succeed("custom", 10000, 10000, 3, 10000);
    succeed("clear", 10000, 0, 4);
    assert(session.HotfixManifestsSent == 1 && observerSession.HotfixManifestsSent == 1);

    std::string longestName = "Watchman's Lookout-";
    longestName.resize(48, 'A');
    assert(invoke("publish", 10015, longestName) && !handler.SentError);
    assert(sDB2Manager.PublishedBlobs.back().RecordID == 10015 && sDB2Manager.PublishedBlobs.back().Bytes.size() == 54);
    assert(session.HotfixManifestsSent == 2 && observerSession.HotfixManifestsSent == 1);
    ConfigState.NameProbeEnabled = false;
}
}

namespace WoWEditor::Catalog
{
void Initialize() { ++WorldCalls; }
CatalogReply Handle(Player&, std::string_view operation, std::string_view arguments)
{
    ++CatalogCalls;
    if (operation == "NPC_CATALOG")
    {
        assert(arguments == "0|");
        return { true, "0|1|1,Wolf" };
    }
    if (operation == "NPC_CATALOG_SCROLL")
    {
        assert(arguments == "0|0|");
        return { true, "0|1|2|1,Wolf" };
    }
    assert(operation == "NPC_SEARCH" && arguments == "0|Wolf");
    return { true, "0|1,Wolf" };
}
}

namespace WoWEditor::Placement
{
void Update() { ++WorldCalls; }
void Cleanup(Player&) { ++CleanupCalls; }
CatalogReply Handle(Player&, std::string_view operation, std::string_view arguments)
{
    ++PlacementCalls;
    if (operation == "NPC_STATS_RANGE")
    {
        assert(arguments == "589|14~16|300~500|-~900|20~-|valid-token|10");
        return { true, "589|14|16|300|500|710|900|20|340" };
    }
    if (operation == "NPC_COMBAT_RANGE")
    {
        assert(arguments == "589|14~16|1750|15|valid-token|10");
        return { true, "589|14|16|15|1550|2054|2000|1|1" };
    }
    if (operation == "PREVIEW_START")
    {
        assert(arguments == "448|0" || arguments == "448|0|Riverpaw%20Watchman");
        return { true, "valid-token|1|448|77|103.25|200.01|12.75|45.0" };
    }
    if (operation == "PREVIEW_NAME")
    {
        assert(arguments == "valid-token|Riverpaw%20Lookout%27s-Guard" || arguments == "valid-token|-");
        return { true, "NAME_READY" };
    }
    if (operation == "PREVIEW_SET")
    {
        assert(arguments == "valid-token|1|3|9|-1|25");
        return { false, "PENDING" };
    }
    if (operation == "NPC_STATS")
    {
        assert(arguments == "448|11|-|-|0");
        return { true, "448|11|11|666|666|0|0|0|0" };
    }
    if (operation == "SPAWN_SAVE")
    {
        assert(arguments == "valid-token|1|-|-|-|-|-|-|100|400|1500"
            || arguments == "valid-token|1|-|-|-|-|-|-|-|-|-|Riverpaw%20Watchman");
        return { false, "PENDING" };
    }
    assert(operation == "PREVIEW_CANCEL" && arguments == "valid-token");
    return { true, "CANCELED" };
}
}

namespace WoWEditor::Inspector
{
CatalogReply ReadCorpseDecay(std::string_view arguments, bool editable)
{
    assert(arguments == "448");
    return { true, editable ? "448|300|1" : "448|300|0" };
}

CatalogReply ReadCombatDefaults(Player const&, std::string_view arguments, bool editablePermission)
{
    ++CombatReads;
    assert(arguments == "448|-|1750");
    return { true, editablePermission ? "448|100|400|2000|1" : "448|100|400|2000|0" };
}

void ReadRespawn(WorldSession&, std::string_view operation, std::string_view arguments, std::function<void(CatalogReply)> callback)
{
    assert((operation == "NPC_RESPAWN" && arguments == "448") ||
        (operation == "SPAWN_RESPAWN" && arguments == "18446744073709551613"));
    RespawnCallback = std::move(callback);
}

CatalogReply Handle(Player&, std::string_view operation, std::string_view arguments)
{
    ++InspectorCalls;
    if (operation == "NPC_INSPECT")
    {
        assert(arguments == "448|COMBAT|0");
        return { true, "0|448|Health,500" };
    }
    assert(operation == "SPAWN_INSPECT" && arguments == "0|0");
    return { true, "0|20080531|Configured respawn,120 s" };
}
}

namespace WoWEditor::Persistence
{
bool CanSaveStats() { return SpawnStatsAvailable; }
bool CanSaveStatRanges() { return SpawnStatRangesAvailable; }
bool CanSaveCorpseDecay() { return CorpseDecayAvailable; }
bool CanSaveName() { return SpawnNameAvailable; }
void Update() { ++WorldCalls; }
}

namespace WoWEditor::ItemCatalog
{
bool Ready() { return ItemCatalogReady; }
void Initialize() { ++ItemCatalogInitializations; }
CatalogReply Read(Player const&, std::string_view arguments)
{
    ++ItemCatalogReads;
    assert(arguments == "ORIGINAL|0|0|Oakwood%2C%20Gloves" || arguments == "CUSTOM|0|0|");
    return { true, "0|0|1" };
}
CatalogReply ReadDonors(Player const&, std::string_view arguments)
{
    ++ItemDonorReads;
    assert(arguments == "2|10|0|0|2312");
    return { true, "0|7|2312,132939,Fine Leather Gloves|3058,132955,Forest%2C Leather Gloves" };
}
CatalogReply ReadIcons(Player const&, std::string_view arguments)
{
    ++ItemIconReads;
    assert(arguments == "0|0|Forest%2C Leather");
    return { true, "0|1|7|132955,3058,Forest%2C Leather Gloves" };
}
CatalogReply ReadAppearances(Player const&, std::string_view arguments)
{
    ++ItemAppearanceReads;
    assert(arguments == "2|10|0|0|Forest%2C Leather");
    return { true, "1|2|7|3058,132955,Forest%2C Leather Gloves" };
}
}

namespace WoWEditor::ItemMaker
{
bool Available() { return ItemMakerAvailable; }
void Update() { ++ItemMakerUpdates; }
CatalogReply Handle(Player&, std::string_view operation, std::string_view arguments)
{
    ++ItemMakerCalls;
    if (operation == "ITEM_DETAIL")
    {
        assert(arguments == "399600");
        return { true, "399600|Oakwood%20Gloves" };
    }
    if (operation == "ITEM_TEXT")
    {
        assert(arguments == "0123456789abcdef|N|4f616b");
        return { true, "TEXT_STORED" };
    }
    if (operation == "ITEM_PUBLISH")
    {
        assert(arguments == "0123456789abcdef|2312|2|2|10|13|10|2|25|123|2|0|3|0|0");
        return { false, "PENDING" };
    }
    if (operation == "ITEM_PUBLISH_STATUS")
    {
        assert(arguments == "0123456789abcdef");
        return { true, "399600" };
    }
    assert(operation == "ITEM_GRANT" && arguments == "399600|fedcba9876543210");
    return { true, "399600" };
}
}

void AddSC_wow_editor_item_maker() { ++ItemMakerRegistrations; }

int main()
{
    AddSC_wow_editor();
    TestNameProbe();
    assert(PlayerScript::Script);
    assert(WorldScript::Script);
    WorldScript::Script->OnWorldInitialized();
    WorldScript::Script->OnBeforeMapsUpdate(0);
    assert(WorldCalls == 3);
    assert(ItemMakerRegistrations == 1 && ItemCatalogInitializations == 1 && ItemMakerUpdates == 1);
    WorldScript::Script->OnAfterReload("reload config");
    assert(WorldCalls == 3);
    WorldScript::Script->OnAfterReload("reload creature_template");
    WorldScript::Script->OnAfterReload("reload creature_template_locale");
    WorldScript::Script->OnAfterReload("reload all locales");
    WorldScript::Script->OnAfterReload("reload all");
    assert(WorldCalls == 7);

    WorldSession session;
    Player sender{ &session };
    Player other{ &session, 2 };
    session.CurrentPlayer = &sender;
    auto deliver = [&](uint32 type, std::string const& prefix, std::string const& message, Player* receiver)
    {
        PlayerScript::Script->OnAddonMessageSent(&sender, type, prefix, message, receiver);
    };

    std::string const hello = "Q|1|abcd1234|HELLO";
    deliver(CHAT_MSG_PARTY, "WoWEditor", hello, &sender);
    deliver(CHAT_MSG_WHISPER, "Different", hello, &sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &other);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "R|1|abcd1234|OK|0.1.0|HELLO", &sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|invalid|HELLO", &sender);
    session.IsRegistered = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.Sent == 0 && session.PermissionChecks == 0);

    session.IsRegistered = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|HELLO" && session.PermissionChecks == 1);

    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && session.PermissionChecks == 1);

    session.Security = SEC_GAMEMASTER;
    session.CanAddNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && session.PermissionChecks == 2);

    ConfigState.Enabled = false;
    session.CanAddNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|DISABLED" && session.PermissionChecks == 2);

    ConfigState.Enabled = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|HELLO|NOT_ALLOWED", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|BAD_REQUEST" && session.PermissionChecks == 3);
    assert(session.Sent == 5);

    session.Security = 0;
    std::string const templateInspect = "Q|1|abcd1234|NPC_INSPECT|448|COMBAT|0";
    std::string const spawnInspect = "Q|1|abcd1234|SPAWN_INSPECT|0|0";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", templateInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && InspectorCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", spawnInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && InspectorCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|PREVIEW_CANCEL|valid-token", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    std::string const placement = "Q|1|abcd1234|PREVIEW_SET|valid-token|1|3|9|-1|25";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", placement, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    std::string const stats = "Q|1|abcd1234|NPC_STATS|448|11|-|-|0";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|SPAWN_SAVE|valid-token|1|-|-|-|-|7200", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    std::string const nameSave = "Q|1|abcdabc6|SPAWN_SAVE|valid-token|1|-|-|-|-|-|-|-|-|-|Riverpaw%20Watchman";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameSave, &sender);
    assert(session.LastReply == "R|1|abcdabc6|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    std::string const legacyPreview = "Q|1|abcdabca|PREVIEW_START|448|0";
    std::string const namedPreview = "Q|1|abcdabcb|PREVIEW_START|448|0|Riverpaw%20Watchman";
    std::string const renamePreview = "Q|1|abcdabcc|PREVIEW_NAME|valid-token|Riverpaw%20Lookout%27s-Guard";
    std::string const restorePreviewName = "Q|1|abcdabcd|PREVIEW_NAME|valid-token|-";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", namedPreview, &sender);
    assert(session.LastReply == "R|1|abcdabcb|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", renamePreview, &sender);
    assert(session.LastReply == "R|1|abcdabcc|ERR|0.2.10|FORBIDDEN" && PlacementCalls == 0);

    session.Security = SEC_GAMEMASTER;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", templateInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|448|Health,500" && InspectorCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", spawnInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|20080531|Configured respawn,120 s" && InspectorCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|1,Wolf" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|PREVIEW_CANCEL|valid-token", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|CANCELED" && PlacementCalls == 1);

    PlayerScript::Script->OnMapChanged(&sender);
    PlayerScript::Script->OnLogout(&sender);
    assert(CleanupCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|1|2|1,Wolf" && CatalogCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|RATE_LIMITED" && CatalogCalls == 2);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|1|1,Wolf" && CatalogCalls == 3);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", placement, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|PENDING" && PlacementCalls == 2);
    std::string const capabilities = "Q|1|abcd1234|GET_EDITOR_CAPABILITIES";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", capabilities, &sender);
    assert(session.LastReply.ends_with(",PREVIEW_SET,RSP"));
    SpawnStatsAvailable = true;
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", capabilities, &sender);
    assert(session.LastReply.ends_with(",PREVIEW_SET,RSP"));
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", capabilities, &sender);
    assert(session.LastReply.ends_with(",PREVIEW_SET,RSP,NPC_STATS"));
    std::string const nameCapabilities = "Q|1|abcdabc7|GET_NAME_CAPABILITIES";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc7|ERR|0.2.10|NAME_UNAVAILABLE");
    SpawnNameAvailable = true;
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc7|ERR|0.2.10|NAME_UNAVAILABLE");
    session.CanAddTempNpc = true;
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc7|ERR|0.2.10|FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    ConfigState.Enabled = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc7|ERR|0.2.10|DISABLED");
    ConfigState.Enabled = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc7|OK|0.2.10|SPAWN_NAME");
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|448|11|11|666|666|0|0|0|0" && PlacementCalls == 3);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|RATE_LIMITED" && PlacementCalls == 3);
    std::string const combatDefaults = "Q|1|abcdabc4|NPC_COMBAT_DEFAULTS|448|-|1750";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|ERR|0.2.10|RATE_LIMITED" && CombatReads == 0);
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|ERR|0.2.10|FORBIDDEN" && CombatReads == 0);
    session.Security = SEC_GAMEMASTER;
    PlayerScript::Script->OnLogout(&sender);
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|OK|0.2.10|448|100|400|2000|0" && CombatReads == 1);
    PlayerScript::Script->OnLogout(&sender);
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|OK|0.2.10|448|100|400|2000|1" && CombatReads == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcdabc5|SPAWN_SAVE|valid-token|1|-|-|-|-|-|-|100|400|1500", &sender);
    assert(session.LastReply == "R|1|abcdabc5|ERR|0.2.10|PENDING" && PlacementCalls == 4);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", nameSave, &sender);
    assert(session.LastReply == "R|1|abcdabc6|ERR|0.2.10|PENDING" && PlacementCalls == 5);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", legacyPreview, &sender);
    assert(session.LastReply == "R|1|abcdabca|OK|0.2.10|valid-token|1|448|77|103.25|200.01|12.75|45.0" && PlacementCalls == 6);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", namedPreview, &sender);
    assert(session.LastReply == "R|1|abcdabcb|OK|0.2.10|valid-token|1|448|77|103.25|200.01|12.75|45.0" && PlacementCalls == 7);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", renamePreview, &sender);
    assert(session.LastReply == "R|1|abcdabcc|OK|0.2.10|NAME_READY" && PlacementCalls == 8);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", restorePreviewName, &sender);
    assert(session.LastReply == "R|1|abcdabcd|OK|0.2.10|NAME_READY" && PlacementCalls == 9);

    std::string const respawn = "Q|1|abcdabc1|NPC_RESPAWN|448";
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", respawn, &sender);
    assert(!RespawnCallback && session.LastReply == "R|1|abcdabc1|ERR|0.2.10|FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    unsigned const beforeRead = session.Sent;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", respawn, &sender);
    assert(RespawnCallback && beforeRead == session.Sent);
    std::exchange(RespawnCallback, {})({ true, "448|UNIFORM|90" });
    assert(session.LastReply == "R|1|abcdabc1|OK|0.2.10|448|UNIFORM|90");

    PlayerScript::Script->OnLogout(&sender);
    std::string const savedRespawn = "Q|1|abcdabc2|SPAWN_RESPAWN|18446744073709551613";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", savedRespawn, &sender);
    session.CanAddNpc = false;
    std::exchange(RespawnCallback, {})({ true, "18446744073709551613|448|1" });
    assert(session.LastReply == "R|1|abcdabc2|ERR|0.2.10|FORBIDDEN");

    session.CanAddNpc = true;
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", savedRespawn, &sender);
    session.CurrentPlayer = &other;
    unsigned const beforeSwap = session.Sent;
    std::exchange(RespawnCallback, {})({ true, "18446744073709551613|448|1" });
    assert(session.Sent == beforeSwap);

    std::string const corpse = "Q|1|abcdabc3|NPC_CORPSE|448";
    session.CurrentPlayer = &sender;
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|ERR|0.2.10|FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.10|448|300|0");
    CorpseDecayAvailable = true;
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.10|448|300|0");
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.10|448|300|1");

    std::string const rangeCapabilities = "Q|1|abcdabc8|GET_STAT_RANGE_CAPABILITIES";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", rangeCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc8|ERR|0.2.10|STAT_RANGES_UNAVAILABLE");
    SpawnStatRangesAvailable = true;
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", rangeCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc8|ERR|0.2.10|STAT_RANGES_UNAVAILABLE");
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", rangeCapabilities, &sender);
    assert(session.LastReply == "R|1|abcdabc8|OK|0.2.10|NPC_STATS_RANGE,NPC_COMBAT_RANGE,STAT_RANGES");

    std::string const statRange = "Q|1|abcdabce|NPC_STATS_RANGE|589|14~16|300~500|-~900|20~-|valid-token|10";
    std::string const combatRange = "Q|1|abcdabcf|NPC_COMBAT_RANGE|589|14~16|1750|15|valid-token|10";
    unsigned const beforeRange = PlacementCalls;
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", statRange, &sender);
    assert(session.LastReply == "R|1|abcdabce|ERR|0.2.10|FORBIDDEN" && PlacementCalls == beforeRange);
    session.Security = SEC_GAMEMASTER;
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", statRange, &sender);
    assert(session.LastReply == "R|1|abcdabce|OK|0.2.10|589|14|16|300|500|710|900|20|340" && PlacementCalls == beforeRange + 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatRange, &sender);
    assert(session.LastReply == "R|1|abcdabcf|ERR|0.2.10|RATE_LIMITED" && PlacementCalls == beforeRange + 1);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatRange, &sender);
    assert(session.LastReply == "R|1|abcdabcf|OK|0.2.10|589|14|16|15|1550|2054|2000|1|1" && PlacementCalls == beforeRange + 2);

    std::string const itemCapabilities = "Q|1|abcd123a|GET_ITEM_MAKER_CAPABILITIES";
    std::string const itemCatalog = "Q|1|abcd123b|ITEM_CATALOG|ORIGINAL|0|0|Oakwood%2C%20Gloves";
    std::string const itemDonors = "Q|1|abcd1245|ITEM_DONORS|2|10|0|0|2312";
    std::string const itemIcons = "Q|1|abcd1246|ITEM_ICONS|0|0|Forest%2C Leather";
    std::string const itemAppearances = "Q|1|abcd1247|ITEM_APPEARANCES|2|10|0|0|Forest%2C Leather";
    std::string const itemDetail = "Q|1|abcd1240|ITEM_DETAIL|399600";
    std::string const itemText = "Q|1|abcd1241|ITEM_TEXT|0123456789abcdef|N|4f616b";
    std::string const itemPublish = "Q|1|abcd1242|ITEM_PUBLISH|0123456789abcdef|2312|2|2|10|13|10|2|25|123|2|0|3|0|0";
    std::string const itemStatus = "Q|1|abcd1243|ITEM_PUBLISH_STATUS|0123456789abcdef";
    std::string const itemGrant = "Q|1|abcd1244|ITEM_GRANT|399600|fedcba9876543210";
    auto expectItemUnavailable = [&](std::string_view reason)
    {
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCapabilities, &sender);
        assert(session.LastReply == "R|1|abcd123a|ERR|0.2.10|" + std::string(reason));
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCatalog, &sender);
        assert(session.LastReply == "R|1|abcd123b|ERR|0.2.10|" + std::string(reason) && ItemCatalogReads == 0);
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDetail, &sender);
        assert(session.LastReply == "R|1|abcd1240|ERR|0.2.10|" + std::string(reason) && ItemMakerCalls == 0);
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDonors, &sender);
        assert(session.LastReply == "R|1|abcd1245|ERR|0.2.10|" + std::string(reason) && ItemDonorReads == 0);
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemIcons, &sender);
        assert(session.LastReply == "R|1|abcd1246|ERR|0.2.10|" + std::string(reason) && ItemIconReads == 0);
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemAppearances, &sender);
        assert(session.LastReply == "R|1|abcd1247|ERR|0.2.10|" + std::string(reason) && ItemAppearanceReads == 0);
        deliver(CHAT_MSG_WHISPER, "WoWEditor", itemText, &sender);
        assert(session.LastReply == "R|1|abcd1241|ERR|0.2.10|" + std::string(reason) && ItemMakerCalls == 0);
    };
    expectItemUnavailable("FORBIDDEN");
    session.CanAddItem = true;
    session.Security = 0;
    expectItemUnavailable("FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    ConfigState.Enabled = false;
    expectItemUnavailable("DISABLED");
    ConfigState.Enabled = true;
    expectItemUnavailable("ITEM_MAKER_UNAVAILABLE");
    ItemMakerAvailable = true;
    expectItemUnavailable("ITEM_MAKER_UNAVAILABLE");
    ItemCatalogReady = true;

    unsigned const beforeItemTraffic = session.Sent;
    deliver(CHAT_MSG_PARTY, "WoWEditor", itemCatalog, &sender);
    deliver(CHAT_MSG_WHISPER, "AnotherAddon", itemCatalog, &sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCatalog, &other);
    assert(session.Sent == beforeItemTraffic && ItemCatalogReads == 0);

    session.CanAddNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCapabilities, &sender);
    assert(session.LastReply ==
        "R|1|abcd123a|OK|0.2.10|ITEM_CATALOG,ITEM_DETAIL,ITEM_DETAIL_TEXT,ITEM_PREVIEW,ITEM_TEXT,ITEM_PUBLISH,ITEM_PUBLISH_STATUS,ITEM_CANCEL,ITEM_GRANT,ITEM_DONORS,ITEM_ICONS,ITEM_APPEARANCES");
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCatalog, &sender);
    assert(session.LastReply == "R|1|abcd123b|OK|0.2.10|0|0|1" && ItemCatalogReads == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.10|FORBIDDEN");
    session.CanAddNpc = true;
    unsigned const beforeCreatureCatalog = CatalogCalls;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.10|0|1|1,Wolf" && CatalogCalls == beforeCreatureCatalog + 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemCatalog, &sender);
    assert(session.LastReply == "R|1|abcd123b|ERR|0.2.10|RATE_LIMITED" && ItemCatalogReads == 1);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd123c|ITEM_CATALOG|CUSTOM|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd123c|OK|0.2.10|0|0|1" && ItemCatalogReads == 2);

    session.CanAddNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDetail, &sender);
    assert(session.LastReply == "R|1|abcd1240|OK|0.2.10|399600|Oakwood%20Gloves" && ItemMakerCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDonors, &sender);
    assert(session.LastReply == "R|1|abcd1245|ERR|0.2.10|RATE_LIMITED" && ItemDonorReads == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemText, &sender);
    assert(session.LastReply == "R|1|abcd1241|OK|0.2.10|TEXT_STORED" && ItemMakerCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemStatus, &sender);
    assert(session.LastReply == "R|1|abcd1243|ERR|0.2.10|RATE_LIMITED" && ItemMakerCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemPublish, &sender);
    assert(session.LastReply == "R|1|abcd1242|ERR|0.2.10|RATE_LIMITED" && ItemMakerCalls == 2);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemPublish, &sender);
    assert(session.LastReply == "R|1|abcd1242|ERR|0.2.10|PENDING" && ItemMakerCalls == 3);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemStatus, &sender);
    assert(session.LastReply == "R|1|abcd1243|OK|0.2.10|399600" && ItemMakerCalls == 4);
    session.CanAddItem = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemGrant, &sender);
    assert(session.LastReply == "R|1|abcd1244|ERR|0.2.10|FORBIDDEN" && ItemMakerCalls == 4);
    session.CanAddItem = true;
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemGrant, &sender);
    assert(session.LastReply == "R|1|abcd1244|OK|0.2.10|399600" && ItemMakerCalls == 5);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDonors, &sender);
    assert(session.LastReply == "R|1|abcd1245|OK|0.2.10|0|7|2312,132939,Fine Leather Gloves|3058,132955,Forest%2C Leather Gloves"
        && ItemDonorReads == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDetail, &sender);
    assert(session.LastReply == "R|1|abcd1240|ERR|0.2.10|RATE_LIMITED" && ItemMakerCalls == 5);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemIcons, &sender);
    assert(session.LastReply == "R|1|abcd1246|ERR|0.2.10|RATE_LIMITED" && ItemIconReads == 0);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemIcons, &sender);
    assert(session.LastReply == "R|1|abcd1246|OK|0.2.10|0|1|7|132955,3058,Forest%2C Leather Gloves" && ItemIconReads == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemDonors, &sender);
    assert(session.LastReply == "R|1|abcd1245|ERR|0.2.10|RATE_LIMITED" && ItemDonorReads == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemAppearances, &sender);
    assert(session.LastReply == "R|1|abcd1247|ERR|0.2.10|RATE_LIMITED" && ItemAppearanceReads == 0);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemAppearances, &sender);
    assert(session.LastReply == "R|1|abcd1247|OK|0.2.10|1|2|7|3058,132955,Forest%2C Leather Gloves" && ItemAppearanceReads == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", itemIcons, &sender);
    assert(session.LastReply == "R|1|abcd1246|ERR|0.2.10|RATE_LIMITED" && ItemIconReads == 1);

    delete PlayerScript::Script;
    delete WorldScript::Script;
    delete CommandScript::Script;
}

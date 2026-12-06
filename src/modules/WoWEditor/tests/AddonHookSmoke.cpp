#include "CoreMocks.h"
#include "WoWEditorProtocol.h"
#include <functional>
#include <utility>

void AddSC_wow_editor();

namespace
{
unsigned CatalogCalls = 0;
unsigned InspectorCalls = 0;
unsigned CombatReads = 0;
unsigned PlacementCalls = 0;
unsigned CleanupCalls = 0;
unsigned WorldCalls = 0;
bool SpawnStatsAvailable = false;
bool CorpseDecayAvailable = false;
std::function<void(WoWEditor::CatalogReply)> RespawnCallback;

void TestNameProbe()
{
    using Trinity::ChatCommands::Console;

    assert(CommandScript::Script);
    auto const commands = CommandScript::Script->GetCommands();
    assert(commands.size() == 1 && commands.front().Name == "woweditor");
    auto const subcommands = commands.front().Subcommands;
    assert(subcommands.size() == 1 && subcommands.front().Name == "nameprobe");
    auto const& probe = subcommands.front();
    assert(probe.Permission == rbac::RBAC_PERM_COMMAND_NPC_ADD && probe.AllowConsole == Console::No);
    assert(probe.Invoke);

    WorldSession session;
    Creature creature;
    ChatHandler handler;
    handler.Session = &session;
    handler.Target = &creature;
    int32& nativeNameId = creature.UnitFields.SpellOverrideNameID;

    auto reject = [&](std::string_view action, std::string_view reason)
    {
        handler.SentError = false;
        int32 const previous = nativeNameId;
        unsigned const previousUpdates = creature.ForcedUpdates;
        bool const accepted = probe.Invoke(&handler, action);
        assert(!accepted && handler.SentError && handler.LastMessage.find(reason) != std::string::npos);
        assert(nativeNameId == previous && creature.ForcedUpdates == previousUpdates);
    };
    auto succeed = [&](std::string_view action, int32 before, int32 after, unsigned updates)
    {
        handler.SentError = false;
        bool const accepted = probe.Invoke(&handler, action);
        assert(accepted && !handler.SentError && nativeNameId == after && creature.ForcedUpdates == updates);
        assert(handler.LastMessage == "WoWEditor name probe reports entry 448, spawn 18446744073709551613, "
            "GUID Creature:42, SpellOverrideNameID " + std::to_string(before) + " to " + std::to_string(after) + ".");
    };

    reject("apply", "WoWEditor.NameProbe.Enable");
    ConfigState.NameProbeEnabled = true;
    ConfigState.Enabled = false;
    reject("apply", "WoWEditor.NameProbe.Enable");
    ConfigState.Enabled = true;
    handler.Session = nullptr;
    reject("apply", "requires a GM account in game");
    handler.Session = &session;
    session.Security = 0;
    reject("apply", "requires a GM account in game");
    session.Security = SEC_GAMEMASTER;
    reject("apply extra", "status, apply, or clear");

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
        assert(arguments == "valid-token|1|-|-|-|-|-|-|100|400|1500");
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
bool CanSaveCorpseDecay() { return CorpseDecayAvailable; }
void Update() { ++WorldCalls; }
}

int main()
{
    AddSC_wow_editor();
    TestNameProbe();
    assert(PlayerScript::Script);
    assert(WorldScript::Script);
    WorldScript::Script->OnWorldInitialized();
    WorldScript::Script->OnBeforeMapsUpdate(0);
    assert(WorldCalls == 3);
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
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|HELLO" && session.PermissionChecks == 1);

    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && session.PermissionChecks == 1);

    session.Security = SEC_GAMEMASTER;
    session.CanAddNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && session.PermissionChecks == 2);

    ConfigState.Enabled = false;
    session.CanAddNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|DISABLED" && session.PermissionChecks == 2);

    ConfigState.Enabled = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|HELLO|NOT_ALLOWED", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|BAD_REQUEST" && session.PermissionChecks == 3);
    assert(session.Sent == 5);

    session.Security = 0;
    std::string const templateInspect = "Q|1|abcd1234|NPC_INSPECT|448|COMBAT|0";
    std::string const spawnInspect = "Q|1|abcd1234|SPAWN_INSPECT|0|0";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", templateInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && InspectorCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", spawnInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && InspectorCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && CatalogCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|PREVIEW_CANCEL|valid-token", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && PlacementCalls == 0);
    std::string const placement = "Q|1|abcd1234|PREVIEW_SET|valid-token|1|3|9|-1|25";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", placement, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && PlacementCalls == 0);
    std::string const stats = "Q|1|abcd1234|NPC_STATS|448|11|-|-|0";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && PlacementCalls == 0);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|SPAWN_SAVE|valid-token|1|-|-|-|-|7200", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|FORBIDDEN" && PlacementCalls == 0);

    session.Security = SEC_GAMEMASTER;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", templateInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|0|448|Health,500" && InspectorCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", spawnInspect, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|0|20080531|Configured respawn,120 s" && InspectorCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|0|1,Wolf" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_SEARCH|0|Wolf", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|RATE_LIMITED" && CatalogCalls == 1);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|PREVIEW_CANCEL|valid-token", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|CANCELED" && PlacementCalls == 1);

    PlayerScript::Script->OnMapChanged(&sender);
    PlayerScript::Script->OnLogout(&sender);
    assert(CleanupCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG_SCROLL|0|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|0|1|2|1,Wolf" && CatalogCalls == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|RATE_LIMITED" && CatalogCalls == 2);
    PlayerScript::Script->OnLogout(&sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|NPC_CATALOG|0|", &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|0|1|1,Wolf" && CatalogCalls == 3);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", placement, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|PENDING" && PlacementCalls == 2);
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
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.2.3|448|11|11|666|666|0|0|0|0" && PlacementCalls == 3);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", stats, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.2.3|RATE_LIMITED" && PlacementCalls == 3);
    std::string const combatDefaults = "Q|1|abcdabc4|NPC_COMBAT_DEFAULTS|448|-|1750";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|ERR|0.2.3|RATE_LIMITED" && CombatReads == 0);
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|ERR|0.2.3|FORBIDDEN" && CombatReads == 0);
    session.Security = SEC_GAMEMASTER;
    PlayerScript::Script->OnLogout(&sender);
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|OK|0.2.3|448|100|400|2000|0" && CombatReads == 1);
    PlayerScript::Script->OnLogout(&sender);
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", combatDefaults, &sender);
    assert(session.LastReply == "R|1|abcdabc4|OK|0.2.3|448|100|400|2000|1" && CombatReads == 2);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcdabc5|SPAWN_SAVE|valid-token|1|-|-|-|-|-|-|100|400|1500", &sender);
    assert(session.LastReply == "R|1|abcdabc5|ERR|0.2.3|PENDING" && PlacementCalls == 4);

    std::string const respawn = "Q|1|abcdabc1|NPC_RESPAWN|448";
    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", respawn, &sender);
    assert(!RespawnCallback && session.LastReply == "R|1|abcdabc1|ERR|0.2.3|FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    unsigned const beforeRead = session.Sent;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", respawn, &sender);
    assert(RespawnCallback && beforeRead == session.Sent);
    std::exchange(RespawnCallback, {})({ true, "448|UNIFORM|90" });
    assert(session.LastReply == "R|1|abcdabc1|OK|0.2.3|448|UNIFORM|90");

    PlayerScript::Script->OnLogout(&sender);
    std::string const savedRespawn = "Q|1|abcdabc2|SPAWN_RESPAWN|18446744073709551613";
    deliver(CHAT_MSG_WHISPER, "WoWEditor", savedRespawn, &sender);
    session.CanAddNpc = false;
    std::exchange(RespawnCallback, {})({ true, "18446744073709551613|448|1" });
    assert(session.LastReply == "R|1|abcdabc2|ERR|0.2.3|FORBIDDEN");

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
    assert(session.LastReply == "R|1|abcdabc3|ERR|0.2.3|FORBIDDEN");
    session.Security = SEC_GAMEMASTER;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.3|448|300|0");
    CorpseDecayAvailable = true;
    session.CanAddTempNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.3|448|300|0");
    session.CanAddTempNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", corpse, &sender);
    assert(session.LastReply == "R|1|abcdabc3|OK|0.2.3|448|300|1");
    delete PlayerScript::Script;
    delete WorldScript::Script;
    delete CommandScript::Script;
}

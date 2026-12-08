#pragma once
#include <cassert>
#include <cstdio>
#include <cstdint>
#include <functional>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

using int32 = std::int32_t;
using uint8 = std::uint8_t;
using uint32 = std::uint32_t;
using uint64 = std::uint64_t;
template<typename T> using Optional = std::optional<T>;
enum { CHAT_MSG_WHISPER = 7, CHAT_MSG_PARTY = 8, LANG_ADDON = 0, SEC_GAMEMASTER = 2 };
enum LocaleConstant : uint8 { DEFAULT_LOCALE = 0, LOCALE_deDE = 3, LOCALE_none = 9, TOTAL_LOCALES = 12 };
constexpr bool IsValidLocale(LocaleConstant locale) { return locale < TOTAL_LOCALES && locale != LOCALE_none; }
namespace rbac { enum { RBAC_PERM_COMMAND_ADDITEM = 488, RBAC_PERM_COMMAND_NPC_ADD = 571, RBAC_PERM_COMMAND_NPC_ADD_TEMP = 572 }; }

struct Player;
namespace WorldPackets::Chat
{
struct Chat
{
    std::string Message;
    Player const* Receiver = nullptr;

    void Initialize(uint32 type, uint32 language, Player const* sender, Player const* receiver, std::string_view message,
        uint32, std::string_view, uint32, std::string_view prefix)
    {
        assert(type == CHAT_MSG_WHISPER && language == LANG_ADDON);
        assert(sender == receiver && prefix == "WoWEditor");
        Message = message;
        Receiver = receiver;
    }

    Chat const* Write() const { return this; }
};
}

struct WorldSession
{
    bool IsRegistered = true;
    bool CanAddItem = false;
    bool CanAddNpc = true;
    bool CanAddTempNpc = true;
    uint32 Security = SEC_GAMEMASTER;
    unsigned PermissionChecks = 0;
    unsigned Sent = 0;
    unsigned HotfixManifestsSent = 0;
    std::string LastReply;
    Player* CurrentPlayer = nullptr;

    bool IsAddonRegistered(std::string_view prefix) const { return IsRegistered && prefix == "WoWEditor"; }
    uint32 GetSecurity() const { return Security; }
    uint32 GetAccountId() const { return 123; }
    Player* GetPlayer() const { return CurrentPlayer; }
    bool HasPermission(uint32 perm)
    {
        if (perm == rbac::RBAC_PERM_COMMAND_ADDITEM)
            return CanAddItem;
        if (perm == rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP)
            return CanAddTempNpc;
        assert(perm == rbac::RBAC_PERM_COMMAND_NPC_ADD);
        ++PermissionChecks;
        return CanAddNpc;
    }
    void SendPacket(WorldPackets::Chat::Chat const* packet)
    {
        LastReply = packet->Message;
        ++Sent;
    }
    void SendAvailableHotfixes() { ++HotfixManifestsSent; }
};

struct Player
{
    WorldSession* Session;
    uint64 Guid = 1;
    bool InWorld = true;
    WorldSession* GetSession() const { return Session; }
    uint64 GetGUID() const { return Guid; }
    bool IsInWorld() const { return InWorld; }
};

struct PlayerScript
{
    static inline PlayerScript* Script = nullptr;
    explicit PlayerScript(std::string_view) { Script = this; }
    virtual ~PlayerScript() { Script = nullptr; }
    virtual void OnAddonMessageSent(Player*, uint32, std::string const&, std::string const&, Player*) = 0;
    virtual void OnLogout(Player*) { }
    virtual void OnMapChanged(Player*) { }
};

struct WorldScript
{
    static inline WorldScript* Script = nullptr;
    explicit WorldScript(std::string_view) { Script = this; }
    virtual ~WorldScript() { Script = nullptr; }
    virtual void OnWorldInitialized() { }
    virtual void OnAfterReload(std::string_view) { }
    virtual void OnBeforeMapsUpdate(uint32) { }
};

namespace UF
{
struct UnitData
{
    int32 SpellOverrideNameID = 0;
};

inline bool SetUpdateFieldValue(std::reference_wrapper<int32> field, int32 value)
{
    return std::exchange(field.get(), value) != value;
}
}

struct Unit
{
    struct UnitDataModifier
    {
        UF::UnitData& Data;
        std::reference_wrapper<int32> ModifyValue(int32 UF::UnitData::* field) const { return Data.*field; }
    };

    struct ValueModifier
    {
        Unit& Owner;
        UnitDataModifier ModifyValue(UF::UnitData* Unit::* field) const { return { *(Owner.*field) }; }
    };

    UF::UnitData UnitFields;
    UF::UnitData* m_unitData = &UnitFields;
    ValueModifier m_values{ *this };
};

struct CreatureData
{
    bool dbData = true;
};

struct Creature : Unit
{
    struct Guid
    {
        std::string ToString() const { return "Creature:42"; }
    };

    CreatureData Data;
    CreatureData const* SpawnData = &Data;
    uint64 SpawnId = 18446744073709551613ULL;
    bool InWorld = true;
    bool Alive = true;
    bool Pet = false;
    bool Summon = false;
    bool Vehicle = false;
    bool Trigger = false;
    bool PrivateObject = false;
    unsigned ForcedUpdates = 0;

    bool IsInWorld() const { return InWorld; }
    bool IsAlive() const { return Alive; }
    uint64 GetSpawnId() const { return SpawnId; }
    CreatureData const* GetCreatureData() const { return SpawnData; }
    bool IsPet() const { return Pet; }
    bool IsSummon() const { return Summon; }
    bool IsVehicle() const { return Vehicle; }
    bool IsTrigger() const { return Trigger; }
    bool IsPrivateObject() const { return PrivateObject; }
    uint32 GetEntry() const { return 448; }
    Guid GetGUID() const { return {}; }

    void ForceUpdateFieldChange(std::reference_wrapper<int32> field)
    {
        assert(&field.get() == &UnitFields.SpellOverrideNameID);
        ++ForcedUpdates;
    }
};

struct ChatHandler
{
    WorldSession* Session = nullptr;
    Creature* Target = nullptr;
    Player* TargetPlayer = nullptr;
    std::string LastMessage;
    bool SentError = false;

    WorldSession* GetSession() const { return Session; }
    Creature* getSelectedCreature() const { return Target; }
    Player* getSelectedPlayer() const
    {
        return Target ? nullptr : (TargetPlayer ? TargetPlayer : (Session ? Session->GetPlayer() : nullptr));
    }
    void SendSysMessage(std::string_view message) { LastMessage = message; }
    void SetSentErrorMessage(bool sentError) { SentError = sentError; }

    template<typename... Args>
    void PSendSysMessage(char const* format, Args... args)
    {
        char message[512];
        int const length = std::snprintf(message, sizeof(message), format, args...);
        assert(length >= 0 && static_cast<std::size_t>(length) < sizeof(message));
        LastMessage.assign(message, static_cast<std::size_t>(length));
    }
};

namespace Trinity::ChatCommands
{
enum class Console { No, Yes };
struct Tail : std::string_view
{
    using std::string_view::operator=;
};
struct ChatCommandBuilder;
using ChatCommandTable = std::vector<ChatCommandBuilder>;

struct ChatCommandBuilder
{
    using Handler = bool (*)(ChatHandler*, std::string_view, Optional<int32>, Tail);

    ChatCommandBuilder(std::string_view name, ChatCommandTable const& subcommands) :
        Name(name), Subcommands(subcommands) { }
    ChatCommandBuilder(std::string_view name, Handler handler, uint32 permission, Console console) :
        Name(name), Invoke(handler), Permission(permission), AllowConsole(console) { }

    std::string_view Name;
    std::span<ChatCommandBuilder const> Subcommands;
    Handler Invoke = nullptr;
    uint32 Permission = 0;
    Console AllowConsole = Console::Yes;
};
}

struct CommandScript
{
    static inline CommandScript* Script = nullptr;
    explicit CommandScript(std::string_view) { Script = this; }
    virtual ~CommandScript() { Script = nullptr; }
    virtual std::span<Trinity::ChatCommands::ChatCommandBuilder const> GetCommands() const = 0;
};

struct Config
{
    bool Enabled = true;
    bool NameProbeEnabled = false;
    bool GetBoolDefault(std::string_view key, bool defaultValue, bool quiet)
    {
        assert(!defaultValue && quiet);
        if (key == "WoWEditor.NameProbe.Enable")
            return NameProbeEnabled;
        assert(key == "WoWEditor.Enable");
        return Enabled;
    }
};

struct World
{
    uint32 AvailableDbcLocaleMask = 1;

    LocaleConstant GetAvailableDbcLocale(LocaleConstant locale) const
    {
        return AvailableDbcLocaleMask & (1u << locale) ? locale : DEFAULT_LOCALE;
    }
};

struct DB2Manager
{
    struct HotfixId { int32 PushID; uint32 UniqueID; };
    struct Blob { uint32 TableHash; int32 RecordID; std::vector<uint8> Bytes; uint32 LocaleMask; };
    std::vector<Blob> PublishedBlobs;
    unsigned RegistrationAttempts = 0;
    bool FailRegistration = false;

    std::optional<HotfixId> RegisterRuntimeHotfixBlob(uint32 hash, int32 id, std::span<uint8 const> content, uint32 localeMask)
    {
        ++RegistrationAttempts;
        if (FailRegistration)
            return std::nullopt;
        PublishedBlobs.push_back({ hash, id, { content.begin(), content.end() }, localeMask });
        return HotfixId{ 4242, static_cast<uint32>(PublishedBlobs.size()) };
    }
};

inline Config ConfigState;
inline Config* sConfigMgr = &ConfigState;
inline World WorldState;
inline World* sWorld = &WorldState;
inline DB2Manager sDB2Manager;
#define TC_LOG_DEBUG(...) ((void) 0)

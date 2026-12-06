#pragma once
#include <cassert>
#include <cstdint>
#include <string>
#include <string_view>

using uint32 = std::uint32_t;
using uint64 = std::uint64_t;
enum { CHAT_MSG_WHISPER = 7, CHAT_MSG_PARTY = 8, LANG_ADDON = 0, DEFAULT_LOCALE = 0, SEC_GAMEMASTER = 2 };
namespace rbac { enum { RBAC_PERM_COMMAND_NPC_ADD = 571, RBAC_PERM_COMMAND_NPC_ADD_TEMP = 572 }; }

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
    bool CanAddNpc = true;
    bool CanAddTempNpc = true;
    uint32 Security = SEC_GAMEMASTER;
    unsigned PermissionChecks = 0;
    unsigned Sent = 0;
    std::string LastReply;
    Player* CurrentPlayer = nullptr;

    bool IsAddonRegistered(std::string_view prefix) const { return IsRegistered && prefix == "WoWEditor"; }
    uint32 GetSecurity() const { return Security; }
    uint32 GetAccountId() const { return 123; }
    Player* GetPlayer() const { return CurrentPlayer; }
    bool HasPermission(uint32 perm)
    {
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
};

struct Player
{
    WorldSession* Session;
    uint64 Guid = 1;
    WorldSession* GetSession() const { return Session; }
    uint64 GetGUID() const { return Guid; }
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

struct Config
{
    bool Enabled = true;
    bool GetBoolDefault(std::string_view key, bool defaultValue, bool quiet)
    {
        assert(key == "WoWEditor.Enable" && !defaultValue && quiet);
        return Enabled;
    }
};

inline Config ConfigState;
inline Config* sConfigMgr = &ConfigState;
#define TC_LOG_DEBUG(...) ((void) 0)

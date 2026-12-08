#include "WoWEditorCatalog.h"
#include "WoWEditorInspector.h"
#include "WoWEditorItemCatalog.h"
#include "WoWEditorItemMaker.h"
#include "WoWEditorPersistence.h"
#include "WoWEditorPlacement.h"
#include "WoWEditorProtocol.h"
#include "ChatPackets.h"
#include "Common.h"
#include "Config.h"
#include "Log.h"
#include "Player.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <chrono>
#include <unordered_map>

void AddSC_wow_editor_name_probe();
void AddSC_wow_editor_item_probe();

namespace
{
bool IsEnabled()
{
    return sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true);
}

bool IsAuthorized(WorldSession& session, uint32 permission = rbac::RBAC_PERM_COMMAND_NPC_ADD)
{
    return session.GetSecurity() >= SEC_GAMEMASTER && session.HasPermission(permission);
}

bool IsItemMakerAvailable()
{
    return WoWEditor::ItemMaker::Available() && WoWEditor::ItemCatalog::Ready();
}

bool IsItemMakerRoute(WoWEditor::Route route)
{
    return route == WoWEditor::Route::ItemCatalog || route == WoWEditor::Route::ItemRead || route == WoWEditor::Route::ItemMutation;
}

void SendReply(Player& player, WorldSession& session, WoWEditor::Request const& request, WoWEditor::CatalogReply const& reply)
{
    std::string const response = WoWEditor::FormatReply(request, { reply.Ok, reply.Value });
    TC_LOG_DEBUG("scripts.woweditor", "WoWEditor request {} operation {} status {}", request.Id, request.Operation,
        reply.Ok ? "OK" : std::string_view(reply.Value).substr(0, reply.Value.find('|')));

    WorldPackets::Chat::Chat packet;
    packet.Initialize(CHAT_MSG_WHISPER, LANG_ADDON, &player, &player, response, 0, "", DEFAULT_LOCALE, WoWEditor::Prefix);
    session.SendPacket(packet.Write());
}

class WoWEditorAddonScript final : public PlayerScript
{
public:
    WoWEditorAddonScript() : PlayerScript("WoWEditorAddonScript") { }

    void OnAddonMessageSent(Player* player, uint32 type, std::string const& prefix, std::string const& text, Player* receiver) override
    {
        if (type != CHAT_MSG_WHISPER || receiver != player || prefix != WoWEditor::Prefix)
            return;

        WorldSession* session = player->GetSession();
        if (!session || !session->IsAddonRegistered(WoWEditor::Prefix))
            return;

        auto const request = WoWEditor::ParseRequest(text);
        if (!request)
            return;

        bool const enabled = IsEnabled();
        WoWEditor::Route const route = WoWEditor::GetRoute(request->Operation);
        bool const itemMaker = request->Operation == "GET_ITEM_MAKER_CAPABILITIES" || IsItemMakerRoute(route);
        bool const authorized = enabled && IsAuthorized(*session,
            itemMaker ? rbac::RBAC_PERM_COMMAND_ADDITEM : rbac::RBAC_PERM_COMMAND_NPC_ADD);
        if (authorized && request->Error.empty() && (request->Operation == "NPC_RESPAWN" || request->Operation == "SPAWN_RESPAWN"))
        {
            ReadRespawn(*player, *session, *request);
            return;
        }
        SendReply(*player, *session, *request, Dispatch(*player, *session, *request, route, enabled, authorized));
    }

    void OnLogout(Player* player) override
    {
        _limits.erase(player->GetSession()->GetAccountId());
        WoWEditor::Placement::Cleanup(*player);
    }

    void OnMapChanged(Player* player) override
    {
        WoWEditor::Placement::Cleanup(*player);
    }

private:
    using Clock = std::chrono::steady_clock;

    struct Limits
    {
        Clock::time_point NextSearch;
        Clock::time_point NextItemSearch;
        Clock::time_point NextItemRead;
        Clock::time_point NextItemMutation;
        Clock::time_point NextPlacement;
        Clock::time_point NextStats;
        Clock::time_point NextRespawn;
    };

    void ReadRespawn(Player& player, WorldSession& session, WoWEditor::Request const& request)
    {
        Clock::time_point& next = _limits[session.GetAccountId()].NextRespawn;
        Clock::time_point const now = Clock::now();
        if (now < next)
        {
            SendReply(player, session, request, { false, "RATE_LIMITED" });
            return;
        }
        next = now + std::chrono::milliseconds(60);

        WoWEditor::Inspector::ReadRespawn(session, request.Operation, request.Arguments,
            [&session, owner = player.GetGUID(), id = std::string(request.Id), operation = std::string(request.Operation)](WoWEditor::CatalogReply reply)
            {
                // The query processor belongs to the session. It may finish after a character swap.
                Player* current = session.GetPlayer();
                if (!current || current->GetGUID() != owner || !session.IsAddonRegistered(WoWEditor::Prefix))
                    return;
                if (!IsEnabled())
                    reply = { false, "DISABLED" };
                else if (!IsAuthorized(session))
                    reply = { false, "FORBIDDEN" };
                SendReply(*current, session, { id, operation, {} }, reply);
            });
    }

    WoWEditor::CatalogReply DispatchItemMaker(Player& player, WorldSession& session, WoWEditor::Request const& request,
        WoWEditor::Route route)
    {
        if (!IsItemMakerAvailable())
            return { false, "ITEM_MAKER_UNAVAILABLE" };

        bool const search = route == WoWEditor::Route::ItemCatalog;
        bool const read = route == WoWEditor::Route::ItemRead;
        Limits& limits = _limits[session.GetAccountId()];
        Clock::time_point& next = search ? limits.NextItemSearch : (read ? limits.NextItemRead : limits.NextItemMutation);
        Clock::time_point const now = Clock::now();
        if (now < next)
            return { false, "RATE_LIMITED" };

        next = now + std::chrono::milliseconds(search ? 200 : (read ? 60 : 120));
        if (search)
            return WoWEditor::ItemCatalog::Read(player, request.Arguments);
        if (request.Operation == "ITEM_DONORS")
            return WoWEditor::ItemCatalog::ReadDonors(player, request.Arguments);
        if (request.Operation == "ITEM_ICONS")
            return WoWEditor::ItemCatalog::ReadIcons(player, request.Arguments);
        if (request.Operation == "ITEM_APPEARANCES")
            return WoWEditor::ItemCatalog::ReadAppearances(player, request.Arguments);
        return WoWEditor::ItemMaker::Handle(player, request.Operation, request.Arguments);
    }

    WoWEditor::CatalogReply Dispatch(Player& player, WorldSession& session, WoWEditor::Request const& request,
        WoWEditor::Route route, bool enabled, bool authorized)
    {
        if (route == WoWEditor::Route::Control || !enabled || !authorized || !request.Error.empty())
        {
            bool const spawnStatsAvailable = enabled && authorized && request.Operation == "GET_EDITOR_CAPABILITIES" &&
                WoWEditor::Persistence::CanSaveStats() && session.HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP);
            bool const spawnNameAvailable = enabled && authorized && request.Operation == "GET_NAME_CAPABILITIES" &&
                request.Error.empty() && WoWEditor::Persistence::CanSaveName() && session.HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP);
            bool const spawnStatRangesAvailable = enabled && authorized && request.Operation == "GET_STAT_RANGE_CAPABILITIES" &&
                request.Error.empty() && WoWEditor::Persistence::CanSaveStatRanges() && session.HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP);
            bool const itemMakerAvailable = enabled && authorized && request.Operation == "GET_ITEM_MAKER_CAPABILITIES" &&
                request.Error.empty() && IsItemMakerAvailable();
            WoWEditor::Reply const reply = WoWEditor::GetReply(request, enabled, authorized, spawnStatsAvailable, spawnNameAvailable,
                spawnStatRangesAvailable, itemMakerAvailable);
            return { reply.Ok, std::string(reply.Value) };
        }

        if (IsItemMakerRoute(route))
            return DispatchItemMaker(player, session, request, route);

        bool const search = request.Operation == "NPC_SEARCH" || request.Operation == "NPC_CATALOG" ||
            request.Operation == "NPC_CATALOG_SCROLL";
        bool const stats = request.Operation == "NPC_STATS" || request.Operation == "NPC_COMBAT_DEFAULTS" ||
            request.Operation == "NPC_STATS_RANGE" || request.Operation == "NPC_COMBAT_RANGE";
        if (search || stats || route == WoWEditor::Route::Placement)
        {
            Limits& limits = _limits[session.GetAccountId()];
            Clock::time_point& next = search ? limits.NextSearch : (stats ? limits.NextStats : limits.NextPlacement);
            Clock::time_point const now = Clock::now();
            if (now < next && request.Operation != "PREVIEW_CANCEL")
                return { false, "RATE_LIMITED" };
            next = now + std::chrono::milliseconds(search ? 200 : 60);
        }

        if (request.Operation == "NPC_CORPSE")
            return WoWEditor::Inspector::ReadCorpseDecay(request.Arguments, WoWEditor::Persistence::CanSaveCorpseDecay() &&
                session.HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP));
        if (request.Operation == "NPC_COMBAT_DEFAULTS")
            return WoWEditor::Inspector::ReadCombatDefaults(player, request.Arguments, session.HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD_TEMP));
        if (request.Operation == "NPC_INSPECT" || request.Operation == "SPAWN_INSPECT")
            return WoWEditor::Inspector::Handle(player, request.Operation, request.Arguments);
        if (route == WoWEditor::Route::Catalog)
            return WoWEditor::Catalog::Handle(player, request.Operation, request.Arguments);
        return WoWEditor::Placement::Handle(player, request.Operation, request.Arguments);
    }

    std::unordered_map<uint32, Limits> _limits;
};

class WoWEditorWorldScript final : public WorldScript
{
public:
    WoWEditorWorldScript() : WorldScript("WoWEditorWorldScript") { }

    void OnWorldInitialized() override
    {
        WoWEditor::Catalog::Initialize();
        WoWEditor::ItemCatalog::Initialize();
    }

    void OnAfterReload(std::string_view command) override
    {
        if (command == "reload creature_template" || command == "reload creature_template_locale" ||
            command == "reload all locales" || command == "reload all")
            WoWEditor::Catalog::Initialize();
    }

    void OnBeforeMapsUpdate(uint32) override
    {
        WoWEditor::Persistence::Update();
        WoWEditor::Placement::Update();
        WoWEditor::ItemMaker::Update();
    }
};
}

void AddSC_wow_editor()
{
    new WoWEditorAddonScript();
    new WoWEditorWorldScript();
    AddSC_wow_editor_name_probe();
    AddSC_wow_editor_item_probe();
    AddSC_wow_editor_item_maker();
}
